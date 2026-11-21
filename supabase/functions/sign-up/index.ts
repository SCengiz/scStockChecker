// Creates an account from a user name and password, without any email.
// Supabase Auth needs an email, so the app maps a name to <name>@stoktakip.app
// (see Store.signIn); this function creates that user already confirmed, so no
// confirmation mail is involved. The app then signs in normally.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { corsHeaders, json } from "../_shared/cors.ts";

const DOMAIN = "stoktakip.app";
/** Upper bound on accounts, so the public repo's anon key cannot be used to flood the server. */
const MAX_USERS = 50;
const NAME = /^[a-z0-9._-]{3,20}$/;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") return json({ error: "method" }, 405);

  let body: { email?: string; password?: string };
  try {
    body = await req.json();
  } catch {
    return json({ error: "Geçersiz istek." }, 400);
  }
  const email = (body.email ?? "").trim().toLowerCase();
  const password = body.password ?? "";
  const [name, domain] = email.split("@");
  if (domain !== DOMAIN || !NAME.test(name ?? "")) {
    return json({
      error:
        "Kullanıcı adı 3–20 karakter olmalı; harf, rakam, nokta, - ve _ kullanılabilir.",
    }, 400);
  }
  // The app wraps the typed password as sc-<password>-stoktakip; the typed part must be 6+ characters.
  if (
    !password.startsWith("sc-") || !password.endsWith("-stoktakip") ||
    password.length < 6 + 13
  ) {
    return json({ error: "Şifre en az 6 karakter olmalı." }, 400);
  }

  const db = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    {
      auth: { persistSession: false },
    },
  );
  const { count } = await db.from("profiles").select("user_id", {
    count: "exact",
    head: true,
  });
  if ((count ?? 0) >= MAX_USERS) {
    return json({ error: "Şu an yeni kayıt alınmıyor." }, 403);
  }

  const { error } = await db.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { display_name: name },
  });
  if (error) {
    const taken = /already|exists|registered/i.test(error.message);
    return json(
      { error: taken ? "Bu kullanıcı adı alınmış." : error.message },
      taken ? 409 : 400,
    );
  }
  return json({ ok: true });
});
