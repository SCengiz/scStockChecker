// Called by pg_cron every 10 s while something is due. Fetches each due
// favourites list once (syncing and checking all its items from that one
// response), then checks the remaining items whose next_check_at has come, records
// stock changes (in stock / sold out / coming soon / price drop), notifies via
// iPhone push (APNs), and schedules each item's next check from its frequency group
// (check_tiers); with auto_priority, "hot" items get the Öncelikli rate.
// When the brand starts blocking us, all checks pause for BACKOFF_MINUTES.
import { createClient, type SupabaseClient } from "jsr:@supabase/supabase-js@2";
import {
  BrandError,
  type ProductInfo,
  type WishlistInfo,
} from "../_shared/brands/index.ts";
import { json } from "../_shared/cors.ts";
import { notifyUser } from "../_shared/notify.ts";
import {
  colorUrl,
  diffSizes,
  hotReason,
  cartSizes,
  inQuietHours,
  istanbulHour,
  type ItemRow,
  matchMySizes,
  type MySizes,
  pickColor,
  quietEnd,
  type StoredSize,
  wantedComingSoon,
} from "../_shared/stock.ts";

const WATCHLIST_SYNC_MINUTES = 5;
const CONCURRENCY = 6;
/** Alert when an item has not been read successfully for this long. */
const FAILING_ALERT_MINUTES = 10;
/** Pause after the brand answers 403/429 or with a bot-protection page. */
const BACKOFF_MINUTES = 5;
/**
 * Most product requests per minute we send to a brand. When the configured
 * intervals would need more, normal items are stretched first (priority
 * items keep their rate while they fit in the budget).
 */
export const MAX_REQUESTS_PER_MINUTE = 30;

type Db = SupabaseClient;
interface Settings {
  /** Interval of the built-in Normal group (items without a group). */
  normal: number;
  /** Interval of the built-in Öncelikli group (used for hot items). */
  priority: number;
  tiers: Map<string, number>;
  lastHealthAlert: Date | null;
  backoffUntil: Date | null;
  /** Master switch from the app: no checks at all while true. */
  paused: boolean;
  /** Multipliers keeping the load inside MAX_REQUESTS_PER_MINUTE (1 = no stretch). */
  stretch: { priority: number; normal: number };
}
interface Item extends ItemRow {
  price: number | null;
  target_price: number | null;
  last_ok_at: string | null;
  tier_id: string | null;
  auto_priority: boolean;
}
interface History {
  lastSoldOut: Date | null;
  restockHours: Set<number>;
}
/** Per-user settings the checker needs. */
interface Owner {
  mine: MySizes;
  autoSizes: boolean;
  /** The user switched their own tracking off. */
  paused: boolean;
  /** End of the current quiet window, or null when the user is not in quiet hours. */
  quietUntil: Date | null;
}

async function loadOwners(
  db: Db,
  now = new Date(),
): Promise<Map<string, Owner>> {
  const { data } = await db.from("profiles").select(
    "user_id, size_letter, size_number, size_shoe, auto_sizes, quiet_enabled, quiet_start, quiet_end, paused",
  );
  const hour = istanbulHour(now);
  return new Map((data ?? []).map((p) => [p.user_id, {
    mine: { letter: p.size_letter, number: p.size_number, shoe: p.size_shoe },
    autoSizes: p.auto_sizes,
    paused: p.paused,
    quietUntil:
      p.quiet_enabled && inQuietHours(hour, p.quiet_start, p.quiet_end)
        ? quietEnd(now, p.quiet_end)
        : null,
  }]));
}

/** A notification before it is addressed to a user. */
interface Note {
  title: string;
  message: string;
  priority: number;
}

type Stats = {
  checked: number;
  failed: number;
  cameIn: number;
  hot: number;
  blocked: string | null;
};

const errorText = (e: unknown) =>
  e instanceof Error
    ? e.message
    : typeof e === "object" && e && "message" in e
    ? String(e.message)
    : String(e);
const iso = (d = new Date()) => d.toISOString();
const itemKey = (url: string, colorId: string | null) =>
  `${url}|${colorId ?? ""}`;
const brandName = (b: string) => b.charAt(0).toUpperCase() + b.slice(1);
const money = (p: number | null, currency: string | null) =>
  p == null ? "" : new Intl.NumberFormat("tr-TR", {
    style: "currency",
    currency: currency ?? "TRY",
  }).format(p);

async function mapLimit<T>(
  items: T[],
  limit: number,
  fn: (item: T) => Promise<void>,
) {
  const queue = [...items];
  await Promise.all(
    Array.from({ length: Math.min(limit, queue.length) }, async () => {
      for (let next = queue.shift(); next !== undefined; next = queue.shift()) {
        await fn(next);
      }
    }),
  );
}

async function loadSettings(db: Db): Promise<Settings> {
  const [{ data: app }, { data: tiers }] = await Promise.all([
    db.from("app_settings").select(
      "last_health_alert_at, backoff_until, paused",
    ).eq("id", 1).single(),
    db.from("check_tiers").select("id, key, interval_seconds"),
  ]);
  const byKey = (k: string) =>
    tiers?.find((t) => t.key === k)?.interval_seconds;
  return {
    normal: byKey("normal") ?? 30,
    priority: byKey("priority") ?? 10,
    tiers: new Map((tiers ?? []).map((t) => [t.id, t.interval_seconds])),
    lastHealthAlert: app?.last_health_alert_at
      ? new Date(app.last_health_alert_at)
      : null,
    backoffUntil: app?.backoff_until ? new Date(app.backoff_until) : null,
    paused: app?.paused ?? false,
    stretch: { priority: 1, normal: 1 },
  };
}

/** Seconds between checks before load limiting: the group's interval, or the Öncelikli rate while hot. */
function rawInterval(
  item: Pick<Item, "tier_id" | "auto_priority">,
  hot: boolean,
  s: Settings,
): number {
  const base = (item.tier_id && s.tiers.get(item.tier_id)) || s.normal;
  return hot && item.auto_priority ? Math.min(base, s.priority) : base;
}

function intervalFor(item: Item, hot: boolean, s: Settings): number {
  const raw = rawInterval(item, hot, s);
  return Math.round(
    raw * (raw <= s.priority ? s.stretch.priority : s.stretch.normal),
  );
}

/**
 * Work out how much to stretch intervals so that all active items together stay
 * under MAX_REQUESTS_PER_MINUTE. Products tracked several times count once
 * (at their fastest rate), and so does each favourites list. Saves the result so the app can show it.
 */
async function planLoad(
  db: Db,
  s: Settings,
  owners: Map<string, Owner>,
): Promise<void> {
  const { data } = await db.from("tracked_items")
    .select(
      "user_id, url, color_id, watchlist_ids, tier_id, auto_priority, hot_reason",
    )
    .eq("active", true);
  const fastest = new Map<string, number>();
  for (const it of data ?? []) {
    if (owners.get(it.user_id)?.paused) continue;
    // A favourites list is one request for all its items, at its fastest item's rate.
    const ids: string[] = it.watchlist_ids ?? [];
    const keys = ids.length
      ? ids.map((id) => `list:${id}`)
      : [colorUrl(it.url, it.color_id)];
    const iv = rawInterval(it, it.hot_reason != null, s);
    for (const key of keys) {
      fastest.set(key, Math.min(fastest.get(key) ?? Infinity, iv));
    }
  }
  let priorityLoad = 0, normalLoad = 0;
  for (const iv of fastest.values()) {
    if (iv <= s.priority) priorityLoad += 60 / iv;
    else normalLoad += 60 / iv;
  }
  const budget = MAX_REQUESTS_PER_MINUTE;
  if (priorityLoad + normalLoad <= budget) {
    s.stretch = { priority: 1, normal: 1 };
  } else if (priorityLoad < budget * 0.8) {
    // Keep priority items as they are; give normal items what is left.
    s.stretch = { priority: 1, normal: normalLoad / (budget - priorityLoad) };
  } else {
    const all = (priorityLoad + normalLoad) / budget;
    s.stretch = { priority: all, normal: all };
  }
  await db.from("app_settings").update({
    load_per_minute: Math.round((priorityLoad + normalLoad) * 10) / 10,
    load_stretch: Math.round(s.stretch.normal * 100) / 100,
  }).eq("id", 1);
}

/** 403/429 or a bot-protection page means the brand is blocking us. */
/**
 * Brand requests go through the resolve-link function instead of this one:
 * Zara's bot protection has blocked the address check-stock runs from
 * ("Access Denied"), while resolve-link runs from another one.
 */
async function viaResolver(
  url: string,
  onlyColor: string | null = null,
): Promise<{ kind: string; product?: ProductInfo; wishlist?: WishlistInfo }> {
  const res = await fetch(`${Deno.env.get("SUPABASE_URL")}/functions/v1/resolve-link`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "Authorization": `Bearer ${Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")}`,
    },
    body: JSON.stringify({ url, onlyColor }),
  });
  const body = await res.json().catch(() => ({}));
  if (!res.ok) throw new BrandError(body?.error ?? `resolve-link HTTP ${res.status}`, res.status);
  return body;
}

async function fetchProductVia(url: string, onlyColor: string | null): Promise<ProductInfo> {
  const r = await viaResolver(url, onlyColor);
  if (!r.product) throw new BrandError("Not a product link");
  return r.product;
}

async function fetchWishlistVia(url: string): Promise<WishlistInfo> {
  const r = await viaResolver(url);
  if (!r.wishlist) throw new BrandError("Not a favourites link");
  return r.wishlist;
}

function isBlocked(e: unknown): boolean {
  return e instanceof BrandError && (e.status === 403 || e.status === 429);
}

const ITEM_COLUMNS =
  "id, user_id, brand, url, color_id, wanted_sizes, sizes, price, target_price, last_ok_at, tier_id, auto_priority";

/**
 * Favourites lists are fetched with one request that also carries every item's
 * size stock. A list is fetched when one of its active items is due (or every
 * WATCHLIST_SYNC_MINUTES to pick up additions); the request syncs the items and
 * checks all of them at once. Items the list response does not cover stay due
 * and are fetched one by one afterwards.
 */
async function refreshLists(
  db: Db,
  settings: Settings,
  owners: Map<string, Owner>,
  stats: Stats,
  /** Only lists never read yet (used while tracking is switched off). */
  onlyNew = false,
): Promise<number> {
  const syncDue = iso(new Date(Date.now() - WATCHLIST_SYNC_MINUTES * 60_000));
  const [{ data: lists, error }, { data: dueRows, error: e0 }] = await Promise
    .all([
      db.from("watchlists").select(
        "id, user_id, url, wanted_sizes, last_synced_at",
      ),
      db.from("tracked_items").select("watchlist_ids").eq("active", true)
        .neq("watchlist_ids", "{}")
        .or(
          `next_check_at.is.null,next_check_at.lte.${
            iso(new Date(Date.now() + 2000))
          }`,
        ),
    ]);
  if (error) throw error;
  if (e0) throw e0;
  const hasDue = new Set(
    (dueRows ?? []).flatMap((r) => r.watchlist_ids as string[]),
  );
  // A product in several lists is checked once per run.
  const done = new Set<string>();
  const due = (lists ?? []).filter((l) =>
    // No requests at all for users in their quiet hours.
    !owners.get(l.user_id)?.quietUntil &&
    // A paused user's new list is still read once, so its products show up.
    (!owners.get(l.user_id)?.paused || !l.last_synced_at) &&
    (onlyNew
      ? !l.last_synced_at
      : hasDue.has(l.id) || !l.last_synced_at || l.last_synced_at < syncDue)
  );

  // The same brand list saved by two users (or twice) is read once per run;
  // the query string (locale, utm_*) does not change which list it is.
  const reads = new Map<string, Promise<WishlistInfo>>();
  const readList = (raw: string) => {
    const u = new URL(raw);
    const key = `${u.origin}${u.pathname}`;
    if (!reads.has(key)) reads.set(key, fetchWishlistVia(raw));
    return reads.get(key)!;
  };

  let synced = 0;
  await mapLimit(due, CONCURRENCY, async (list) => {
    try {
      const wishlist = await readList(list.url);
      const { data: current, error: e1 } = await db
        .from("tracked_items").select("id, url, color_id").contains(
          "watchlist_ids",
          [list.id],
        );
      if (e1) throw e1;

      const have = new Set(
        (current ?? []).map((r) => itemKey(r.url, r.color_id)),
      );
      const keep = new Set(
        wishlist.items.map((it) => itemKey(it.url, it.colorId)),
      );
      const fresh = wishlist.items
        .filter((it) => !have.has(itemKey(it.url, it.colorId)))
        .map((it) => ({ url: it.url, color_id: it.colorId }));
      // The list mirrors the brand list exactly; "bought" only stops tracking.
      // When the brand sent only part of the list, nothing is removed.
      const gone = wishlist.complete === false ? [] : (current ?? [])
        .filter((r) => !keep.has(itemKey(r.url, r.color_id))).map((r) => r.id);

      // New rows, or the list joins a product already tracked (another list or on its own).
      if (fresh.length) {
        const { error: e2 } = await db.rpc("list_add_items", {
          p_list: list.id,
          p_user: list.user_id,
          p_brand: wishlist.brand,
          p_wanted: list.wanted_sizes,
          p_items: fresh,
        });
        if (e2) throw e2;
      }
      // Leaves this list; deleted only when it is in no other list and not added on its own.
      if (gone.length) {
        const { error: e3 } = await db.rpc("list_remove_items", {
          p_list: list.id,
          p_ids: gone,
        });
        if (e3) throw e3;
      }
      const changed = fresh.length > 0 || gone.length > 0;
      await db.from("watchlists").update({
        name: wishlist.name,
        last_synced_at: iso(),
        last_error: null,
        ...(changed
          ? {
            last_added: fresh.length,
            last_removed: gone.length,
            last_changed_at: iso(),
          }
          : {}),
      }).eq("id", list.id);
      synced++;

      // Check every active item of the list from the same response.
      const products = new Map(
        wishlist.items.filter((it) => it.product).map((
          it,
        ) => [itemKey(it.url, it.colorId), it.product!]),
      );
      const { data: rows } = await db.from("tracked_items").select(ITEM_COLUMNS)
        .contains("watchlist_ids", [list.id]).eq("active", true);
      const covered = ((rows ?? []) as Item[]).filter((r) =>
        products.has(itemKey(r.url, r.color_id)) && !done.has(r.id)
      );
      for (const r of covered) done.add(r.id);
      const history = await loadHistory(db, covered.map((r) => r.id));
      const owner = owners.get(list.user_id);
      await mapLimit(
        covered,
        CONCURRENCY,
        (item) =>
          applyResult(
            db,
            item,
            products.get(itemKey(item.url, item.color_id))!,
            owner,
            history.get(item.id),
            settings,
            stats,
          ),
      );
    } catch (e) {
      if (isBlocked(e)) stats.blocked = errorText(e);
      await db.from("watchlists").update({
        last_synced_at: iso(),
        last_error: errorText(e),
      }).eq("id", list.id);
      // Do not fall back to one request per item: that is exactly the load lists save.
      await db.from("tracked_items").update({
        last_checked_at: iso(),
        last_error: errorText(e),
        next_check_at: iso(
          new Date(Date.now() + Math.max(settings.normal, 60) * 1000),
        ),
      }).contains("watchlist_ids", [list.id]).eq("active", true)
        .or(
          `next_check_at.is.null,next_check_at.lte.${
            iso(new Date(Date.now() + 2000))
          }`,
        );
      stats.failed++;
    }
  });
  return synced;
}

/** Last sell-out and the hours of day each item came into stock (last 60 days). */
async function loadHistory(
  db: Db,
  itemIds: string[],
): Promise<Map<string, History>> {
  const history = new Map<string, History>();
  if (!itemIds.length) return history;
  const { data } = await db.from("stock_events")
    .select("item_id, started_at, ended_at")
    .eq("kind", "in_stock")
    .eq("wanted", true) // other sizes are statistics only; they do not change check rates
    .in("item_id", itemIds)
    .gt("started_at", iso(new Date(Date.now() - 60 * 86_400_000)));
  for (const e of data ?? []) {
    const h = history.get(e.item_id) ??
      { lastSoldOut: null, restockHours: new Set<number>() };
    h.restockHours.add(istanbulHour(new Date(e.started_at)));
    if (
      e.ended_at && (!h.lastSoldOut || new Date(e.ended_at) > h.lastSoldOut)
    ) h.lastSoldOut = new Date(e.ended_at);
    history.set(e.item_id, h);
  }
  return history;
}

async function checkDueItems(
  db: Db,
  settings: Settings,
  owners: Map<string, Owner>,
  stats: Stats,
): Promise<Stats> {
  const { data: items, error } = await db.from("tracked_items")
    .select(ITEM_COLUMNS)
    .eq("active", true)
    .or(
      `next_check_at.is.null,next_check_at.lte.${
        iso(new Date(Date.now() + 2000))
      }`,
    );
  if (error) throw error;

  // Items of users in quiet hours wait until the window ends, without a request.
  const sleeping = new Map<string, string[]>();
  const due: Item[] = [];
  for (const it of (items ?? []) as Item[]) {
    if (owners.get(it.user_id)?.paused) continue; // still due when switched on again
    const until = owners.get(it.user_id)?.quietUntil;
    if (until) {
      sleeping.set(iso(until), [...(sleeping.get(iso(until)) ?? []), it.id]);
    } else due.push(it);
  }
  for (const [until, ids] of sleeping) {
    await db.from("tracked_items").update({ next_check_at: until }).in(
      "id",
      ids,
    );
  }
  const history = await loadHistory(db, due.map((i) => i.id));

  // Fetch each product colour once, even if several items/users track it. The
  // colour goes in ?v1= because Zara names the product after the requested colour.
  const groups = new Map<string, Item[]>();
  for (const it of due) {
    const key = colorUrl(it.url, it.color_id);
    groups.set(key, [...(groups.get(key) ?? []), it]);
  }

  await mapLimit([...groups.entries()], CONCURRENCY, async ([url, rows]) => {
    let product: ProductInfo;
    try {
      product = await fetchProductVia(url, rows[0].color_id);
    } catch (e) {
      stats.failed += rows.length;
      if (isBlocked(e)) stats.blocked = errorText(e);
      // Retry failing items at the normal rate, not the fast one, to avoid hammering a block.
      await db.from("tracked_items").update({
        last_checked_at: iso(),
        last_error: errorText(e),
        next_check_at: iso(
          new Date(Date.now() + Math.max(settings.normal, 60) * 1000),
        ),
      }).in("id", rows.map((r) => r.id));
      return;
    }
    await Promise.all(
      rows.map((item) =>
        applyResult(
          db,
          item,
          product,
          owners.get(item.user_id),
          history.get(item.id),
          settings,
          stats,
        )
      ),
    );
  });
  return stats;
}

async function applyResult(
  db: Db,
  item: Item,
  product: ProductInfo,
  owner: Owner | undefined,
  history: History | undefined,
  settings: Settings,
  stats: Stats,
) {
  const now = new Date();
  const color = pickColor(product, item.color_id);
  const sizes: StoredSize[] = (color?.sizes ?? []).map((s) => ({
    name: s.name,
    availability: s.availability,
  }));
  const price = color?.price ?? null;
  // First check of a new product: pick the user's own sizes if they asked for that.
  let wanted: string[] | undefined;
  if (
    item.sizes.length === 0 && item.wanted_sizes.length === 0 &&
    owner?.autoSizes
  ) {
    const matched = matchMySizes(sizes.map((s) => s.name), owner.mine);
    if (matched.length) {
      wanted = matched;
      item = { ...item, wanted_sizes: matched };
    }
  }
  const { cameIn, wentOut, comingSoon, wentLow } = diffSizes(item, sizes);
  // Every size, for statistics ("does it come and go?"); only wanted ones notify.
  const every = diffSizes({ ...item, wanted_sizes: [] }, sizes);
  const otherIn = every.cameIn.filter((s) => !cameIn.includes(s));

  const lastSoldOut = wentOut.length ? now : history?.lastSoldOut ?? null;
  const hot = hotReason(
    wantedComingSoon(item.wanted_sizes, sizes),
    lastSoldOut,
    history?.restockHours ?? new Set(),
    now,
  );
  if (hot) stats.hot++;

  await db.from("tracked_items").update({
    external_id: product.externalId,
    name: product.name,
    color_id: color?.id ?? item.color_id,
    color_name: color?.name ?? null,
    image_url: color?.imageUrl ?? null,
    price,
    currency: product.currency,
    sizes,
    ...(wanted ? { wanted_sizes: wanted } : {}),
    last_checked_at: iso(now),
    last_ok_at: iso(now),
    last_error: null,
    hot_reason: hot,
    next_check_at: iso(
      new Date(
        now.getTime() + intervalFor(item, hot !== null, settings) * 1000,
      ),
    ),
  }).eq("id", item.id);
  stats.checked++;

  if (every.wentOut.length) {
    await db.from("stock_events").update({ ended_at: iso(now) })
      .eq("item_id", item.id).eq("kind", "in_stock").is("ended_at", null).in(
        "size_name",
        every.wentOut,
      );
  }

  const link = colorUrl(product.url, color?.id ?? null);
  const base = {
    user_id: item.user_id,
    item_id: item.id,
    brand: product.brand,
    product_name: product.name,
    color_name: color?.name ?? null,
    image_url: color?.imageUrl ?? null,
    url: link,
    price,
  };
  const head = `${brandName(product.brand)}: ${product.name}`;
  const colorPart = color ? ` · ${color.name}` : "";
  const events: {
    kind: string;
    sizes: string[];
    old_price?: number | null;
    note: Note | null;
    wanted?: boolean;
  }[] = [];
  if (otherIn.length) {
    events.push({ kind: "in_stock", sizes: otherIn, note: null, wanted: false });
  }

  if (cameIn.length) {
    stats.cameIn += cameIn.length;
    const low = sizes.filter((s) =>
      cameIn.includes(s.name) && s.availability === "low_on_stock"
    ).length > 0;
    events.push({
      kind: "in_stock",
      sizes: cameIn,
      note: {
        title: `🟢 ${cameIn.join(", ")} stokta! ${head}`,
        message: `${money(price, product.currency)}${colorPart}${
          low ? " · Az kaldı, hızlı ol!" : ""
        }`,
        priority: 5,
      },
    });
  }
  if (comingSoon.length) {
    events.push({
      kind: "coming_soon",
      sizes: comingSoon,
      note: {
        title: `⏳ Hazır ol: ${comingSoon.join(", ")} yakında geliyor`,
        message:
          `${head}${colorPart}. Bu ürün artık daha sık kontrol ediliyor.`,
        priority: 4,
      },
    });
  }
  if (wentLow.length) {
    events.push({
      kind: "low_stock",
      sizes: wentLow,
      note: {
        title: `⚠️ ${wentLow.join(", ")} az kaldı! ${head}`,
        message: `Bedenin tükenmek üzere. ${money(price, product.currency)}${colorPart}`,
        priority: 5,
      },
    });
  }
  if (item.price != null && price != null && price < item.price) {
    const target = item.target_price;
    const pct = Math.round((1 - price / item.price) * 100);
    const change = `${money(item.price, product.currency)} → ${
      money(price, product.currency)
    }${pct > 0 ? ` (%${pct} indirim)` : ""}${colorPart}`;
    // With a target price, only the drop that reaches it is announced.
    const note: Note | null = target == null
      ? { title: `🏷️ Fiyat düştü: ${head}`, message: change, priority: 4 }
      : price <= target && item.price > target
      ? { title: `🎯 Hedef fiyata indi: ${head}`, message: change, priority: 5 }
      : null;
    events.push({ kind: "price_drop", sizes: [""], old_price: item.price, note });
  }

  for (const ev of events) {
    const notified = ev.note
      ? await notifyUser(db, item.user_id, {
        title: ev.note.title,
        body: ev.note.message,
        url: link,
        priority: ev.note.priority,
        threadId: item.id,
        itemId: item.id,
        sizes: ev.kind === "in_stock"
          ? cartSizes(item.wanted_sizes, [...ev.sizes, ...otherIn])
          : undefined,
      })
      : false;
    await db.from("stock_events").insert(ev.sizes.map((size) => ({
      ...base,
      kind: ev.kind,
      size_name: size,
      old_price: ev.old_price ?? null,
      wanted: ev.wanted ?? true,
      notified,
    })));
  }
}

/** Warn every user (at most hourly) when some items could not be read for a while. */
async function alertIfFailing(
  db: Db,
  settings: Settings,
  owners: Map<string, Owner>,
) {
  if (
    settings.lastHealthAlert &&
    Date.now() - settings.lastHealthAlert.getTime() < 3_600_000
  ) return;
  const cutoff = iso(new Date(Date.now() - FAILING_ALERT_MINUTES * 60_000));
  const { data } = await db.from("tracked_items")
    .select("user_id, name, last_error")
    .eq("active", true)
    .not("last_error", "is", null)
    .or(`last_ok_at.is.null,last_ok_at.lt.${cutoff}`)
    .limit(200);
  const failing = (data ?? []).filter((f) => !owners.get(f.user_id)?.paused);
  if (!failing.length) return;

  await db.from("app_settings").update({ last_health_alert_at: iso() }).eq(
    "id",
    1,
  );
  // Each user hears only about their own items.
  const byUser = new Map<string, typeof failing>();
  for (const f of failing) {
    byUser.set(f.user_id, [...(byUser.get(f.user_id) ?? []), f]);
  }
  await Promise.all(
    [...byUser].map(([userId, items]) =>
      notifyUser(db, userId, {
        title: "⚠️ Stokçu Şefika: bazı ürünler kontrol edilemiyor",
        body:
          `${items.length} ürün ${FAILING_ALERT_MINUTES} dakikadır okunamıyor (${
            items.slice(0, 3).map((f) => f.name ?? "ürün").join(", ")
          }). Hata: ${items[0].last_error}`,
        priority: 4,
      })
    ),
  );
}

Deno.serve(async (req) => {
  const secret = Deno.env.get("CRON_SECRET");
  if (!secret || req.headers.get("x-cron-secret") !== secret) {
    return json({ error: "unauthorized" }, 401);
  }

  const db = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    {
      auth: { persistSession: false },
    },
  );
  const started = new Date();
  let result: Stats & { synced: number } | null = null;
  let error: string | null = null;
  try {
    const settings = await loadSettings(db);
    if (settings.backoffUntil && settings.backoffUntil > started) {
      return json({ skipped: "backoff", until: iso(settings.backoffUntil) });
    }
    const owners = await loadOwners(db);
    const stats: Stats = {
      checked: 0,
      failed: 0,
      cameIn: 0,
      hot: 0,
      blocked: null,
    };
    if (settings.paused) {
      // Tracking is off, but a newly added list is still read once so its
      // products show up; regular checks start when tracking is switched on.
      const synced = await refreshLists(db, settings, owners, stats, true);
      if (!synced && !stats.failed) return json({ skipped: "paused" });
      result = { synced, ...stats };
    } else {
      await planLoad(db, settings, owners);
      const synced = await refreshLists(db, settings, owners, stats);
      // Items left due (single products, or list items the list response missed).
      if (!stats.blocked) await checkDueItems(db, settings, owners, stats);
      result = { synced, ...stats };
    }
    if (result.blocked) {
      // Stop everything for a while; hammering a block can turn it into a long ban.
      await db.from("app_settings").update({
        backoff_until: iso(new Date(Date.now() + BACKOFF_MINUTES * 60_000)),
        backoff_reason: result.blocked,
      }).eq("id", 1);
      error =
        `Engellendi, kontroller ${BACKOFF_MINUTES} dk durduruldu: ${result.blocked}`;
    }
    await alertIfFailing(db, settings, owners);
  } catch (e) {
    error = errorText(e);
    console.error(error);
  }
  const ms = Date.now() - started.getTime();
  // Only runs that did something are logged; idle wake-ups would flood the log.
  if (error || (result && (result.synced || result.checked || result.failed))) {
    await Promise.all([
      db.from("check_runs").insert({
        started_at: iso(started),
        duration_ms: ms,
        lists_synced: result?.synced ?? 0,
        items_checked: result?.checked ?? 0,
        items_failed: result?.failed ?? 0,
        came_in: result?.cameIn ?? 0,
        error,
      }),
      db.from("check_runs").delete().lt(
        "started_at",
        iso(new Date(Date.now() - 86_400_000)),
      ),
    ]);
  }
  return error ? json({ error, ms }, 500) : json({ ...result, ms });
});
