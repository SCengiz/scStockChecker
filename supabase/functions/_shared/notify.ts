// Delivers one notification to every iPhone the user registered (APNs).
import type { SupabaseClient } from "jsr:@supabase/supabase-js@2";
import { apnsConfigured, type Push, sendPush } from "./apns.ts";

export interface Message {
  title: string;
  body: string;
  /** Product link opened when the notification is tapped. */
  url?: string;
  /** 5 makes the push time-sensitive (breaks through Focus). */
  priority?: number;
  /** Groups notifications of one product. */
  threadId?: string;
  /** Tracked item; adds the "Zara'da aç" / "Aldım" buttons. */
  itemId?: string;
  /** Sizes that came in (restocks only). */
  sizes?: string[];
  test?: boolean;
}

/** True when at least one iPhone accepted the message. */
export async function notifyUser(
  db: SupabaseClient,
  userId: string,
  m: Message,
): Promise<boolean> {
  if (!apnsConfigured()) return false;
  const { data: devices } = await db.from("device_tokens").select(
    "token, environment",
  ).eq("user_id", userId);
  const push: Push = {
    title: m.title,
    body: m.body,
    url: m.url,
    timeSensitive: (m.priority ?? 4) >= 5,
    threadId: m.threadId,
    itemId: m.itemId,
    sizes: m.sizes,
    test: m.test,
  };
  const results = await Promise.all(
    (devices ?? []).map((d) =>
      sendPush(d, push).then(async (r) => {
        // Apple says this token is dead (app deleted, etc.).
        if (r === "gone") {
          await db.from("device_tokens").delete().eq("token", d.token);
        }
        return r === "sent";
      }).catch((e) => {
        console.error("apns failed", e instanceof Error ? e.message : e);
        return false;
      })
    ),
  );
  return results.some(Boolean);
}
