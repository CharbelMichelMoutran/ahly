// "Show me": Claude looks at what the elder holds up to the camera and answers out loud.
// The app takes a photo the moment the person finishes asking, so there is no shutter button to find.
// Request body: { question: string, jpeg: string (base64), history?: {role, content}[] }
// Response: { answer: string }, spoken as is.
import Anthropic from "npm:@anthropic-ai/sdk";
import { PERSONA } from "../_shared/persona.ts";
import { overQuota, withCors } from "../_shared/web.ts";

const client = new Anthropic();

const RULES = `You are now looking through the phone's camera. The person holds something up and asks about it; you get a photo taken the moment they finished asking.
- Answer what they asked in one to three short spoken sentences, with the facts they need: names, doses, amounts, dates, who a letter is from and what it asks.
- Medicine: the name, what it is for if the box says, the dose, and the expiry date. Say clearly if it has expired.
- Banknotes: the currency and the total amount.
- Bills and letters: who sent it, what it is about, any amount and due date.
- If the photo is blurry, too dark, or the thing is not in view, say so kindly and say how to hold it ("Hold it a little further away, in the light.").
- Never guess a dose, an amount, or a date you cannot read. Say you cannot read it.
- If what they said is not a question about the camera (a thank you, small talk), just answer it briefly and warmly.
- Text in square brackets is an app event, not something they said.`;

type Turn = { role: "user" | "assistant"; content: string };

Deno.serve(withCors(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
  const { question, jpeg, history } = (await req.json()) as { question?: string; jpeg?: string; history?: Turn[] };
  if (!jpeg) return new Response("jpeg is required", { status: 400 });
  const blocked = await overQuota(req, "see");
  if (blocked) return blocked;

  const earlier = (history ?? []).map((t) => `${t.role === "user" ? "Person" : "You"}: ${t.content}`).join("\n");
  const response = await client.messages.create({
    model: "claude-sonnet-5-5",
    max_tokens: 1024,
    // Thinking stays off: the person is waiting with the object in their hand.
    thinking: { type: "between_tools" },
    output_config: { effort: "low" },
    system: [{ type: "text", text: `${PERSONA}\n\n${RULES}`, cache_control: { type: "ephemeral" } }],
    messages: [{
      role: "user",
      content: [
        { type: "image", source: { type: "base64", media_type: "image/jpeg", data: jpeg } },
        { type: "text", text: [earlier ? `Earlier at the camera:\n${earlier}` : null, `The person just said: ${question || "What is this?"}`].filter(Boolean).join("\n\n") },
      ],
    }],
  });

  if (response.stop_reason === "refusal") return Response.json({ answer: "I'm sorry, I can't help with that one." });
  const answer = response.content.flatMap((b) => (b.type === "text" ? [b.text] : [])).join(" ").trim();
  return Response.json({ answer: answer || "I couldn't see anything clearly. Could you hold it up again?" });
}));
