// Camera eyes: Claude looks at one photo the elder took and answers one question about it.
// Request body: { question: string, jpeg: string (base64) }
// Response: { answer: string }, a short factual answer in English that the conversation then says simply.
import Anthropic from "npm:@anthropic-ai/sdk";

const client = new Anthropic();

const RULES = `You are the eyes of an elderly person in Lebanon. They held something up to their phone camera and asked a question.
Answer in plain English in at most three short sentences, with the facts they need: names, doses, amounts, dates, who a letter is from and what it asks.
- Medicine: the name, what it is for if the box says, the dose, and the expiry date. Say clearly if it has expired.
- Banknotes: the currency and the total amount.
- Bills and letters: who sent it, what it is about, any amount and due date.
- If the photo is blurry, too dark, or the thing is not in view, say so and say how to hold it better.
- Never guess a dose or a date you cannot read. Say you cannot read it.`;

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
  const { question, jpeg } = (await req.json()) as { question?: string; jpeg?: string };
  if (!jpeg) return new Response("jpeg is required", { status: 400 });

  const response = await client.messages.create({
    model: "claude-sonnet-5-5",
    max_tokens: 1024,
    // Thinking stays off: the person is waiting with the object in their hand.
    thinking: { type: "between_tools" },
    output_config: { effort: "low" },
    system: RULES,
    messages: [{
      role: "user",
      content: [
        { type: "image", source: { type: "base64", media_type: "image/jpeg", data: jpeg } },
        { type: "text", text: question || "What is this?" },
      ],
    }],
  });

  if (response.stop_reason === "refusal") return Response.json({ answer: "I cannot help with this photo." });
  const answer = response.content.flatMap((b) => (b.type === "text" ? [b.text] : [])).join(" ").trim();
  return Response.json({ answer: answer || "I could not see anything clearly." });
});
