import { assertEquals } from "jsr:@std/assert@1";
import { colorReferences, mango, mangoColorOf, parseMangoProduct } from "./mango.ts";
import { colorUrl } from "../stock.ts";

const page = new URL("https://shop.mango.com/tr/tr/p/kadin/palto/buyuk-beden/el-yapımı-yun-kemerli-palto/37096727/99/00");

Deno.test("matches Mango product links and reads the colour", () => {
  assertEquals(mango.matchesProduct(page), true);
  assertEquals(mangoColorOf(page), "99");
  assertEquals(mangoColorOf(new URL("https://shop.mango.com/tr/tr/p/kadin/palto/x/37096727?c=05")), "05");
  assertEquals(mango.matchesProduct(new URL("https://shop.mango.com/tr/tr/h/kadin")), false);
  assertEquals(colorUrl("https://shop.mango.com/tr/tr/p/a/37096727", "99"), "https://shop.mango.com/tr/tr/p/a/37096727/99/00");
  assertEquals(colorUrl("https://shop.mango.com/tr/tr/p/a/37096727/05/00?c=05", "99"), "https://shop.mango.com/tr/tr/p/a/37096727/99/00");
  assertEquals(mangoColorOf(new URL("https://shop.mango.com/tr/tr/p/a/37096727/35/00")), "35");
});

Deno.test("combines product, stock and prices", () => {
  const info = parseMangoProduct(
    {
      name: "Palto", reference: "37096727", url: "/tr/tr/p/kadin/palto/37096727", assetsDomain: "https://media.mango.com",
      colors: [{ id: "99", label: "Siyah", looks: { "00": { images: { B: { img: "/is/image/punto/37096727-99-900" } } } },
        sizes: [{ id: "20", label: "S" }, { id: "26", label: "2XL" }, { id: "30", label: "5XL" }] }],
    },
    { "99": { sizes: { "20": { available: true }, "26": { available: false } } } },
    { "99": { default: { price: 6999.99, currency: "TRY" } } },
    page,
  );
  assertEquals(info.brand, "mango");
  assertEquals(info.currency, "TRY");
  assertEquals(info.url, "https://shop.mango.com/tr/tr/p/kadin/palto/37096727");
  const c = info.colors[0];
  assertEquals([c.name, c.price, c.imageUrl], ["Siyah", 6999.99, "https://media.mango.com/is/image/punto/37096727-99-900"]);
  assertEquals(c.sizes.map((s) => s.availability), ["in_stock", "out_of_stock", "out_of_stock"]);
});

Deno.test("finds each colour's own reference from its images", () => {
  const refs = colorReferences({
    reference: "37096727",
    colors: [
      { id: "99", bulletImg: "/is/image/punto/37096727-99-020" },
      { id: "35", bulletImg: "/is/image/punto/37036728-35-020" },
      { id: "06", looks: {} },
    ],
  });
  assertEquals([...refs], [["99", "37096727"], ["35", "37036728"], ["06", "37096727"]]);
});
