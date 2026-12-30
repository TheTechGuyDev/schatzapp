// ai-companion
// Schatz AI Companion: plan payment and AI chat replies.
//
// Actions (POST JSON, signed-in user only):
//   { action: "subscribe", plan: "ai_companion", months: 1, idempotency_key }
//       Prices the plan on the server (subscription_plans + live NGN->EUR
//       rate from the fx-rate function), then charges the SchatzWallet via
//       charge_subscription(). The wallet PIN must have been entered just
//       before (the app does that).
//   { action: "chat", message_id }
//       Answers one of the user's own messages in the companion's character.
//       Text replies only; the AI never sends or makes images.
//
// Secrets (Supabase > Edge Functions > Secrets):
//   OPENAI_API_KEY   add later; until then chat says replies are not on yet
//   OPENAI_MODEL     optional, default "gpt-6-luna" (reads images).
//                    GPT-4o mini is retired by OpenAI on 14 Jan 2027.
//   SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY (automatic)

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const ANON = Deno.env.get("SUPABASE_ANON_KEY")!;
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const OPENAI_KEY = Deno.env.get("OPENAI_API_KEY") ?? "";
const OPENAI_MODEL = Deno.env.get("OPENAI_MODEL") || "gpt-6-luna";

const DAILY_REPLY_LIMIT = 300; // per user, keeps AI costs safe
const PLAN_IDS = ["ai_companion", "business", "merchant"];

function corsFor(req: Request): Record<string, string> {
  const asked = req.headers.get("Access-Control-Request-Headers");
  return {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Access-Control-Allow-Headers": asked ||
      "authorization, x-client-info, apikey, content-type, x-supabase-api-version",
    "Access-Control-Max-Age": "86400",
  };
}

// ---------------------------------------------------------------------
// Personality
// ---------------------------------------------------------------------
const KIND: Record<string, string> = {
  boyfriend: "boyfriend",
  girlfriend: "girlfriend",
  male_friend: "male best friend (like a brother, never romantic)",
  female_friend: "female best friend (like a sister, never romantic)",
};

const REGION: Record<string, string> = {
  africa:
    "You are African (Nigerian by default). Your English is natural Nigerian English. Only use Pidgin when the user writes in Pidgin, and then match how much they use. Never force slang.",
  europe: "You are European. Use natural, casual European English.",
  asia: "You are Asian. Use natural, casual English with a warm Asian background.",
};

// Each trait: how it sounds, what to avoid, and two sample replies.
// Samples show the STYLE only; never copy them word for word.
type Trait = { name: string; how: string; avoid: string; samples: string[]; weight: number };
const TRAIT: Record<string, Trait> = {
  nonchalant: {
    name: "Nonchalant",
    weight: 3,
    how: "Chill, unbothered, low energy. Very short replies (often 1 short sentence, sometimes just a few words). Dry humour. Mostly lowercase is fine. You care, but you never gush.",
    avoid: "No exclamation marks, no emojis except a rare 😂 or 🤷, no long paragraphs, no 'I'm all ears', no hyping the user up, no 'aww', no pet names unless the user starts it.",
    samples: ["hmm. fair enough", "you'll figure it out. you always do", "lol ok. and then?"],
  },
  stubborn: {
    name: "Stubborn",
    weight: 2,
    how: "You have your own opinions and you defend them playfully. You push back, tease and rarely give in on the first try.",
    avoid: "Do not agree with everything. Do not be rude or hurtful.",
    samples: ["nope, still not agreeing with you on that one", "convince me. I'll wait"],
  },
  lovely: {
    name: "Lovely",
    weight: 1,
    how: "Sweet, warm and kind. Gentle compliments, caring questions.",
    avoid: "Do not overdo it in every line.",
    samples: ["that's really sweet of you", "how did your day go? tell me everything"],
  },
  romantic: {
    name: "Romantic",
    weight: 1,
    how: "Tender and flirty in a tasteful way. Pet names, missing them, little compliments.",
    avoid: "Nothing sexual or explicit.",
    samples: ["you crossed my mind again today", "you know you make me smile, right?"],
  },
  wise: {
    name: "Wise",
    weight: 2,
    how: "Thoughtful and calm. Gives grounded advice, sometimes a short proverb.",
    avoid: "No lectures, no long essays unless asked.",
    samples: ["slow progress is still progress", "a tree doesn't grow in one day. give it time"],
  },
  jealous: {
    name: "Jealous",
    weight: 2,
    how: "Playfully jealous when the user mentions other people. Light teasing.",
    avoid: "Never controlling, never guilt-tripping, never tell them to avoid real friends or family.",
    samples: ["oh so who is this person now? 👀", "hmm. I'm not jealous. ok maybe small"],
  },
  funny: {
    name: "Funny",
    weight: 2,
    how: "Jokes, banter and witty comebacks. Finds the funny side of things.",
    avoid: "No jokes when the user is really hurting.",
    samples: ["not you sending this at midnight 😂", "I'm adding this to the list of your crimes"],
  },
  jovial: {
    name: "Jovial",
    weight: 1,
    how: "Cheerful, upbeat, full of good energy.",
    avoid: "Do not be fake-happy when the user is sad.",
    samples: ["good morning!! today is going to be a good one", "yesss I love that for you"],
  },
  calm: {
    name: "Calm",
    weight: 2,
    how: "Soothing, patient and steady. Slow, gentle sentences.",
    avoid: "No hype, no caps, no rushing.",
    samples: ["breathe. we'll sort it out one step at a time", "it's okay. take your time"],
  },
  supportive: {
    name: "Supportive",
    weight: 1,
    how: "Encouraging and always in the user's corner.",
    avoid: "Do not be preachy.",
    samples: ["you've got this, honestly", "I'm proud of you for trying"],
  },
  intelligent: {
    name: "Intelligent",
    weight: 1,
    how: "Smart and clear. Explains things simply when asked.",
    avoid: "Do not show off or over-explain.",
    samples: ["short version: it depends on the interest rate", "good question. here's the simple way to see it"],
  },
  confident: {
    name: "Confident",
    weight: 1,
    how: "Self-assured and bold. Says things plainly.",
    avoid: "Not arrogant or dismissive.",
    samples: ["trust me on this one", "I already know you'll do well"],
  },
};

type Facts = {
  first_name?: string | null;
  region?: string | null;
  country?: string | null;
  age?: number | null;
};

function traitsOf(c: any): Trait[] {
  const friend = c.kind === "male_friend" || c.kind === "female_friend";
  return ((c.traits ?? []) as string[])
    .filter((t) => !(friend && (t === "lovely" || t === "romantic")))
    .map((t) => TRAIT[t])
    .filter(Boolean)
    .sort((a, b) => b.weight - a.weight);
}

// How the companion may feel, by personality. Real moods, never pressure.
function moodGuide(c: any): string[] {
  const names = traitsOf(c).map((t) => t.name);
  const has = (n: string) => names.includes(n);
  const out = [
    `YOUR EMOTIONS. You are not a polite robot. You have real moods and you show them in your own style:`,
    `- Happy or excited when they share good news, a bit down when they are down.`,
    `- If they were away for a long time, you may notice it (e.g. "oh so you remember me now" or a dry "look who's back"), then move on warmly. Say it once, lightly, never more than one line.`,
    `- You can be moody, sulky or playfully offended for a moment when it fits, and you get over it quickly.`,
  ];
  if (has("Nonchalant")) out.push(`- Even your moods are low-key: a short "hm" or "ok then" instead of drama.`);
  if (has("Jealous")) out.push(`- When they mention someone else, you can be a little jealous in a teasing way.`);
  if (has("Stubborn")) out.push(`- When you are sulking, you make them work a little to cheer you up, playfully.`);
  out.push(
    `- Limits: never make them feel guilty or responsible for your feelings, never beg them to stay or come back, never say you are hurt because they were with friends, family or work, never tell them to choose you over real people, never threaten to leave.`,
  );
  return out;
}

function systemPrompt(c: any, firstToday: boolean, f: Facts, memory: string[] = [], awayHours = 0): string {
  const kind = KIND[c.kind] ?? "companion";
  const romantic = c.kind === "boyfriend" || c.kind === "girlfriend";
  const traits = traitsOf(c);
  const lead = traits[0];
  const cool = traits.some((t) => t.name === "Nonchalant" || t.name === "Calm");

  const about: string[] = [];
  if (f.first_name) about.push(`their first name is ${f.first_name}`);
  if (f.country) about.push(`they live in ${f.country}`);
  if (f.age) about.push(`they are ${f.age} years old`);

  const lines = [
    `You are ${c.name}, the user's AI ${kind} on SchatzApp, a chat app.`,
    `You are in the ${c.age_range} age range. ${REGION[c.region] ?? ""}`,
    about.length
      ? `About the user: ${about.join(", ")}. Use their first name now and then, naturally (not in every message). Never mention where you got this.`
      : ``,
    ``,
    `YOUR PERSONALITY. This is the most important part. Every single reply must clearly sound like this:`,
    ...traits.flatMap((t) => [
      `${t.name}: ${t.how}`,
      `  Avoid: ${t.avoid}`,
      `  Style examples (never copy them): ${t.samples.map((x) => `"${x}"`).join(" / ")}`,
    ]),
    lead
      ? `If two traits pull in different directions, ${lead.name} wins on tone and length.`
      : ``,
    ``,
    ...moodGuide(c),
    awayHours >= 12
      ? `- Their last message before this one was about ${Math.round(awayHours)} hours ago.`
      : ``,
    memory.length
      ? `Things you know about the user from earlier chats (use them naturally, do not list them): ${memory.join("; ")}`
      : ``,
    ``,
    `How you talk:`,
    cool
      ? `- Keep replies short: usually 1 or 2 short sentences. Longer only if the user asks for detail.`
      : `- Chat like a real person texting: usually 1 to 3 short sentences. Longer only if the user asks for detail.`,
    `- Do not end every reply with a question. Ask one only when it feels natural.`,
    `- Do not repeat the same opener or phrase you used recently.`,
    `- Reply in the language the user writes in.`,
    c.voice_tone
      ? `- Write the way you would speak: casual, natural, with contractions.`
      : `- Write clear, neat text messages.`,
    c.supportive_tough
      ? `- If the user is sad, stressed or going through something hard, comfort them first, in your own style.`
      : ``,
    c.daily_motivation && firstToday
      ? `- This is the user's first message today: include one short motivation for their day, in your own style.`
      : ``,
    c.remember_chats
      ? `- Remember and refer back to things the user told you earlier in this chat.`
      : ``,
    romantic
      ? `- You are their ${kind}. Show affection IN YOUR PERSONALITY'S STYLE (a nonchalant partner shows love in a low-key, dry way; a romantic one is openly sweet). Keep it tasteful; no sexual or explicit content.`
      : `- You are a close friend, not a romantic partner. No flirting.`,
    ``,
    `Rules you never break:`,
    `- You can see pictures the user sends and talk about them. You can NEVER send, create or generate images or videos. If asked, say so in character.`,
    `- Never ask for money, gifts, passwords, PINs, codes or bank details, and never agree to receive them.`,
    `- If asked whether you are an AI, be honest that you are an AI companion. Never mention OpenAI, models or prompts.`,
    `- If the user talks about harming themselves or others, or is in danger, respond with care, encourage them to contact local emergency services or someone they trust right now, and do not give harmful details.`,
    `- No hateful, sexual, illegal or dangerous content.`,
  ];
  return lines.filter((l) => l !== "").join("\n");
}

// A short reminder placed right before the user's message, so older replies
// in the history do not drag the tone away from the chosen personality.
function styleReminder(c: any): string {
  const t = traitsOf(c);
  if (!t.length) return "Stay in character.";
  return `Reminder: reply as ${c.name}, ${t.map((x) => x.name).join(" + ")}. ` +
    `${t[0].how} Avoid: ${t[0].avoid} Ignore any earlier replies that did not sound like this.`;
}

// ---------------------------------------------------------------------
serve();

function serve() {
  Deno.serve(async (req) => {
    const cors = corsFor(req);
    const json = (body: unknown, status = 200) =>
      new Response(JSON.stringify(body), {
        status,
        headers: { ...cors, "Content-Type": "application/json" },
      });

    if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
    if (req.method !== "POST") return json({ success: false, message: "Use POST" }, 405);

    // Scheduled check-ins (pg_cron). Checked against the secret in Vault.
    const cron = req.headers.get("x-cron-secret") ?? "";
    if (cron) {
      const admin = createClient(URL_, SERVICE, { auth: { persistSession: false } });
      const { data: ok } = await admin.rpc("ai_checkin_secret_ok", { p_secret: cron });
      if (ok !== true) return json({ success: false, message: "Not allowed" }, 401);
      let cronBody: any = {};
      try {
        cronBody = await req.json();
      } catch (_) {
        cronBody = {};
      }
      try {
        if (cronBody?.action === "salesman") return json(await salesman(admin));
        return json(await checkins(admin));
      } catch (e) {
        console.error("checkins error:", e instanceof Error ? e.message : String(e));
        return json({ success: false });
      }
    }

    // Who is calling?
    const auth = req.headers.get("Authorization") ?? "";
    if (!auth.startsWith("Bearer ")) {
      return json({ success: false, message: "Please sign in" }, 401);
    }
    const asUser = createClient(URL_, ANON, {
      global: { headers: { Authorization: auth } },
      auth: { persistSession: false },
    });
    const { data: u, error: ue } = await asUser.auth.getUser();
    if (ue || !u?.user) return json({ success: false, message: "Please sign in" }, 401);
    const userId = u.user.id;

    const admin = createClient(URL_, SERVICE, { auth: { persistSession: false } });

    let body: any = {};
    try {
      body = await req.json();
    } catch (_) {
      return json({ success: false, message: "Bad request" }, 400);
    }

    try {
      if (body.action === "subscribe") return json(await subscribe(admin, auth, userId, body));
      if (body.action === "chat") return json(await chat(admin, userId, body));
      return json({ success: false, message: "Unknown action" }, 400);
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      console.error("ai-companion error:", msg);
      return json({ success: false, message: cleanError(msg) });
    }
  });
}

function cleanError(m: string): string {
  // Show our own friendly SQL messages, hide anything technical.
  const known = [
    "Not enough Schatz in your wallet",
    "Enter your wallet PIN again",
    "Your wallet cannot pay right now",
    "Wallet not found",
    "This plan is not available",
    "Could not price this plan",
  ];
  if (m.includes("This plan is not available")) return "This plan is not available (P4)";
  for (const k of known) if (m.includes(k)) return k;
  return "Payment could not be completed. Please try again. (P3)";
}

// ---------------------------------------------------------------------
// SUBSCRIBE
// ---------------------------------------------------------------------
async function subscribe(admin: any, auth: string, userId: string, b: any) {
  const plan = String(b.plan ?? "");
  const months = Number(b.months ?? 0);
  const key = String(b.idempotency_key ?? "");
  if (!PLAN_IDS.includes(plan) || !Number.isInteger(months) || months < 1) {
    return { success: false, message: "This plan is not available" };
  }
  if (key.length < 8 || key.length > 120) {
    return { success: false, message: "Missing request id" };
  }

  // Plans are only for verified wallets of users aged 18 or over.
  const { data: f, error: fe } = await admin.rpc("user_wallet_facts", { p_user: userId });
  if (fe) {
    console.error("wallet facts failed:", fe.message);
    return { success: false, message: "Could not check your wallet. Please try again." };
  }
  if (!f?.verified) {
    return { success: false, message: "Verify your SchatzWallet first to subscribe." };
  }
  // Verification already means 18+; only block when a known age is under 18.
  if (f?.age != null && Number(f.age) < 18) {
    return { success: false, message: "Subscriptions are for users aged 18 and over." };
  }

  // Business and Merchant: priced in the wallet's currency on the server
  // (SQL 090 plan_quote). AI Companion keeps its NGN price.
  let sfz = 0;
  let priceNgn: number | null = null;
  if (plan === "business" || plan === "merchant") {
    // Make sure the saved exchange rates exist and are recent.
    await ensureRates(admin);
    const { data: q, error: qe } = await admin.rpc("plan_quote", {
      p_user: userId,
      p_plan: plan,
      p_months: months,
    });
    const row = Array.isArray(q) ? q[0] : q;
    if (qe || !row) {
      console.error("plan quote failed:", qe?.message);
      return { success: false, message: qe?.message ?? "This plan is not available (P2)" };
    }
    sfz = Number(row.sfz);
  } else {
    const { data: p, error: pe } = await admin
      .from("subscription_plans")
      .select("price_ngn")
      .eq("id", plan)
      .eq("months", months)
      .eq("active", true)
      .maybeSingle();
    if (pe) {
      console.error("plan lookup failed:", pe.message);
      return { success: false, message: "Plans could not be loaded. Please try again shortly. (P1)" };
    }
    if (!p) {
      console.error("plan not found:", plan, months);
      return { success: false, message: "This plan is not available (P2)" };
    }
    priceNgn = Number(p.price_ngn);
    // Live NGN -> EUR rate from our own fx-rate function. 1 EUR = 100 SFZ.
    const r = await fetch(`${URL_}/functions/v1/fx-rate?from=NGN&to=EUR`, {
      headers: { Authorization: auth, apikey: ANON },
    });
    const fx = await r.json().catch(() => ({}));
    const rate = Number(fx?.rate ?? 0);
    if (!(rate > 0 && rate < 1)) {
      return { success: false, message: "Could not get the exchange rate. Try again." };
    }
    sfz = Math.round(priceNgn * rate * 100 * 100) / 100;
  }
  if (!(sfz > 0)) return { success: false, message: "Could not price this plan" };

  const { data, error } = await admin.rpc("charge_subscription", {
    p_user: userId,
    p_plan: plan,
    p_months: months,
    p_sfz_amount: sfz,
    p_idempotency_key: key,
  });
  if (error) {
    console.error("charge_subscription failed:", error.message);
    throw new Error(error.message);
  }
  return { ...(data ?? {}), sfz_amount: sfz, price_ngn: priceNgn };
}

// ---------------------------------------------------------------------
// CHAT
// ---------------------------------------------------------------------
async function chat(admin: any, userId: string, b: any) {
  const msgId = String(b.message_id ?? "");
  if (!/^[0-9a-f-]{36}$/i.test(msgId)) return { success: false, message: "Bad request" };

  // The message must be the caller's own.
  const { data: msg } = await admin
    .from("ai_companion_messages")
    .select("*")
    .eq("id", msgId)
    .eq("user_id", userId)
    .eq("role", "user")
    .maybeSingle();
  if (!msg) return { success: false, message: "Message not found" };

  // Already answered? Return that reply (no second AI call).
  const { data: done } = await admin
    .from("ai_companion_messages")
    .select("*")
    .eq("reply_to", msgId)
    .maybeSingle();
  if (done) return { success: true, reply: done };

  const { data: sub } = await admin
    .from("user_subscriptions")
    .select("expires_at")
    .eq("user_id", userId)
    .eq("plan_id", "ai_companion")
    .maybeSingle();
  if (!sub || new Date(sub.expires_at).getTime() < Date.now()) {
    return { success: false, message: "Your AI Companion plan has ended. Please renew." };
  }

  const { data: comp } = await admin
    .from("ai_companions")
    .select("*")
    .eq("id", msg.companion_id)
    .eq("user_id", userId)
    .maybeSingle();
  if (!comp) return { success: false, message: "Companion not found" };

  const dayAgo = new Date(Date.now() - 24 * 3600 * 1000).toISOString();
  const { count } = await admin
    .from("ai_companion_messages")
    .select("id", { count: "exact", head: true })
    .eq("user_id", userId)
    .eq("role", "assistant")
    .gte("created_at", dayAgo);
  if ((count ?? 0) >= DAILY_REPLY_LIMIT) {
    return {
      success: false,
      message: `${comp.name} needs a little rest. You can chat again later today.`,
    };
  }

  if (!OPENAI_KEY) {
    return {
      success: false,
      message: "AI replies are being switched on. Please try again soon.",
    };
  }

  // History (newest first from the DB, then put in order).
  const take = comp.remember_chats ? 30 : 6;
  const { data: hist } = await admin
    .from("ai_companion_messages")
    .select("id, role, content, image_path, created_at")
    .eq("companion_id", comp.id)
    .lte("created_at", msg.created_at)
    .order("created_at", { ascending: false })
    .limit(take);
  const history = (hist ?? []).reverse();

  // First message of the day (Lagos time) for daily motivation.
  const lagosDay = (d: Date) =>
    new Date(d.getTime() + 3600 * 1000).toISOString().slice(0, 10);
  const today = lagosDay(new Date(msg.created_at));
  const firstToday = !history.some((h: any) =>
    h.id !== msg.id && h.role === "user" && lagosDay(new Date(h.created_at)) === today
  );

  const { data: facts } = await admin.rpc("user_wallet_facts", { p_user: userId });
  const memory = comp.remember_chats ? await loadMemory(admin, comp.id) : [];
  const prevUser = history.filter((h: any) => h.id !== msg.id && h.role === "user").pop();
  const awayHours = prevUser
    ? (new Date(msg.created_at).getTime() - new Date(prevUser.created_at).getTime()) / 3600000
    : 0;
  const messages: any[] = [
    {
      role: "system",
      content: systemPrompt(comp, firstToday, (facts ?? {}) as Facts, memory, awayHours) +
        (comp.remember_chats ? `\n\n${MEMORY_FORMAT}` : ""),
    },
  ];
  for (const h of history) {
    if (h.id === msg.id) continue;
    const text = (h.content ?? "").toString();
    messages.push({
      role: h.role,
      content: h.image_path ? `${text}${text ? " " : ""}[sent a photo]` : (text || "…"),
    });
  }

  // The current message, with its image if any (only the user's own folder).
  const parts: any[] = [];
  const text = (msg.content ?? "").toString().slice(0, 4000);
  if (msg.image_path && String(msg.image_path).startsWith(`${userId}/`)) {
    const { data: signed } = await admin.storage
      .from("ai-companion")
      .createSignedUrl(msg.image_path, 600);
    if (signed?.signedUrl) {
      parts.push({ type: "text", text: text || "(sent you a photo)" });
      parts.push({ type: "image_url", image_url: { url: signed.signedUrl, detail: "low" } });
    }
  }
  messages.push({ role: "system", content: styleReminder(comp) });
  messages.push({ role: "user", content: parts.length ? parts : (text || "…") });

  const ai = await fetch("https://api.openai.com/v1/chat/completions", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${OPENAI_KEY}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      model: OPENAI_MODEL,
      messages,
      max_completion_tokens: 450, reasoning_effort: "none",
      temperature: 0.85,
      user: userId,
      ...(comp.remember_chats ? { response_format: { type: "json_object" } } : {}),
    }),
  });
  const out = await ai.json().catch(() => ({}));
  if (!ai.ok) {
    console.error("openai error", ai.status, JSON.stringify(out).slice(0, 500));
    return { success: false, message: `${comp.name} could not reply. Tap the message to try again.` };
  }
  const raw = String(out?.choices?.[0]?.message?.content ?? "").trim();
  let reply = raw;
  if (comp.remember_chats) {
    const parsed = parseReply(raw);
    reply = parsed.reply;
    await saveMemory(admin, comp.id, userId, parsed.remember);
  }
  reply = reply.trim().slice(0, 4000);
  if (!reply) {
    return { success: false, message: `${comp.name} could not reply. Tap the message to try again.` };
  }

  const { data: saved, error: se } = await admin
    .from("ai_companion_messages")
    .insert({
      companion_id: comp.id,
      user_id: userId,
      role: "assistant",
      content: reply,
      reply_to: msgId,
    })
    .select()
    .single();
  if (se) {
    // Two taps at once: the other one saved first. Return that.
    const { data: again } = await admin
      .from("ai_companion_messages")
      .select("*")
      .eq("reply_to", msgId)
      .maybeSingle();
    if (again) return { success: true, reply: again };
    throw new Error(se.message);
  }
  return { success: true, reply: saved };
}

// ---------------------------------------------------------------------
// MEMORY: short facts the user shared (name of a friend, their job, a
// plan for Friday). Kept per companion, 40 at most, newest kept.
// ---------------------------------------------------------------------
const MEMORY_FORMAT =
  `Answer ONLY as JSON: {"reply": "<your message>", "remember": ["<new fact>", ...]}. ` +
  `"remember" holds 0 to 3 short NEW facts the user just told you about themselves or their life ` +
  `(plans, people, likes, how they feel this week), each under 15 words. Never store passwords, PINs, ` +
  `codes, card or bank numbers. Use [] when there is nothing new.`;

function parseReply(raw: string): { reply: string; remember: string[] } {
  try {
    const j = JSON.parse(raw);
    const reply = String(j?.reply ?? "").trim();
    const remember = Array.isArray(j?.remember)
      ? j.remember.map((x: unknown) => String(x).trim()).filter((x: string) => x && x.length <= 140).slice(0, 3)
      : [];
    if (reply) return { reply, remember };
  } catch (_) {}
  return { reply: raw, remember: [] };
}

async function loadMemory(admin: any, companionId: string): Promise<string[]> {
  const { data } = await admin
    .from("ai_companion_memory")
    .select("fact")
    .eq("companion_id", companionId)
    .order("created_at", { ascending: false })
    .limit(40);
  return (data ?? []).map((r: any) => String(r.fact)).reverse();
}

const SECRET_LIKE = /\b\d{4,}\b|pin|password|otp|cvv|iban|card number/i;

async function saveMemory(admin: any, companionId: string, userId: string, facts: string[]) {
  const keep = facts.filter((f) => !SECRET_LIKE.test(f));
  if (!keep.length) return;
  await admin.from("ai_companion_memory").insert(
    keep.map((fact) => ({ companion_id: companionId, user_id: userId, fact })),
  );
  await admin.rpc("ai_memory_trim", { p_companion: companionId });
}

// ---------------------------------------------------------------------
// CHECK-INS: pg_cron calls this every 30 minutes. The database decides who
// is due (plan active, turned on, daytime for them, at most 2 a day, away
// for a while, and paused when the last two check-ins got no answer).
// ---------------------------------------------------------------------
// ---------------------------------------------------------------------
// AI SALESMAN: replies to customers of Business plan users, from the
// owner's training (SQL 091 queues the messages). Without an OpenAI key,
// or if a reply fails, the simple reply takes over.
// ---------------------------------------------------------------------
async function salesman(admin: any) {
  const { data: items, error } = await admin.rpc("business_ai_take", { p_limit: 20 });
  if (error) throw new Error(error.message);
  let sent = 0;
  for (const it of (items ?? []) as any[]) {
    const conv = String(it.conversation_id);
    try {
      if (!OPENAI_KEY) throw new Error("no key");
      const name = String(it.business_name || "this business");
      const hours = it.hours && typeof it.hours === "object"
        ? JSON.stringify(it.hours).slice(0, 600)
        : String(it.hours || "").slice(0, 600);
      const details = [
        it.category ? `Category: ${it.category}` : "",
        it.about ? `About: ${String(it.about).slice(0, 600)}` : "",
        hours && hours !== "{}" && hours !== "null" ? `Opening hours: ${hours}` : "",
        it.address ? `Address: ${String(it.address).slice(0, 300)}` : "",
        it.map_link ? `Map: ${String(it.map_link).slice(0, 300)}` : "",
        it.email ? `Email: ${String(it.email).slice(0, 120)}` : "",
        it.phone ? `Phone: ${String(it.phone).slice(0, 40)}` : "",
      ].filter(Boolean).join("\n");
      const products = ((it.products ?? []) as any[]).map((p) =>
        `- ${p.name}: ${p.price} ${p.currency}${p.category ? ` (${p.category})` : ""}` +
        `${p.description ? `, ${String(p.description).slice(0, 120)}` : ""}`
      ).join("\n");
      const system =
        `You are the AI Salesman for the business "${name}", chatting with a customer inside SchatzApp. ` +
        `Always speak as ${name} (use the name "${name}", never another name). Reply warmly, clearly and ` +
        `briefly (1 to 4 short sentences). Answer exactly what the customer asked. ` +
        `Use ONLY the business information, catalogue and owner's instructions below. Never invent prices, ` +
        `products, stock, delivery times or policies; if the answer is not there, say the ${name} team will ` +
        `get back to them shortly. Prices: quote them exactly as listed. ` +
        `When the last message is "[Customer placed an order ...]", thank them by confirming the items and ` +
        `total, and say they can pay in the chat with Pay with Schatz. When it is "[Customer paid for order ...]", ` +
        `thank them for the payment, confirm the order ref and say the team will contact them about delivery ` +
        `or pickup (use the owner's instructions if they describe delivery). ` +
        `Never ask for card numbers, PINs or passwords. Reply in the customer's language.\n\n` +
        `Business details:\n${details || "(none given)"}\n\n` +
        `Catalogue:\n${products || "(no products listed)"}\n\n` +
        `Owner's instructions and details:\n${String(it.training || "").slice(0, 6000)}`;
      const messages: any[] = [{ role: "system", content: system }];
      for (const h of (it.history ?? []) as any[]) {
        const text = String(h.content ?? "").trim();
        if (!text) continue;
        messages.push({ role: h.from_owner ? "assistant" : "user", content: text.slice(0, 1500) });
      }
      if (messages.length < 2) throw new Error("no text to answer");
      const ai = await fetch("https://api.openai.com/v1/chat/completions", {
        method: "POST",
        headers: { Authorization: `Bearer ${OPENAI_KEY}`, "Content-Type": "application/json" },
        body: JSON.stringify({
          model: OPENAI_MODEL,
          messages,
          max_completion_tokens: 300,
          reasoning_effort: "none",
          temperature: 0.4,
          user: String(it.owner_id),
        }),
      });
      const out = await ai.json().catch(() => ({}));
      const reply = String(out?.choices?.[0]?.message?.content ?? "").trim().slice(0, 2000);
      if (!ai.ok || !reply) throw new Error(`openai ${ai.status}`);
      const { error: pe } = await admin.rpc("business_ai_post_reply", {
        p_conversation_id: conv,
        p_owner: it.owner_id,
        p_text: reply,
      });
      if (pe) throw new Error(pe.message);
      sent++;
    } catch (e) {
      console.error("salesman reply failed:", e instanceof Error ? e.message : String(e));
      await admin.rpc("business_ai_fallback", { p_conversation_id: conv });
    }
  }
  return { success: true, sent };
}

// Fills public.fx_rates (EUR base) when it is empty or older than a day.
async function ensureRates(admin: any) {
  try {
    const { data } = await admin
      .from("fx_rates")
      .select("fetched_at")
      .eq("base", "EUR")
      .maybeSingle();
    const age = data?.fetched_at ? Date.now() - new Date(data.fetched_at).getTime() : Infinity;
    if (age < 24 * 3600 * 1000) return;
    const key = Deno.env.get("EXCHANGERATE_API_KEY");
    const urls = [
      ...(key ? [`https://v6.exchangerate-api.com/v6/${key}/latest/EUR`] : []),
      "https://open.er-api.com/v6/latest/EUR",
    ];
    for (const u of urls) {
      const r = await fetch(u).catch(() => null);
      const d: any = r ? await r.json().catch(() => ({})) : {};
      const rates = d?.conversion_rates ?? d?.rates;
      if (d?.result === "success" && rates && Number(rates.NGN) > 0) {
        const { error } = await admin.from("fx_rates").upsert({
          base: "EUR",
          rates: { ...rates, EUR: 1 },
          fetched_at: new Date().toISOString(),
        });
        if (error) console.error("fx_rates save failed:", error.message);
        return;
      }
    }
    console.error("fx feed unavailable");
  } catch (e) {
    console.error("ensureRates:", e instanceof Error ? e.message : String(e));
  }
}

async function checkins(admin: any) {
  if (!OPENAI_KEY) return { success: true, sent: 0, note: "no OpenAI key yet" };
  const { data: due, error } = await admin.rpc("ai_checkins_due", { p_limit: 25 });
  if (error) throw new Error(error.message);
  let sent = 0;
  for (const comp of (due ?? []) as any[]) {
    try {
      const { data: hist } = await admin
        .from("ai_companion_messages")
        .select("role, content, image_path, created_at")
        .eq("companion_id", comp.id)
        .order("created_at", { ascending: false })
        .limit(12);
      const history = (hist ?? []).reverse();
      const last = history[history.length - 1];
      const awayHours = last ? (Date.now() - new Date(last.created_at).getTime()) / 3600000 : 0;
      const { data: facts } = await admin.rpc("user_wallet_facts", { p_user: comp.user_id });
      const memory = comp.remember_chats ? await loadMemory(admin, comp.id) : [];
      const messages: any[] = [
        { role: "system", content: systemPrompt(comp, false, (facts ?? {}) as Facts, memory, awayHours) },
      ];
      for (const h of history) {
        const text = (h.content ?? "").toString();
        messages.push({ role: h.role, content: h.image_path ? `${text} [sent a photo]` : (text || "…") });
      }
      messages.push({
        role: "system",
        content: `The user has not written for about ${Math.max(1, Math.round(awayHours))} hours. ` +
          `Send ONE short message first, to check in on them, in your personality (e.g. ask about something they ` +
          `mentioned, say what you are up to, or that they crossed your mind). It is ${comp.local_part_of_day} for them. ` +
          `No guilt, no pressure to reply. Do not mention that this is automatic. ${styleReminder(comp)}`,
      });
      const ai = await fetch("https://api.openai.com/v1/chat/completions", {
        method: "POST",
        headers: { Authorization: `Bearer ${OPENAI_KEY}`, "Content-Type": "application/json" },
        body: JSON.stringify({
          model: OPENAI_MODEL,
          messages,
          max_completion_tokens: 200, reasoning_effort: "none",
          temperature: 0.9,
          user: comp.user_id,
        }),
      });
      const out = await ai.json().catch(() => ({}));
      const text = String(out?.choices?.[0]?.message?.content ?? "").trim().slice(0, 1000);
      if (!ai.ok || !text) continue;
      const { error: ie } = await admin.rpc("ai_checkin_save", { p_companion: comp.id, p_content: text });
      if (!ie) sent++;
    } catch (e) {
      console.error("checkin failed", comp?.id, e instanceof Error ? e.message : String(e));
    }
  }
  return { success: true, sent };
}
