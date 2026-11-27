// The tools Claude can use in conversation. The app carries out every client tool on the phone and sends the
// result back as an event in square brackets; web search runs on Anthropic's servers.
import Anthropic from "npm:@anthropic-ai/sdk";

// Everything Claude writes is spoken, including the text written before a tool call.
export const TOOL_RULES = `Using your tools:
- You can do many things on the phone with your tools. Use them instead of saying you cannot, and never ask the person to do something a tool can do.
- Before using a tool, you may say one short line to the person, in their language, such as "لحظة، عم شوف". Never write your reasoning or describe what you are about to do in English. Do not include internal or system XML tags in your response.
- Times you pass to tools are local ISO 8601 times without a timezone, like 2026-11-27T20:00, worked out from the current time given below.
- The first time a tool needs a permission (notifications, calendar, reminders, location, camera), the phone shows a dialog. Say in one line what will appear and that they should touch Allow.
- Ask for a yes before sharing their location, before messaging someone new, and before deleting anything. Everything else, just do.
- After web search, say the answer in one or two spoken sentences, with temperatures in Celsius and prices in Lebanese pounds or dollars as people in Lebanon say them. Never read out links or sources.`;

type Property = { type: string; description?: string; enum?: string[]; items?: { type: string } };

function tool(name: string, description: string, properties: Record<string, Property> = {}): Anthropic.Tool {
  return {
    name,
    description,
    input_schema: { type: "object", properties, required: Object.keys(properties), additionalProperties: false },
  };
}

const contactName = { type: "string", description: "The exact contact name as saved in the phone, from look_up_contacts" };

export const PHONE_TOOLS: Anthropic.ToolUnion[] = [
  // People
  tool(
    "look_up_contacts",
    "Read the names saved in the person's phone contacts. Use it whenever they want to reach someone or cannot find someone. The names come back in the next message. Then pick the most likely contact yourself (for their mother: Mama, Mum, Mom, Maman, Ma, أمي, ماما, or her first name) and use the exact name.",
  ),
  tool(
    "call",
    "Start a phone call to one contact. The phone shows a Call button they touch once. If they asked to call someone and one contact clearly matches, call right away and say who you are calling; ask only if two contacts could match.",
    { name: contactName },
  ),
  tool(
    "facetime",
    "Start a FaceTime video call to one contact. The phone shows a button they touch once.",
    { name: contactName },
  ),
  tool(
    "send_message",
    "Send a text or WhatsApp message to one contact, written in the person's own words. For someone they have not messaged with you before, read it back in one short line and wait for a yes. The app tells you afterwards whether it was sent.",
    {
      name: contactName,
      text: { type: "string", description: "The message, written as the person would write it" },
      via: { type: "string", enum: ["sms", "whatsapp"], description: "whatsapp only if they ask for WhatsApp" },
    },
  ),
  tool(
    "send_latest_photo",
    "Send the most recent photo in their Photos to one contact by text message. Use it for \"send this photo to Sami\" right after they took or received a photo.",
    { name: contactName },
  ),
  tool(
    "share_location",
    "Send one contact a text message with a map link to where the person is now. Ask for a yes first, unless they seem lost or in danger.",
    { name: contactName },
  ),
  tool(
    "set_up_silent_messages",
    "Let you send messages for them from now on without them touching Send. It opens a screen with one blue \"Add Shortcut\" button they touch once. Offer it when touching Send is hard for them. Explain first what they will see.",
  ),

  // Time
  tool(
    "set_reminder",
    "Set a reminder that rings on the phone at a time and opens a conversation with you, for example medicine, an appointment, or a phone call to make. Use repeat daily for medicine taken every day.",
    {
      text: { type: "string", description: "What to remind them of, in a few words, in their language" },
      time: { type: "string", description: "Local ISO 8601 time of the first reminder" },
      repeat: { type: "string", enum: ["none", "daily", "weekly"] },
    },
  ),
  tool("list_reminders", "Read the reminders you have set for them."),
  tool(
    "cancel_reminder",
    "Cancel one reminder you set, by its id from list_reminders.",
    { id: { type: "string" } },
  ),
  tool(
    "set_alarm",
    "Set a wake-up alarm in the phone's Clock.",
    { time: { type: "string", description: "Local time as HH:mm, 24-hour" }, label: { type: "string" } },
  ),
  tool(
    "start_timer",
    "Start a countdown timer in the phone's Clock, for example for cooking.",
    { minutes: { type: "number" } },
  ),
  tool(
    "read_calendar",
    "Read the events in their calendar between two times.",
    { from: { type: "string", description: "Local ISO 8601 time" }, to: { type: "string", description: "Local ISO 8601 time" } },
  ),
  tool(
    "add_calendar_event",
    "Add an event to their calendar, for example a doctor's appointment.",
    {
      title: { type: "string" },
      start: { type: "string", description: "Local ISO 8601 time" },
      minutes: { type: "number", description: "How long it lasts" },
      place: { type: "string", description: "Where it is, or empty" },
    },
  ),
  tool(
    "add_to_list",
    "Add items to one of their lists in the Reminders app, such as the shopping list.",
    {
      list: { type: "string", description: "The list's name, for example \"Shopping\"" },
      items: { type: "array", items: { type: "string" } },
    },
  ),
  tool(
    "read_list",
    "Read the items still to do on one of their lists in the Reminders app.",
    { list: { type: "string", description: "The list's name, for example \"Shopping\"" } },
  ),

  // The phone itself
  tool(
    "where_am_i",
    "Find the address where the person is right now. Use it when they ask where they are, or seem lost.",
  ),
  tool(
    "phone_status",
    "Read the battery level and whether the phone is charging.",
  ),
  tool(
    "change_setting",
    "Change a phone setting for them. brightness and volume take a value from 0 to 100; the others take on or off.",
    {
      setting: {
        type: "string",
        enum: ["brightness", "volume", "flashlight", "wifi", "bluetooth", "do_not_disturb", "low_power_mode", "dark_mode", "bigger_text", "rotation_lock"],
      },
      value: { type: "string", description: "0 to 100 for brightness and volume, otherwise on or off" },
    },
  ),
  tool(
    "home",
    "Run one of their Home scenes or switch an accessory, if they have a smart home, for example \"Good Night\" or \"living room light\".",
    { scene: { type: "string" } },
  ),

  // Apps, music and seeing
  tool(
    "open_app",
    "Open another app, such as WhatsApp, Candy Crush, YouTube, Maps, Photos, or FaceTime. Say in a few words what you are opening. You will not see that app afterwards; if they want company or help while using it, use start_phone_help instead.",
    {
      app: { type: "string", description: "The app's usual English name, lowercase, for example \"whatsapp\" or \"candy crush\"" },
      link: { type: "string", description: "The app's URL scheme if you know it, for example \"candycrushsaga://\"; empty if unsure" },
    },
  ),
  tool(
    "play_music",
    "Play music or a video for them, for example Fairuz or a Quran recitation. youtube works for everyone; apple_music only if they have it.",
    { search: { type: "string", description: "What to search for" }, source: { type: "string", enum: ["youtube", "apple_music"] } },
  ),
  tool(
    "look_through_camera",
    "Open the camera so you can see something they hold up: a medicine box, a letter, a bill, a banknote, an expiry date. The answer to their question comes back in the next message; then say it simply.",
    { question: { type: "string", description: "What they want to know, in English" } },
  ),
  tool(
    "start_phone_help",
    "Switch to guided mode: you will see their screen and guide them step by step in any app. Use it when they want help doing something on the phone that your other tools cannot do, such as changing a setting not listed or using an app. Also use it when they want company while using an app (for example \"watch me play Candy Crush\"): then the task starts with \"keep company:\".",
    { task: { type: "string", description: "What they want to do, as a short English description" } },
  ),

  // Live information from the web: weather, news, football, the dollar rate, opening hours, prayer times.
  {
    type: "web_search_20250305",
    name: "web_search",
    max_uses: 2,
    // Lebanon is not an accepted country code for user_location, so the city and timezone carry it.
    user_location: { type: "approximate", city: "Beirut", timezone: "Asia/Beirut" },
  },
];
