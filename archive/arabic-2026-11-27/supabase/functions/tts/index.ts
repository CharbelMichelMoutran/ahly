// Turns one sentence into speech with ElevenLabs and streams the MP3 back.
// Request body: { text: string }
const API_KEY = Deno.env.get("ELEVENLABS_API_KEY")!;
// Arabic sentences use the ELEVENLABS_VOICE_ID secret (a Levantine voice); without it, the premade voice below.
// Sentences written in Latin letters use the premade American voice, so English and French sound native.
const LATIN_VOICE_ID = "EXAVITQu4vr4xnSDxMaL"; // "Sarah"
const ARABIC_VOICE_ID = Deno.env.get("ELEVENLABS_VOICE_ID") ?? LATIN_VOICE_ID;

/// A sentence counts as Arabic when most of its letters are Arabic, so "بدك WhatsApp؟" stays Arabic.
function language(text: string): { voice: string; code: string | undefined } {
  const arabic = (text.match(/[\u0600-\u06FF]/g) ?? []).length;
  const latin = (text.match(/[A-Za-zÀ-ÿ]/g) ?? []).length;
  if (arabic >= latin) return { voice: ARABIC_VOICE_ID, code: "ar" };
  // French and English share the Latin voice; ElevenLabs detects which of the two it is.
  return { voice: LATIN_VOICE_ID, code: undefined };
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });

  const { text } = (await req.json()) as { text?: string };
  if (!text?.trim()) return new Response("text is required", { status: 400 });

  const { voice, code } = language(text);
  const upstream = await fetch(
    `https://api.elevenlabs.io/v1/text-to-speech/${voice}/stream?output_format=mp3_44100_128`,
    {
      method: "POST",
      headers: { "xi-api-key": API_KEY, "Content-Type": "application/json" },
      body: JSON.stringify({ model_id: "eleven_flash_v2_5", language_code: code, text }),
    },
  );

  if (!upstream.ok || !upstream.body) {
    const detail = await upstream.text();
    console.error("tts failed", upstream.status, detail);
    return new Response(detail, { status: upstream.status });
  }

  return new Response(upstream.body, { headers: { "Content-Type": "audio/mpeg" } });
});
