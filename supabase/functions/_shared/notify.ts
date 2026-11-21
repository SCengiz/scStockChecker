// Delivers one notification to a user on every channel they set up:
// native push to each registered iPhone, and their ntfy topic if any.
import type { SupabaseClient } from "jsr:@supabase/supabase-js@2";
import { apnsConfigured, type Push, sendPush } from "./apns.ts";
import { sendNtfy } from "./ntfy.ts";

export interface Message {
  title: string;
  body: string;
  url?: string;
  imageUrl?: string | null;
  /** 1-5 (ntfy); 5 also makes the iOS push time-sensitive. */
  priority?: number;
  tags?: string[];
  threadId?: string;
}

/** True when at least one channel accepted the message. */
export async function notifyUser(
  db: SupabaseClient,
  userId: string,
  ntfyTopic: string | null | undefined,
  m: Message,
): Promise<boolean> {
  const jobs: Promise<boolean>[] = [];
  if (apnsConfigured()) {
    const { data: devices } = await db.from("device_tokens").select(
      "token, environment",
    ).eq("user_id", userId);
    const push: Push = {
      title: m.title,
      body: m.body,
      url: m.url,
      timeSensitive: (m.priority ?? 4) >= 5,
      threadId: m.threadId,
    };
    for (const d of devices ?? []) {
      jobs.push(
        sendPush(d, push).then(async (r) => {
          if (r === "gone") {
            await db.from("device_tokens").delete().eq("token", d.token);
          }
          return r === "sent";
        }).catch((e) => {
          console.error("apns failed", e instanceof Error ? e.message : e);
          return false;
        }),
      );
    }
  }
  if (ntfyTopic) {
    jobs.push(
      sendNtfy({
        topic: ntfyTopic,
        title: m.title,
        message: m.body,
        click: m.url,
        imageUrl: m.imageUrl,
        priority: m.priority,
        tags: m.tags,
      }).then(() => true).catch((e) => {
        console.error("ntfy failed", e instanceof Error ? e.message : e);
        return false;
      }),
    );
  }
  return (await Promise.all(jobs)).some(Boolean);
}
