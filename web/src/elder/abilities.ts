// The browser versions of ios/Elder/Abilities.swift. A web page cannot dial, text or open WhatsApp on its own,
// so each of those becomes a big button she taps (her direct yes, as in the iPhone app). Reminders ring only
// while the page stays open. Email, places and the daily chat are iPhone-only, and the server leaves them out.

/// Something she can tap to finish what Ahly prepared: open WhatsApp, start a call, open Messages or Maps.
export type ActionCard = { title: string; detail: string; button: string; href: string; emergency?: boolean };

export type Reminder = { id: number; message: string; at: Date; repeat: "none" | "daily" | "weekly"; timer: number };

/// Digits with an optional leading +, or null when `to` is a name rather than a number.
function phoneNumber(to: string): string | null {
  const digits = to.replace(/[^\d+]/g, "");
  return digits.replace(/\D/g, "").length >= 7 ? digits : null;
}

const noNumber = (ability: string, to: string) =>
  `[${ability}: no number was found for "${to}", because the web demo has no contacts. Ask them for the number, then try again with it.]`;

export class Abilities {
  reminders: Reminder[] = [];
  private nextID = 1;

  /// Shows a card for her to tap. Set by the screen.
  show: (card: ActionCard) => void = () => {};
  /// Called when a reminder goes off, so Ahly can say it out loud.
  ring: (message: string) => void = () => {};

  async run(name: string, input: Record<string, string>): Promise<string | null> {
    switch (name) {
      case "call_red_cross":
        this.show({ title: "Call 911", detail: "Your family has been told. Tap to call emergency services.", button: "Call 911", href: "tel:911", emergency: true });
        return null;
      case "send_whatsapp": {
        const number = phoneNumber(input.to ?? "");
        if (!number) return noNumber(name, input.to ?? "");
        this.show({ title: `WhatsApp to ${input.to}`, detail: input.message ?? "", button: "Open WhatsApp", href: `https://wa.me/${number.replace("+", "")}?text=${encodeURIComponent(input.message ?? "")}` });
        return `[send_whatsapp: a button to open WhatsApp with the message is on the screen. Tell them to tap Open WhatsApp, then the green Send arrow.]`;
      }
      case "send_text": {
        const number = phoneNumber(input.to ?? "");
        if (!number) return noNumber(name, input.to ?? "");
        this.show({ title: `Text to ${input.to}`, detail: input.message ?? "", button: "Open Messages", href: `sms:${number}?&body=${encodeURIComponent(input.message ?? "")}` });
        return `[send_text: a button to open Messages with the text is on the screen. Tell them to tap Open Messages, then the blue Send arrow.]`;
      }
      case "call_person": {
        const number = phoneNumber(input.to ?? "");
        if (!number) return noNumber(name, input.to ?? "");
        this.show({ title: `Call ${input.to}`, detail: number, button: "Call", href: `tel:${number}` });
        return `[call_person: a Call button is on the screen. Tell them to tap it.]`;
      }
      case "directions": {
        const place = input.place ?? "";
        this.show({ title: place, detail: "Directions open in Google Maps.", button: "Show the way", href: `https://www.google.com/maps/dir/?api=1&destination=${encodeURIComponent(place)}` });
        return `[directions: a Show the way button is on the screen; it opens Google Maps.]`;
      }
      case "find_places":
        return `[find_places: places nearby are only in the iPhone app. Use web_search for "${input.query}" near where they live instead, or ask where they are.]`;
      case "set_reminder":
        return this.setReminder(input.message ?? "", input.time ?? "", (input.repeat as Reminder["repeat"]) ?? "none");
      case "list_reminders":
        if (!this.reminders.length) return "[list_reminders: no reminders are set]";
        return `[list_reminders: ${this.reminders.map((r) => `${when(r.at)}${how(r.repeat)}: "${r.message}"`).join(" | ")}]`;
      case "cancel_reminder": {
        const which = (input.which ?? "").toLowerCase();
        const matches = this.reminders.filter((r) => r.message.toLowerCase().includes(which) || which.includes(r.message.toLowerCase()));
        if (!matches.length) return `[cancel_reminder: no reminder matches "${input.which}", so nothing was cancelled]`;
        for (const r of matches) clearTimeout(r.timer);
        this.reminders = this.reminders.filter((r) => !matches.includes(r));
        return `[cancel_reminder: cancelled ${matches.map((r) => `"${r.message}"`).join(", ")}]`;
      }
      default:
        return `[${name}: this is only available in the iPhone app, so nothing was done]`;
    }
  }

  /// `time` is local time as yyyy-MM-ddTHH:mm, the same format the iPhone app gets.
  private setReminder(message: string, time: string, repeat: Reminder["repeat"]): string {
    const at = new Date(time);
    if (Number.isNaN(at.getTime())) return `[set_reminder: the time "${time}" was not understood, so nothing was set]`;
    if (repeat === "none" && at <= new Date()) return `[set_reminder: ${time} has already passed, so nothing was set]`;
    const reminder: Reminder = { id: this.nextID++, message, at, repeat, timer: 0 };
    this.schedule(reminder);
    this.reminders.push(reminder);
    return `[set_reminder: set for ${when(at)}${how(repeat)}: "${message}". On this web demo it only rings while the page stays open; say so briefly.]`;
  }

  private schedule(reminder: Reminder) {
    const step = reminder.repeat === "daily" ? 86_400_000 : reminder.repeat === "weekly" ? 7 * 86_400_000 : 0;
    while (step && reminder.at.getTime() <= Date.now()) reminder.at = new Date(reminder.at.getTime() + step);
    // Timers longer than about 24 days overflow; such a reminder simply never rings in a demo tab.
    reminder.timer = window.setTimeout(() => {
      this.ring(reminder.message);
      if (step) {
        reminder.at = new Date(reminder.at.getTime() + step);
        this.schedule(reminder);
      } else {
        this.reminders = this.reminders.filter((r) => r !== reminder);
      }
    }, Math.min(reminder.at.getTime() - Date.now(), 2 ** 31 - 1));
  }
}

const when = (d: Date) => d.toLocaleString("en-US", { weekday: "long", month: "long", day: "numeric", hour: "numeric", minute: "2-digit" });
const how = (r: Reminder["repeat"]) => (r === "daily" ? ", every day" : r === "weekly" ? ", every week" : "");
