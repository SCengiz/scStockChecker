import { getJson } from "./http.ts";
import { type BrandAdapter, BrandError, type ColorInfo, type ProductInfo } from "./types.ts";

// Product pages look like
// https://shop.mango.com/tr/tr/p/kadin/palto/buyuk-beden/el-yapimi-yun-kemerli-palto/37096727?c=99
// (the colour may also come as a path segment after the id: .../37096727/99).
const PRODUCT_PATH = /^\/([a-z]{2})\/([a-z]{2})\/p\/.+?\/(\d{8})(?:\/(\d{2,3}))?(?:\/.*)?$/;

const API = "https://online-orchestrator.mango.com";
const MEDIA = "https://media.mango.com";

function isMangoHost(url: URL): boolean {
  return url.hostname === "shop.mango.com" || url.hostname === "mango.com" || url.hostname === "www.mango.com";
}

// deno-lint-ignore no-explicit-any
type Json = any;

function mainImage(c: Json): string | null {
  const looks = c.looks ?? {};
  const look = looks["00"] ?? Object.values(looks)[0] as Json;
  const images = look?.images ?? {};
  return images.B?.img ?? images.F?.img ?? (Object.values(images)[0] as Json)?.img ?? c.bulletImg ?? null;
}

/**
 * Mango lists each colour of a garment, but a colour can be a separate product
 * (its own 8-digit reference) with its own stock and prices. The reference is in
 * the colour's image names: /is/image/punto/<reference>-<colour>-020.
 */
export function colorReferences(product: Json): Map<string, string> {
  const refs = new Map<string, string>();
  for (const c of product?.colors ?? []) {
    const id = String(c.id);
    const img = `${c.bulletImg ?? ""} ${mainImage(c) ?? ""}`;
    const m = img.match(new RegExp(`/(\\d{8})-${id}-`));
    refs.set(id, m?.[1] ?? String(product.reference));
  }
  return refs;
}

/**
 * Builds a ProductInfo from Mango's product response plus stock and prices keyed by
 * colour id (merged across references). Colours without stock or price data are
 * left out: they were not fetched (or Mango no longer sells them).
 */
export function parseMangoProduct(
  product: Json,
  stockByColor: Record<string, Json>,
  pricesByColor: Record<string, Json>,
  pageUrl: URL,
): ProductInfo {
  if (!product?.reference || !Array.isArray(product.colors)) {
    throw new BrandError("Mango response has no product data");
  }
  let currency: string | null = null;
  const known = product.colors.filter((c: Json) => stockByColor[String(c.id)] || pricesByColor[String(c.id)]);
  const colors: ColorInfo[] = known.map((c: Json) => {
    const id = String(c.id);
    const price = pricesByColor[id]?.default ?? pricesByColor[id];
    if (price?.currency) currency = String(price.currency);
    const img = mainImage(c);
    const inStock = stockByColor[id]?.sizes ?? {};
    return {
      id,
      name: String(c.label ?? id),
      imageUrl: img ? `${product.assetsDomain ?? MEDIA}${img}` : null,
      price: typeof price?.price === "number" ? price.price : null,
      sizes: (c.sizes ?? []).map((s: Json) => ({
        id: String(s.id),
        name: String(s.label ?? s.shortDescription ?? s.id),
        availability: inStock[String(s.id)]?.available === true ? "in_stock" : "out_of_stock",
      })),
    };
  });
  if (!colors.length) throw new BrandError("Mango returned no stock for this product");
  const canonical = product.url ? new URL(product.url, pageUrl.origin).toString() : `${pageUrl.origin}${pageUrl.pathname}`;
  return {
    brand: "mango",
    externalId: String(product.reference),
    name: String(product.name ?? ""),
    url: canonical,
    currency: currency ?? (pageUrl.pathname.startsWith("/tr/") ? "TRY" : null),
    colors,
  };
}

export const mango: BrandAdapter = {
  brand: "mango",

  matchesProduct(url) {
    return isMangoHost(url) && PRODUCT_PATH.test(decodeURI(url.pathname));
  },

  matchesWishlist() {
    return false;
  },

  async fetchProduct(url, opts) {
    const m = decodeURI(url.pathname).match(PRODUCT_PATH);
    if (!m) throw new BrandError("Not a Mango product URL");
    const [, country, lang, id] = m;
    const base = `countryIso=${country.toUpperCase()}&channelId=shop`;
    const al = `${lang}-${country.toUpperCase()},${lang};q=0.9`;
    const product = await getJson(`${API}/v4/products?${base}&languageIso=${lang}&productId=${id}`, al) as Json;

    // A stock check needs one colour: ask only for its reference. Adding a link
    // shows every colour, so ask for all of them.
    const refs = colorReferences(product);
    const wanted = opts?.onlyColor && refs.has(opts.onlyColor)
      ? [refs.get(opts.onlyColor)!]
      : [...new Set(refs.values())];
    const stock: Record<string, Json> = {};
    const prices: Record<string, Json> = {};
    await Promise.all(wanted.map(async (ref) => {
      const q = `${base}&productId=${ref}`;
      const [s, p] = await Promise.all([
        getJson(`${API}/v3/stock/products?${q}`, al) as Promise<Json>,
        getJson(`${API}/v4/prices/products?${q}`, al) as Promise<Json>,
      ]);
      // Each reference answers for its own colours only.
      for (const [color, owner] of refs) {
        if (owner !== ref) continue;
        if (s?.colors?.[color]) stock[color] = s.colors[color];
        if (p?.[color]) prices[color] = p[color];
      }
    }));

    const info = parseMangoProduct(product, stock, prices, url);
    // The colour in the link comes first, so the app preselects it.
    const pinned = mangoColorOf(url);
    if (pinned) info.colors.sort((a, b) => Number(b.id === pinned) - Number(a.id === pinned));
    return info;
  },

  fetchWishlist() {
    return Promise.reject(new BrandError("Mango favori listeleri henüz desteklenmiyor", 400));
  },
};

/** Colour id pinned in a Mango link (?c=99 or .../<id>/99), if any. */
export function mangoColorOf(url: URL): string | null {
  return url.searchParams.get("c") ?? decodeURI(url.pathname).match(PRODUCT_PATH)?.[4] ?? null;
}
