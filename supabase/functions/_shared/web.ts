// What the web demo (web/) needs from the functions it calls: CORS, so a browser may call them, and a daily
// quota, so a public link cannot run up the Claude and ElevenLabs bills.
import { clientFor } from "./elder.ts";

const CORS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

/// Answers the browser's preflight and adds the CORS headers to every response. The iPhone apps ignore them.
export function withCors(handler: (req: Request) => Promise<Response> | Response) {
  return async (req: Request): Promise<Response> => {
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS });
    const response = await handler(req);
    const headers = new Headers(response.headers);
    for (const [key, value] of Object.entries(CORS)) headers.set(key, value);
    return new Response(response.body, { status: response.status, statusText: response.statusText, headers });
  };
}

/// Calls allowed per day: per signed-in user, and for everyone together. A real elder talks far less than
/// the per-user limit; the overall limit is the backstop against new anonymous users made in bulk.
const LIMITS = {
  chat: { perUser: 150, overall: 3000 },
  stt: { perUser: 150, overall: 3000 },
  tts: { perUser: 600, overall: 12000 },
  see: { perUser: 30, overall: 300 },
} as const;

/// Counts one call and returns a 429 response when a limit is reached, or null to go ahead.
/// Requests without a signed-in user are turned away, since there is nobody to count them against.
export async function overQuota(req: Request, kind: keyof typeof LIMITS): Promise<Response | null> {
  const { perUser, overall } = LIMITS[kind];
  const { data, error } = await clientFor(req).rpc("use_quota", { kind, per_user: perUser, overall });
  if (error) {
    console.error("quota check failed", kind, error.message);
    // Without a user, the database refuses the call ("sign in first", or "permission denied" for the anon role).
    const noUser = error.message.includes("sign in") || error.message.includes("permission denied");
    return noUser ? new Response("sign in first", { status: 401 }) : null; // fail open on our own errors
  }
  if (data === true) return null;
  return new Response("Ahly has talked a lot today. Please try again tomorrow.", { status: 429 });
}
