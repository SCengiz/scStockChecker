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

/** Combines Mango's product, stock and price responses into one ProductInfo. */
export function parseMangoProduct(
  product: Json,
  stock: Json,
  prices: Json,
  pageUrl: URL,
): ProductInfo {
  if (!product?.reference || !Array.isArray(product.colors)) {
    throw new BrandError("Mango response has no product data");
  }
  let currency: string | null = null;
  // Mango lists sibling products (other references) as colours too; stock and
  // prices only cover this reference, so keep the colours they know about.
  const own = product.colors.filter((c: Json) => stock?.colors?.[String(c.id)] || prices?.[String(c.id)]);
  const colors: ColorInfo[] = (own.length ? own : product.colors).map((c: Json) => {
    const id = String(c.id);
    const price = prices?.[id]?.default ?? prices?.[id];
    if (price?.currency) currency = String(price.currency);
    const looks = c.looks ?? {};
    const look = looks["00"] ?? Object.values(looks)[0] as Json;
    const images = look?.images ?? {};
    const img = images.B?.img ?? images.F?.img ?? (Object.values(images)[0] as Json)?.img ?? c.bulletImg;
    const inStock = stock?.colors?.[id]?.sizes ?? {};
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

  async fetchProduct(url) {
    const m = decodeURI(url.pathname).match(PRODUCT_PATH);
    if (!m) throw new BrandError("Not a Mango product URL");
    const [, country, lang, id] = m;
    const q = `countryIso=${country.toUpperCase()}&channelId=shop&productId=${id}`;
    const al = `${lang}-${country.toUpperCase()},${lang};q=0.9`;
    const [product, stock, prices] = await Promise.all([
      getJson(`${API}/v4/products?${q}&languageIso=${lang}`, al),
      getJson(`${API}/v3/stock/products?${q}`, al),
      getJson(`${API}/v4/prices/products?${q}`, al),
    ]);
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
