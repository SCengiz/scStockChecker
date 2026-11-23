// Lets an iPhone send its device id (UDID) so it can be registered for an ad hoc
// install without a cable. Safari opens ?k=<key>, iOS installs a one-time
// "profile service" that posts the id back here, and we store it.
// Needs the UDID_KEY secret; links without the right key get 404.
import { createClient } from "jsr:@supabase/supabase-js@2";

const BASE = `${Deno.env.get("SUPABASE_URL")}/functions/v1/udid`;

function profile(key: string): string {
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>PayloadContent</key>
  <dict>
    <key>URL</key>
    <string>${BASE}?k=${key}</string>
    <key>DeviceAttributes</key>
    <array>
      <string>UDID</string>
      <string>PRODUCT</string>
      <string>VERSION</string>
      <string>DEVICE_NAME</string>
    </array>
  </dict>
  <key>PayloadOrganization</key>
  <string>Stokçu Şefika</string>
  <key>PayloadDisplayName</key>
  <string>Stokçu Şefika kurulum</string>
  <key>PayloadDescription</key>
  <string>iPhone'unun kimliğini bir kez gönderir, böylece uygulama yüklenebilir. Hiçbir şey kurulmaz.</string>
  <key>PayloadVersion</key>
  <integer>1</integer>
  <key>PayloadUUID</key>
  <string>${crypto.randomUUID().toUpperCase()}</string>
  <key>PayloadIdentifier</key>
  <string>com.soray.scStockChecker.udid</string>
  <key>PayloadType</key>
  <string>Profile Service</string>
</dict>
</plist>`;
}

const text = (body: string, status = 200) =>
  new Response(body, { status, headers: { "content-type": "text/plain; charset=utf-8" } });

Deno.serve(async (req) => {
  const url = new URL(req.url);
  const key = url.searchParams.get("k") ?? "";
  if (!key || key !== Deno.env.get("UDID_KEY")) return text("Bulunamadı.", 404);

  if (req.method === "GET") {
    if (url.searchParams.get("done")) {
      return text("Tamam! iPhone'un kaydedildi. Bu sayfayı kapatabilirsin; kurulum linki birazdan gelecek.");
    }
    return new Response(profile(key), {
      headers: { "content-type": "application/x-apple-aspen-config" },
    });
  }

  if (req.method === "POST") {
    // The body is a signed plist; the XML inside is readable as plain text.
    const raw = new TextDecoder("latin1").decode(new Uint8Array(await req.arrayBuffer()));
    const field = (name: string) =>
      raw.match(new RegExp(`<key>${name}</key>\\s*<string>([^<]{1,100})</string>`))?.[1] ?? null;
    const udid = field("UDID");
    if (!udid) return text("Kimlik okunamadı.", 400);
    const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    await db.from("device_registrations").upsert({
      udid,
      product: field("PRODUCT"),
      version: field("VERSION"),
      device_name: field("DEVICE_NAME"),
    });
    // 301 sends Safari to the thank-you page.
    return new Response(null, { status: 301, headers: { location: `${BASE}?k=${key}&done=1` } });
  }
  return text("Desteklenmiyor.", 405);
});
