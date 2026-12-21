// Talks to the same Supabase project as the iOS apps. The anon key is public by design; the real API keys
// stay in the function secrets. Each app (elder, family) keeps its own anonymous user, so the split-screen
// demo can run both in one browser.

export const PROJECT_URL = "https://uugmynzffcmunlkumcrr.supabase.co";
export const ANON_KEY =
  "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InV1Z215bnpmZmNtdW5sa3VtY3JyIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTU2NTkwMzYsImV4cCI6MjExMTIzNTAzNn0.NvUWCXhPNHId2ypatDxjCkWIw6VWu9-Cdw0IthoBK8w";

export class HttpError extends Error {
  status: number;
  body: string;
  constructor(status: number, body: string) {
    super(`HTTP ${status}`);
    this.status = status;
    this.body = body;
  }
}

type Stored = { accessToken: string; refreshToken: string; expiresAt: number; userID: string };

function load(key: string): Stored | null {
  try {
    const raw = localStorage.getItem(key);
    return raw ? (JSON.parse(raw) as Stored) : null;
  } catch {
    return null;
  }
}

function save(key: string, value: Stored | null) {
  try {
    if (value) localStorage.setItem(key, JSON.stringify(value));
    else localStorage.removeItem(key);
  } catch {
    // Private windows can block storage; the session then lasts only as long as the tab.
  }
}

/// An anonymous Supabase user, signed up on first use and refreshed as needed.
export class Session {
  private stored: Stored | null;
  private pending: Promise<string> | null = null;
  private key: string;

  constructor(key: string) {
    this.key = key;
    this.stored = load(key);
  }

  async accessToken(): Promise<string> {
    const s = this.stored;
    if (s && s.expiresAt > Date.now() + 60_000) return s.accessToken;
    // Concurrent callers share one signup or refresh.
    this.pending ??= (s
      ? this.auth("token?grant_type=refresh_token", { refresh_token: s.refreshToken }).catch(() => this.auth("signup", {}))
      : this.auth("signup", {})
    ).finally(() => (this.pending = null));
    return this.pending;
  }

  async userID(): Promise<string> {
    await this.accessToken();
    return this.stored!.userID;
  }

  /// Forgets this anonymous user, so the next call starts fresh.
  signOut() {
    this.stored = null;
    save(this.key, null);
  }

  private async auth(path: string, body: object): Promise<string> {
    const response = await fetch(`${PROJECT_URL}/auth/v1/${path}`, {
      method: "POST",
      headers: { apikey: ANON_KEY, "Content-Type": "application/json" },
      body: JSON.stringify(body),
    });
    if (!response.ok) throw new HttpError(response.status, await response.text());
    const reply = await response.json();
    this.stored = {
      accessToken: reply.access_token,
      refreshToken: reply.refresh_token,
      expiresAt: Date.now() + reply.expires_in * 1000,
      userID: reply.user.id,
    };
    save(this.key, this.stored);
    return this.stored.accessToken;
  }

  async headers(): Promise<Record<string, string>> {
    return { apikey: ANON_KEY, Authorization: `Bearer ${await this.accessToken()}`, "Content-Type": "application/json" };
  }

  /// POST to an edge function and return the raw response (callers stream or parse it).
  async function(name: string, body: unknown, init: RequestInit = {}): Promise<Response> {
    const response = await fetch(`${PROJECT_URL}/functions/v1/${name}`, {
      method: "POST",
      headers: await this.headers(),
      body: JSON.stringify(body),
      ...init,
    });
    if (!response.ok) throw new HttpError(response.status, await response.text());
    return response;
  }

  /// PostgREST call under row-level security. Returns parsed JSON, or null for an empty body.
  async rest<T = unknown>(path: string, method = "GET", body?: unknown, extra: Record<string, string> = {}): Promise<T> {
    const response = await fetch(`${PROJECT_URL}/rest/v1/${path}`, {
      method,
      headers: { ...(await this.headers()), ...extra },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    if (!response.ok) throw new HttpError(response.status, text);
    return (text ? JSON.parse(text) : null) as T;
  }
}

export const familySession = new Session("ahly.family.session");
export const elderSession = new Session("ahly.elder.session");

/// Summaries are filed by day in the server's time zone (family-feed's TIME_ZONE), so the web matches it.
export const TIME_ZONE = "Asia/Beirut";

export function dayString(date = new Date()): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone: TIME_ZONE, year: "numeric", month: "2-digit", day: "2-digit" }).format(date);
}

/// "Today", "Yesterday", or "Tuesday, Nov 24".
export function dayLabel(day: string): string {
  if (day === dayString()) return "Today";
  if (day === dayString(new Date(Date.now() - 86_400_000))) return "Yesterday";
  const date = new Date(`${day}T12:00:00Z`);
  return new Intl.DateTimeFormat("en-US", { weekday: "long", month: "short", day: "numeric", timeZone: "UTC" }).format(date);
}

/// "5 minutes ago", "yesterday", "3 days ago".
export function relative(iso: string): string {
  const seconds = (new Date(iso).getTime() - Date.now()) / 1000;
  const format = new Intl.RelativeTimeFormat("en", { numeric: "auto" });
  const steps: [Intl.RelativeTimeFormatUnit, number][] = [["second", 60], ["minute", 60], ["hour", 24], ["day", 7], ["week", 4.35], ["month", 12]];
  let value = seconds;
  for (const [unit, size] of steps) {
    if (Math.abs(value) < size) return format.format(Math.round(value), unit);
    value /= size;
  }
  return format.format(Math.round(value), "year");
}
