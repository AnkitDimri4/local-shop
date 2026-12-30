// The shop pages: what search engines and people see, checked on the seed
// shops, and that a shop's own text can never break the page.
import { describe, test } from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { build, checkShop, clock, dayRange, esc, rupees, shopJsonLd, shopMeta, shopPage } from "../build.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const seedFile = join(here, "..", "..", "assets", "seed", "shops.json");
const { shops } = JSON.parse(readFileSync(seedFile, "utf8"));
const site = { baseUrl: "https://shops.example", appUrl: "https://play.example/app", city: "Dehradun" };
const doon = shops.find((s) => s.id === "doon-bakery");

const jsonLdOf = (html) => JSON.parse(html.match(/<script type="application\/ld\+json">(.*?)<\/script>/s)[1]);
const count = (html, re) => (html.match(re) ?? []).length;

describe("small pieces", () => {
  test("money, times and days read the way people say them", () => {
    assert.equal(rupees(4000), "₹40");
    assert.equal(rupees(4050), "₹40.50");
    assert.equal(rupees(125000), "₹1,250");
    assert.equal(clock("08:00"), "8 am");
    assert.equal(clock("21:30"), "9:30 pm");
    assert.equal(clock("12:00"), "12 pm");
    assert.equal(clock("00:15"), "12:15 am");
    assert.equal(dayRange(["Mo", "Tu", "We", "Th", "Fr", "Sa"]), "Mon to Sat");
    assert.equal(dayRange(["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]), "Every day");
    assert.equal(dayRange(["Su"]), "Sun");
  });

  test("text is escaped for HTML", () => {
    assert.equal(esc(`<a href="x">Tom & Jerry's</a>`), "&lt;a href=&quot;x&quot;&gt;Tom &amp; Jerry&#39;s&lt;/a&gt;");
  });
});

describe("every seed shop's page", () => {
  for (const shop of shops) {
    test(`${shop.name}: title, description and one heading`, () => {
      const { title, description } = shopMeta(shop, site);
      assert.ok(title.length >= 30 && title.length <= 60, `title is ${title.length}: ${title}`);
      assert.ok(description.length >= 70 && description.length <= 160, `description is ${description.length}`);
      const html = shopPage(shop, site);
      assert.equal(count(html, /<h1>/g), 1);
      assert.match(html, /<html lang="en-IN">/);
      assert.match(html, /<meta name="viewport" content="width=device-width, initial-scale=1">/);
      assert.ok(html.includes(`<link rel="canonical" href="https://shops.example/shops/${shop.id}/">`));
      assert.ok(html.includes(`<meta property="og:image" content="https://shops.example/shops/${shop.id}/card.jpg">`));
      assert.ok(html.includes(`href="https://play.example/app"`), "links to the app");
    });

    test(`${shop.name}: structured data Google needs for a local business`, () => {
      const data = jsonLdOf(shopPage(shop, site));
      assert.equal(data["@context"], "https://schema.org");
      assert.ok(["GroceryStore", "Bakery", "Pharmacy", "Store"].includes(data["@type"]));
      assert.equal(data.name, shop.name);
      assert.equal(data.url, `https://shops.example/shops/${shop.id}/`);
      // Required by Google for LocalBusiness: name and a full address
      const a = data.address;
      assert.equal(a["@type"], "PostalAddress");
      for (const k of ["streetAddress", "addressLocality", "addressRegion", "postalCode", "addressCountry"]) assert.ok(a[k], k);
      assert.match(a.postalCode, /^\d{6}$/);
      assert.equal(a.addressCountry, "IN");
      for (const h of data.openingHoursSpecification) {
        assert.ok(h.dayOfWeek.every((d) => /^(Mon|Tues|Wednes|Thurs|Fri|Satur|Sun)day$/.test(d)));
        assert.match(h.opens, /^\d\d:\d\d$/);
        assert.match(h.closes, /^\d\d:\d\d$/);
      }
      const offers = data.hasOfferCatalog.itemListElement;
      assert.ok(offers.length >= 1 && offers.length <= 6);
      for (const o of offers) {
        assert.match(o.price, /^\d+\.\d\d$/);
        assert.equal(o.priceCurrency, "INR");
        assert.ok(o.itemOffered.name);
      }
    });
  }

  test("the popular items are the shop's own picks, with their prices", () => {
    const html = shopPage(doon, site);
    assert.ok(html.includes("<span>Rusk, 300 g</span><span class=\"price\">₹90</span>"));
    assert.ok(!html.includes("Garlic bread"), "only the popular ones");
    assert.equal(jsonLdOf(html).hasOfferCatalog.itemListElement.find((o) => o.itemOffered.name === "Rusk, 300 g").price, "90.00");
  });

  test("an item out of stock says so, on the page and in the data", () => {
    const shop = { ...doon, items: doon.items.map((i) => (i.id === "doon-01" ? { ...i, stock: 0 } : i)) };
    const html = shopPage(shop, site);
    assert.match(html, /White bread <span class="out">\(out of stock\)<\/span>/);
    assert.equal(jsonLdOf(html).hasOfferCatalog.itemListElement[0].availability, "https://schema.org/OutOfStock");
  });
});

describe("a shop's own text can't break its page", () => {
  const nasty = { ...doon, name: `Doon </script><script>alert(1)</script> & "Co"`, about: "<img src=x onerror=alert(1)>" };
  const html = shopPage(nasty, site);

  test("in the HTML", () => {
    assert.ok(!html.includes("<script>alert(1)"));
    assert.ok(!html.includes("<img src=x"));
    assert.ok(html.includes("&lt;img src=x onerror=alert(1)&gt;"));
  });

  test("in the structured data, which still reads back the same", () => {
    assert.equal(count(html, /<\/script>/g), 1, "only the data's own closing tag");
    assert.equal(jsonLdOf(html).name, nasty.name);
  });
});

describe("checking a shop before it's published", () => {
  test("refuses one without an address, hours or a safe ID", () => {
    assert.throws(() => checkShop({ ...doon, address: undefined }), /no address/);
    assert.throws(() => checkShop({ ...doon, address: { ...doon.address, postalCode: "" } }), /postalCode/);
    assert.throws(() => checkShop({ ...doon, hours: [{ days: ["Monday"], opens: "08:00", closes: "20:00" }] }), /Mo to Su/);
    assert.throws(() => checkShop({ ...doon, hours: [{ days: ["Mo"], opens: "8am", closes: "20:00" }] }), /HH:MM/);
    assert.throws(() => checkShop({ ...doon, id: "../admin" }), /a-z, 0-9/);
    assert.doesNotThrow(() => checkShop(doon));
  });
});

describe("the whole site", () => {
  test("a page per open shop, an index, a sitemap and robots.txt", () => {
    const out = mkdtempSync(join(tmpdir(), "site-"));
    try {
      const built = build({ shopsFile: seedFile, out, site, today: "2026-12-30" });
      assert.deepEqual(built, shops.filter((s) => s.open !== false).map((s) => s.id));
      for (const id of built) {
        assert.ok(existsSync(join(out, "shops", id, "index.html")));
        assert.ok(existsSync(join(out, "shops", id, "card.jpg")));
      }
      const map = readFileSync(join(out, "sitemap.xml"), "utf8");
      assert.equal(count(map, /<url>/g), built.length + 1);
      assert.ok(map.includes("<loc>https://shops.example/shops/doon-bakery/</loc><lastmod>2026-12-30</lastmod>"));
      assert.equal(readFileSync(join(out, "robots.txt"), "utf8"), "User-agent: *\nAllow: /\n\nSitemap: https://shops.example/sitemap.xml\n");
      const index = readFileSync(join(out, "index.html"), "utf8");
      for (const id of built) assert.ok(index.includes(`href="/shops/${id}/"`));
      assert.match(readFileSync(join(out, "404.html"), "utf8"), /noindex/);
    } finally {
      rmSync(out, { recursive: true, force: true });
    }
  });

  test("a closed shop isn't published", () => {
    const out = mkdtempSync(join(tmpdir(), "site-"));
    const file = join(out, "shops.json");
    try {
      const closed = { shops: shops.map((s) => (s.id === "doon-bakery" ? { ...s, open: false } : s)) };
      writeFileSync(file, JSON.stringify(closed));
      const built = build({ shopsFile: file, out: join(out, "dist"), site, today: "2026-12-30" });
      assert.ok(!built.includes("doon-bakery"));
      assert.ok(!existsSync(join(out, "dist", "shops", "doon-bakery")));
    } finally {
      rmSync(out, { recursive: true, force: true });
    }
  });
});
