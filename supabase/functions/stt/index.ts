// Transcribes one recorded utterance with ElevenLabs Scribe.
// Request: multipart form with an "audio" file. Response: { text, language_code, words }.
// Word timings are kept because speech monitoring will use pauses and speech rate later.
import { overQuota, withCors } from "../_shared/web.ts";
const API_KEY = Deno.env.get("ELEVENLABS_API_KEY")!;

Deno.serve(withCors(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });

  const form = await req.formData();
  const audio = form.get("audio");
  if (!(audio instanceof File)) return new Response("audio file is required", { status: 400 });

  const upstreamForm = new FormData();
  upstreamForm.append("model_id", "scribe_v2");
  // Coughs and beeps would otherwise come back as "[coughing]" and be treated as speech.
  upstreamForm.append("tag_audio_events", "false");
  // English only for now, so speech is never misheard as Italian or Arabic.
  upstreamForm.append("language_code", "eng");
  upstreamForm.append("file", audio, audio.name || "utterance.m4a");

  const quota = overQuota(req, "stt"); // checked alongside the request, so transcribing starts no later
  const upstream = await fetch("https://api.elevenlabs.io/v1/speech-to-text", {
    method: "POST",
    headers: { "xi-api-key": API_KEY },
    body: upstreamForm,
  });

  const blocked = await quota;
  if (blocked) {
    await upstream.body?.cancel();
    return blocked;
  }

  if (!upstream.ok) {
    const detail = await upstream.text();
    console.error("stt failed", upstream.status, detail);
    return new Response(detail, { status: upstream.status });
  }

  const { text, language_code, words } = await upstream.json();
  return Response.json({ text, language_code, words });
}));
