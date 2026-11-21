// "Test bildirimi gönder": sends a test notification to the signed-in user on
// every channel they set up (iPhone push and/or ntfy) and reports what worked.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { apnsConfigured } from "../_shared/apns.ts";
import { corsHeaders, json } from "../_shared/cors.ts";
import { notifyUser } from "../_shared/notify.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  const url = Deno.env.get("SUPABASE_URL")!;
  const asUser = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: {
      headers: { Authorization: req.headers.get("Authorization") ?? "" },
    },
    auth: { persistSession: false },
  });
  const { data: { user } } = await asUser.auth.getUser();
  if (!user) return json({ error: "unauthorized" }, 401);

  const db = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });
  const [{ data: profile }, { count: devices }] = await Promise.all([
    db.from("profiles").select("ntfy_topic").eq("user_id", user.id).single(),
    db.from("device_tokens").select("token", { count: "exact", head: true }).eq(
      "user_id",
      user.id,
    ),
  ]);
  const sent = await notifyUser(db, user.id, profile?.ntfy_topic, {
    title: "🔔 Stok Takip test bildirimi",
    body: "Bildirimler çalışıyor. Bedenin stoğa girince böyle haber vereceğim.",
    priority: 5,
    tags: ["white_check_mark"],
  });
  return json({
    sent,
    push: apnsConfigured(),
    devices: devices ?? 0,
    ntfy: !!profile?.ntfy_topic,
  });
});
