import { HttpError, Session } from "../lib/supabase";

export type Alert = { id: number; kind: string; content: string; created_at: string };
export type Day = { day: string; summary: string };
/// The weekly "changes noticed" card from the daily memory chats. Status is off, baseline, waiting, steady, or changes.
export type Memory = { status: string; done: number; needed: number; lines: string[]; doctor: boolean };
export type Feed = {
  linked: boolean;
  demo?: boolean;
  elder?: { id: string; name: string | null };
  alerts?: Alert[];
  days?: Day[];
  memory?: Memory;
};
export type FamilyNote = {
  id: number;
  author_id: string;
  content: string;
  tell_her: boolean;
  delivered_at: string | null;
  created_at: string;
};
export type Link = { elder_id: string; name: string };

export class WrongCode extends Error {}

/// Plain-language message for anything the backend throws.
export function describe(error: unknown): string {
  if (error instanceof WrongCode) return "That code didn't work. It may have expired or been used already. Ask for a new one.";
  if (error instanceof HttpError) {
    if (error.body.includes("too many attempts")) return "Too many tries. Please wait an hour, or ask for a new code.";
    return `Something went wrong on our side (error ${error.status}). Please try again.`;
  }
  return "Couldn't reach Ahly. Check your connection and try again.";
}

/// Calls Supabase as the signed-in family member. Row-level security decides what they can see:
/// alerts, summaries, and notes for their elder, never raw memories.
export function familyAPI(session: Session) {
  return {
    async feed(): Promise<Feed> {
      return (await session.function("family-feed", {})).json();
    },

    /// Links this family member to the elder behind the code.
    async join(code: string, name: string) {
      const elder = await session.rest("rpc/join_family", "POST", { invite_code: code, member_name: name });
      if (elder === null) throw new WrongCode();
    },

    async joinDemo(name: string) {
      await session.function("family-demo", { name });
    },

    async myLink(): Promise<Link | null> {
      const links = await session.rest<Link[]>(`family_links?select=elder_id,name&family_id=eq.${await session.userID()}`);
      return links[0] ?? null;
    },

    async rename(name: string, elderID: string) {
      await session.rest(`family_links?elder_id=eq.${elderID}&family_id=eq.${await session.userID()}`, "PATCH", { name });
    },

    async unlink(elderID: string) {
      await session.rest(`family_links?elder_id=eq.${elderID}&family_id=eq.${await session.userID()}`, "DELETE");
    },

    /// Creates a one-time code another family member can use within 7 days.
    async createInvite(elderID: string): Promise<string> {
      return session.rest<string>("rpc/create_invite", "POST", { elder: elderID });
    },

    async notes(elderID: string): Promise<FamilyNote[]> {
      return session.rest<FamilyNote[]>(`family_notes?select=*&elder_id=eq.${elderID}&order=created_at.desc`);
    },

    async addNote(content: string, tellHer: boolean, elderID: string) {
      await session.rest("family_notes", "POST", { elder_id: elderID, content, tell_her: tellHer });
    },

    async deleteNote(id: number) {
      await session.rest(`family_notes?id=eq.${id}`, "DELETE");
    },
  };
}
