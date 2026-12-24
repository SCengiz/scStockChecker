import { type Availability, isAvailable, type ProductInfo } from "./brands/index.ts";

export interface StoredSize {
  name: string;
  availability: Availability;
}

export interface ItemRow {
  id: string;
  user_id: string;
  brand: string;
  url: string;
  color_id: string | null;
  wanted_sizes: string[];
  sizes: StoredSize[];
}

const norm = (s: string) => s.trim().toLocaleLowerCase("tr");
/** "M (US M)" -> "m": lets a typed "M" match Zara's longer size labels. */
const base = (s: string) => norm(s.replace(/\s*\(.*\)\s*$/, ""));

/** True when the user wants this size (an empty list means any size). */
export function isWanted(wanted: string[], size: string): boolean {
  return wanted.length === 0 || wanted.some((w) => norm(w) === norm(size) || base(w) === base(size));
}

/**
 * The size a tapped restock may put in the cart by itself: the only one that came
 * in, and one the user picked by name. Otherwise empty: the product page opens.
 */
export function cartSizes(wanted: string[], cameIn: string[]): string[] {
  return wanted.length > 0 && cameIn.length === 1 && isWanted(wanted, cameIn[0]) ? cameIn : [];
}

function availableWanted(wanted: string[], sizes: StoredSize[]): Set<string> {
  return new Set(sizes.filter((s) => isAvailable(s.availability) && isWanted(wanted, s.name)).map((s) => s.name));
}

/**
 * Wanted sizes that came into stock / sold out / were announced as "coming
 * soon" since the previous check. Nothing is reported on the first check (no
 * previous data), so adding an item that is already in stock does not notify.
 */
export function diffSizes(
  item: Pick<ItemRow, "wanted_sizes" | "sizes">,
  next: StoredSize[],
): { cameIn: string[]; wentOut: string[]; comingSoon: string[]; wentLow: string[] } {
  if (item.sizes.length === 0) return { cameIn: [], wentOut: [], comingSoon: [], wentLow: [] };
  const before = availableWanted(item.wanted_sizes, item.sizes);
  const after = availableWanted(item.wanted_sizes, next);
  const prev = new Map(item.sizes.map((s) => [s.name, s.availability]));
  return {
    cameIn: [...after].filter((s) => !before.has(s)),
    wentOut: [...before].filter((s) => !after.has(s)),
    comingSoon: next
      .filter((s) => s.availability === "coming_soon" && isWanted(item.wanted_sizes, s.name))
      .filter((s) => prev.get(s.name) === "out_of_stock")
      .map((s) => s.name),
    // Only for sizes the user picked; with "any size" this would be noise.
    wentLow: item.wanted_sizes.length === 0 ? [] : next
      .filter((s) => s.availability === "low_on_stock" && isWanted(item.wanted_sizes, s.name))
      .filter((s) => prev.get(s.name) === "in_stock")
      .map((s) => s.name),
  };
}

/** Wanted sizes currently marked "coming soon". */
export function wantedComingSoon(wanted: string[], sizes: StoredSize[]): string[] {
  return sizes.filter((s) => s.availability === "coming_soon" && isWanted(wanted, s.name)).map((s) => s.name);
}

/** Hour of day (0-23) in Istanbul. */
export function istanbulHour(date: Date): number {
  return Number(new Intl.DateTimeFormat("en-GB", { hour: "2-digit", hour12: false, timeZone: "Europe/Istanbul" })
    .format(date)) % 24;
}

/**
 * Why an item should be checked at the fast rate right now, or null.
 * - a wanted size is "coming soon" (a restock is announced),
 * - a wanted size sold out within the last hour (it often comes back),
 * - it is the hour of day the item came into stock before.
 */
export function hotReason(
  comingSoon: string[],
  lastSoldOut: Date | null,
  restockHours: Set<number>,
  now: Date,
): string | null {
  if (comingSoon.length) return "coming_soon";
  if (lastSoldOut && now.getTime() - lastSoldOut.getTime() < 3_600_000) return "recently_sold_out";
  if (restockHours.has(istanbulHour(now))) return "restock_hour";
  return null;
}

/** Pick the tracked colour of a product (falls back to the first colour). */
export function pickColor(product: ProductInfo, colorId: string | null) {
  return product.colors.find((c) => c.id === colorId) ?? product.colors[0] ?? null;
}

/**
 * Product page URL pinned to a colour: Zara's ?v1=, Mango's /<reference>/<colour>/00
 * path (Mango's site refuses ?c= and bare product links with 403).
 */
export function colorUrl(url: string, colorId: string | null): string {
  if (!colorId) return url;
  const u = new URL(url);
  if (u.hostname.endsWith("mango.com")) {
    u.pathname = u.pathname.replace(/(\/\d{8})(?:\/.*)?$/, `$1/${colorId}/00`);
    u.searchParams.delete("c");
    return u.toString();
  }
  u.searchParams.set("v1", colorId);
  return u.toString();
}

/** The user's saved sizes (profiles.size_letter / size_number / size_shoe). */
export interface MySizes {
  letter: string | null;
  number: string | null;
  shoe: string | null;
}

/**
 * Picks the product sizes that match the user's saved sizes. Letter sizes
 * (XS–XXL) use `letter`; numeric sizes use `shoe` when the run has odd numbers
 * (35, 37, …: shoes), otherwise `number` (clothing 34, 36, 38, …).
 */
export function matchMySizes(sizes: string[], mine: MySizes): string[] {
  const base = (s: string) => s.replace(/\s*\(.*\)\s*$/, "").trim().toLowerCase();
  const numeric = sizes.map(base).filter((s) => /^\d+$/.test(s)).map(Number);
  const isShoeRun = numeric.some((n) => n % 2 === 1);
  return sizes.filter((size) => {
    const b = base(size);
    if (/^\d+$/.test(b)) {
      const want = isShoeRun ? mine.shoe : mine.number;
      return want != null && base(want) === b;
    }
    return mine.letter != null && base(mine.letter) === b;
  });
}

/** Hour-of-day window [start, end) in Istanbul time; may wrap past midnight. */
export function inQuietHours(hour: number, start: number, end: number): boolean {
  if (start === end) return false;
  return start < end ? hour >= start && hour < end : hour >= start || hour < end;
}

/** When the quiet window that contains `now` ends (Istanbul time, UTC+3, no DST). */
export function quietEnd(now: Date, end: number): Date {
  const hour = istanbulHour(now);
  const hoursLeft = (end - hour + 24) % 24 || 24;
  const t = new Date(now.getTime() + hoursLeft * 3_600_000);
  t.setUTCMinutes(0, 0, 0);
  return t;
}
