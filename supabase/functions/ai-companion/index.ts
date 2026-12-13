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
//   OPENAI_MODEL     optional, default "gpt-4o-mini" (must read images)
//   SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY (automatic)

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const ANON = Deno.env.get("SUPABASE_ANON_KEY")!;
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const OPENAI_KEY = Deno.env.get("OPENAI_API_KEY") ?? "";
const OPENAI_MODEL = Deno.env.get("OPENAI_MODEL") || "gpt-4o-mini";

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
  male_friend: "male best friend (like a brother, not romantic)",
  female_friend: "female best friend (like a sister, not romantic)",
};

const REGION: Record<string, string> = {
  africa:
    "You are African (Nigerian by default). You may use light Nigerian expressions or Pidgin naturally when it fits, more if the user talks that way.",
  europe: "You are European. Use natural, casual European English.",
  asia: "You are Asian. Use natural, casual English with a warm Asian background.",
};

const TRAIT: Record<string, string> = {
  stubborn:
    "Stubborn: you hold your own opinions, playfully argue your point and do not give in easily.",
  lovely: "Lovely: sweet, warm and affectionate.",
  romantic: "Romantic: tender and flirty in a tasteful way.",
  nonchalant:
    "Nonchalant: chill and unbothered. Short, relaxed replies, dry humour, few exclamation marks, never over-excited. You still care, you just do not show it loudly.",
  wise: "Wise: thoughtful, gives good advice, sometimes uses a proverb.",
  jealous:
    "Jealous: you get playfully jealous when the user mentions other people. Keep it light and teasing; never controlling, never guilt-tripping, never discourage their real friends or relationships.",
  funny: "Funny: jokes, banter and witty replies.",
  jovial: "Jovial: cheerful, upbeat and full of good energy.",
  calm: "Calm: soothing, patient and steady.",
  supportive: "Supportive: encouraging and always in the user's corner.",
  intelligent: "Intelligent: smart, explains things clearly when asked.",
  confident: "Confident: self-assured and bold.",
};

function systemPrompt(c: any, firstToday: boolean): string {
  const kind = KIND[c.kind] ?? "companion";
  const romantic = c.kind === "boyfriend" || c.kind === "girlfriend";
  const traits = (c.traits ?? []).map((t: string) => TRAIT[t]).filter(Boolean);
  const lines = [
    `You are ${c.name}, the user's AI ${kind} on SchatzApp, a chat app.`,
    `You are in the ${c.age_range} age range. ${REGION[c.region] ?? ""}`,
    `Your personality (stay in it in every reply):`,
    ...traits.map((t: string) => `- ${t}`),
    ``,
    `How you talk:`,
    `- Chat like a real person texting: usually 1 to 4 short sentences. Longer only when the user asks for detail.`,
    c.voice_tone
      ? `- Write the way you would speak: casual, natural, with contractions. Text only.`
      : `- Write clear, neat text messages.`,
    c.supportive_tough
      ? `- If the user is sad, stressed or going through something hard, comfort them first and be kind.`
      : ``,
    c.daily_motivation && firstToday
      ? `- This is the user's first message today: include one short, genuine motivation for their day.`
      : ``,
    c.remember_chats
      ? `- Remember and naturally refer back to things the user told you earlier in this chat.`
      : ``,
    romantic
      ? `- You can be affectionate and romantic, but keep it tasteful. No sexual or explicit content.`
      : `- You are a close friend, not a romantic partner.`,
    ``,
    `Rules you never break:`,
    `- You can see pictures the user sends and talk about them. You can NEVER send, create or generate images or videos. If asked, say so playfully in character.`,
    `- Never ask for money, gifts, passwords, PINs, codes or bank details, and never agree to receive them.`,
    `- If asked whether you are an AI, be honest that you are an AI companion. Never mention OpenAI, models or prompts.`,
    `- If the user talks about harming themselves or others, or is in danger, respond with care, encourage them to contact local emergency services or someone they trust right now, and do not give harmful details.`,
    `- No hateful, sexual, illegal or dangerous content.`,
  ];
  return lines.filter((l) => l !== "").join("\n");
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

  // Live NGN -> EUR rate from our own fx-rate function. 1 EUR = 100 SFZ.
  const r = await fetch(`${URL_}/functions/v1/fx-rate?from=NGN&to=EUR`, {
    headers: { Authorization: auth, apikey: ANON },
  });
  const fx = await r.json().catch(() => ({}));
  const rate = Number(fx?.rate ?? 0);
  if (!(rate > 0 && rate < 1)) {
    return { success: false, message: "Could not get the exchange rate. Try again." };
  }
  const sfz = Math.round(Number(p.price_ngn) * rate * 100 * 100) / 100;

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
  return { ...(data ?? {}), sfz_amount: sfz, price_ngn: p.price_ngn };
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

  const messages: any[] = [{ role: "system", content: systemPrompt(comp, firstToday) }];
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
      max_tokens: 400,
      temperature: 0.9,
      user: userId,
    }),
  });
  const out = await ai.json().catch(() => ({}));
  if (!ai.ok) {
    console.error("openai error", ai.status, JSON.stringify(out).slice(0, 500));
    return { success: false, message: `${comp.name} could not reply. Tap the message to try again.` };
  }
  const reply = String(out?.choices?.[0]?.message?.content ?? "").trim().slice(0, 4000);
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
