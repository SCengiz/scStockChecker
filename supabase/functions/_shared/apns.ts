// Native iOS push through Apple Push Notification service (token-based auth).
// Needs these function secrets (never in git):
//   APNS_KEY_ID     key id of the .p8 key from developer.apple.com
//   APNS_TEAM_ID    Apple Developer team id
//   APNS_KEY        contents of the .p8 file
//   APNS_BUNDLE_ID  the app's bundle id (e.g. com.soray.scStockChecker)
// Without them, no notifications are sent.

export interface Push {
  title: string;
  body: string;
  /** Product link the app opens when the notification is tapped. */
  url?: string;
  /** Breaks through Focus (restocks). */
  timeSensitive?: boolean;
  /** Groups notifications of one product. */
  threadId?: string;
  /** Tracked item, for the notification's buttons ("Aldım"). */
  itemId?: string;
  /** Sizes that came in; the app adds a single one to the cart. */
  sizes?: string[];
  /** Test notification: the app's "Aldım" button does nothing. */
  test?: boolean;
}

export interface DeviceToken {
  token: string;
  /** "sandbox" for Xcode builds, "production" for TestFlight / App Store. */
  environment: string;
}

export type PushResult = "sent" | "gone" | "failed";

const env = (k: string) => Deno.env.get(k) ?? "";

export function apnsConfigured(): boolean {
  return !!(env("APNS_KEY_ID") && env("APNS_TEAM_ID") && env("APNS_KEY") &&
    env("APNS_BUNDLE_ID"));
}

let cached: { jwt: string; at: number } | null = null;

const b64url = (data: ArrayBuffer | Uint8Array | string) => {
  const bytes = typeof data === "string"
    ? new TextEncoder().encode(data)
    : new Uint8Array(data);
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
};

/** Provider token, reused for 50 minutes (Apple accepts 20–60). */
async function providerToken(): Promise<string> {
  if (cached && Date.now() - cached.at < 50 * 60_000) return cached.jwt;
  const pem = env("APNS_KEY").replace(/-----[^-]+-----/g, "").replace(
    /\s+/g,
    "",
  );
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey(
    "pkcs8",
    der,
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const header = b64url(
    JSON.stringify({ alg: "ES256", kid: env("APNS_KEY_ID") }),
  );
  const claims = b64url(
    JSON.stringify({
      iss: env("APNS_TEAM_ID"),
      iat: Math.floor(Date.now() / 1000),
    }),
  );
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(`${header}.${claims}`),
  );
  const jwt = `${header}.${claims}.${b64url(signature)}`;
  cached = { jwt, at: Date.now() };
  return jwt;
}

/** Send one notification to one device. "gone" means the token is dead and should be deleted. */
export async function sendPush(
  device: DeviceToken,
  push: Push,
): Promise<PushResult> {
  const host = device.environment === "production"
    ? "api.push.apple.com"
    : "api.sandbox.push.apple.com";
  const payload = {
    aps: {
      alert: { title: push.title, body: push.body },
      sound: "default",
      "thread-id": push.threadId,
      "interruption-level": push.timeSensitive ? "time-sensitive" : "active",
      // Long-press buttons: "Zara'da aç" and "Aldım" (defined in the app).
      ...(push.itemId ? { category: "STOCK" } : {}),
    },
    url: push.url,
    item_id: push.itemId,
    ...(push.sizes?.length ? { sizes: push.sizes } : {}),
    ...(push.test ? { test: true } : {}),
  };
  const res = await fetch(`https://${host}/3/device/${device.token}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${await providerToken()}`,
      "apns-topic": env("APNS_BUNDLE_ID"),
      "apns-push-type": "alert",
      "apns-priority": "10",
      "content-type": "application/json",
    },
    body: JSON.stringify(payload),
  });
  if (res.ok) {
    await res.body?.cancel();
    return "sent";
  }
  const reason = await res.text();
  console.error("apns", res.status, reason);
  if (
    res.status === 410 ||
    /BadDeviceToken|Unregistered|DeviceTokenNotForTopic/.test(reason)
  ) return "gone";
  return "failed";
}
