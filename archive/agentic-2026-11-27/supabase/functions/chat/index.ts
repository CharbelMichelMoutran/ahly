// Streams a spoken-style reply from Claude as server-sent events.
// Request body: { messages: Anthropic.MessageParam[] }
// Response events: data: {"text": "..."} per chunk, then data: {"action": {name, input}} if Claude wants the app
// to do something on the phone, then data: {"done": true, "stop_reason": "..."}.
// The app runs the action and, for look_up_contacts, sends the result back as an event like
// "[names saved in the phone's contacts: ...]" in the next request.
import Anthropic from "npm:@anthropic-ai/sdk";
import { PERSONA } from "../_shared/persona.ts";
import { clientFor, describe, elderId, type Family, loadFamily, loadMemories, loadProfile, pending } from "../_shared/elder.ts";
import { updateMemory } from "../_shared/memory.ts";

const client = new Anthropic(); // reads ANTHROPIC_API_KEY from the function secrets

import { PHONE_TOOLS, TOOL_RULES } from "./tools.ts";

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });

  // `now` is the phone's local date and time, so reminders and "tomorrow" mean the right day.
  const { messages, now } = (await req.json()) as { messages: Anthropic.MessageParam[]; now?: string };
  if (!Array.isArray(messages) || messages.length === 0) {
    return new Response("messages is required", { status: 400 });
  }

  const db = clientFor(req);
  const id = await elderId(db);
  const noFamily: Family = { members: [], notes: [] };
  const [profile, memories, family] = id
    ? await Promise.all([loadProfile(db, id), loadMemories(db, id), loadFamily(db, id)])
    : [null, [], noFamily];

  // Conversation runs on Haiku with thinking off and low effort: latency matters most when talking.
  // The persona block is stable and cached; the per-elder block follows it.
  const stream = client.messages.stream({
    model: "claude-haiku-5-5",
    max_tokens: 1024, // replies are deliberately short spoken lines
    thinking: { type: "disabled" },
    output_config: { effort: "low" },
    system: [
      { type: "text", text: `${PERSONA}\n\n${TOOL_RULES}`, cache_control: { type: "ephemeral" } },
      { type: "text", text: describe(profile, memories, family) },
      { type: "text", text: `Right now on the person's phone it is ${now ?? "unknown"}.` },
    ],
    tools: PHONE_TOOLS,
    messages,
  });

  const encoder = new TextEncoder();
  const send = (controller: ReadableStreamDefaultController, payload: unknown) =>
    controller.enqueue(encoder.encode(`data: ${JSON.stringify(payload)}\n\n`));

  const body = new ReadableStream({
    async start(controller) {
      stream.on("text", (text) => send(controller, { text }));
      try {
        const final = await stream.finalMessage();
        const toolUse = final.content.find((b) => b.type === "tool_use");
        if (toolUse?.type === "tool_use") send(controller, { action: { name: toolUse.name, input: toolUse.input } });
        send(controller, { done: true, stop_reason: final.stop_reason });

        const lastUser = messages[messages.length - 1];
        const reply = final.content.flatMap((b) => (b.type === "text" ? [b.text] : [])).join("");
        // App events like [opened the app] skip the memory pass, unless the greeting may have
        // passed on a family message that now needs to be marked as delivered.
        const waiting = pending(family);
        const isEvent = typeof lastUser.content === "string" && lastUser.content.startsWith("[");
        if (id && typeof lastUser.content === "string" && (!isEvent || waiting.notes.length || waiting.members.length)) {
          EdgeRuntime.waitUntil(
            updateMemory(db, id, memories, family, lastUser.content, reply).catch((e) => console.error("memory update failed", e)),
          );
        }
      } catch (error) {
        console.error("chat stream failed", error);
        send(controller, { error: error instanceof Anthropic.APIError ? error.message : "stream failed" });
      }
      controller.close();
    },
  });

  return new Response(body, {
    headers: { "Content-Type": "text/event-stream", "Cache-Control": "no-cache" },
  });
});
