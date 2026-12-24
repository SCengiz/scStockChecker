// "Test bildirimi gönder": sends a test notification to the signed-in user on
// every iPhone they registered and reports what worked.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { apnsConfigured } from "../_shared/apns.ts";
import { corsHeaders, json } from "../_shared/cors.ts";
import { notifyUser } from "../_shared/notify.ts";
import { cartSizes, colorUrl } from "../_shared/stock.ts";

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
  // The server itself (with the cron secret) may send one to a given user.
  const secret = Deno.env.get("CRON_SECRET");
  const fromServer = !!secret && req.headers.get("x-cron-secret") === secret;
  const user: { id: string } | null = fromServer
    ? { id: String((await req.json()).user_id) }
    : (await asUser.auth.getUser()).data.user;
  if (!user) return json({ error: "unauthorized" }, 401);

  const db = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });
  const [{ count: devices }] = await Promise.all([
    db.from("device_tokens").select("token", { count: "exact", head: true }).eq(
      "user_id",
      user.id,
    ),
  ]);
  // Looks exactly like a real restock: one of the user's own products, preferably
  // one with a wanted size in stock, its price and colour; tapping opens it.
  const { data: items } = await db.from("tracked_items")
    .select(
      "id, url, color_id, name, color_name, price, currency, sizes, wanted_sizes",
    )
    .eq("user_id", user.id).not("name", "is", null).limit(50);
  type Row = {
    id: string;
    url: string;
    color_id: string | null;
    name: string;
    color_name: string | null;
    price: number | null;
    currency: string | null;
    sizes: { name: string; availability: string }[];
    wanted_sizes: string[];
  };
  const inStock = (r: Row) =>
    r.sizes.filter((z) =>
      (z.availability === "in_stock" || z.availability === "low_on_stock") &&
      (r.wanted_sizes.length === 0 || r.wanted_sizes.includes(z.name))
    ).map((z) => z.name);
  const rows = (items ?? []) as Row[];
  // A picked size first: that is the one a tap adds to the cart.
  const item = rows.find((r) => r.wanted_sizes.length && inStock(r).length) ??
    rows.find((r) => inStock(r).length) ?? rows[0];
  const sizes = item ? inStock(item).slice(0, 1) : [];
  const price = item?.price == null ? "" : new Intl.NumberFormat("tr-TR", {
    style: "currency",
    currency: item.currency ?? "TRY",
  }).format(item.price);
  const sent = await notifyUser(
    db,
    user.id,
    item
      ? {
        title: `🟢 ${
          sizes.length ? sizes.join(", ") : "Bedenin"
        } stokta! ${item.name}`,
        body: `${
          [price, item.color_name].filter(Boolean).join(" · ")
        } · (Test bildirimi)`,
        url: colorUrl(item.url, item.color_id),
        priority: 5,
        threadId: item.id,
        itemId: item.id,
        sizes: cartSizes(item.wanted_sizes, sizes),
        test: true,
      }
      : {
        title: "🟢 M stokta! Zara: Örnek ürün",
        body: "Test bildirimi. Bedenin stoğa girince böyle haber vereceğim.",
        priority: 5,
      },
  );
  return json({
    sent,
    push: apnsConfigured(),
    devices: devices ?? 0,
  });
});
