// The public web pages: one per shop, for search engines and people who find
// the shop there, plus an index of the shops, a sitemap and robots.txt.
// Plain HTML, built ahead of time from the shops' data: fast on a phone, and
// read in full by search engines, unlike the Flutter web app. No packages.
//
//   node build.mjs                      the seed file's shops, into dist/
//   node build.mjs path/to/shops.json   the same shape, from somewhere else
import { copyFileSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));

/** Text made safe for HTML, inside elements and attribute values alike. */
export const esc = (text) =>
  String(text ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

/** Paise as rupees, the Indian way: ₹1,250, or ₹40.50 with paise. */
export function rupees(paise) {
  const whole = Math.floor(paise / 100);
  const rest = paise % 100;
  return `₹${whole.toLocaleString("en-IN")}${rest ? `.${String(rest).padStart(2, "0")}` : ""}`;
}

const DAYS = { Mo: "Monday", Tu: "Tuesday", We: "Wednesday", Th: "Thursday", Fr: "Friday", Sa: "Saturday", Su: "Sunday" };
const SHORT = { Mo: "Mon", Tu: "Tue", We: "Wed", Th: "Thu", Fr: "Fri", Sa: "Sat", Su: "Sun" };

// schema.org's type for each kind of shop; any other kind is a plain Store
const TYPES = { Groceries: "GroceryStore", Bakery: "Bakery", Pharmacy: "Pharmacy" };

/** 08:00 → 8 am, 21:30 → 9:30 pm. */
export function clock(hhmm) {
  const [h, m] = hhmm.split(":").map(Number);
  const hour = h % 12 || 12;
  return `${hour}${m ? `:${String(m).padStart(2, "0")}` : ""} ${h < 12 ? "am" : "pm"}`;
}

/** "Mon to Sat", "Every day", or "Sun": a run of days, as a person says it. */
export function dayRange(days) {
  if (days.length === 7) return "Every day";
  if (days.length === 1) return SHORT[days[0]];
  return `${SHORT[days[0]]} to ${SHORT[days.at(-1)]}`;
}

export const shopUrl = (site, shop) => `${site.baseUrl}/shops/${shop.id}/`;

const addressLine = (a) => `${a.street}, ${a.locality} ${a.postalCode}`;

/** The shop's few best-known items, in the order the shop listed them. */
const popularItems = (shop) => {
  const wanted = new Set(shop.popular ?? []);
  const picked = shop.items.filter((i) => wanted.has(i.id));
  return picked.length ? picked : shop.items.slice(0, 6);
};

/** The 50–60 character title and ≤160 character description search shows. */
export function shopMeta(shop, site) {
  const title = `${shop.name}, ${shop.area}, ${site.city}: order online`;
  const names = popularItems(shop).slice(0, 3).map((i) => i.name.split(",")[0]).join(", ");
  let description = `${shop.about} Order ${names} and more on Local Shop, pay by UPI, and collect.`;
  if (description.length > 160) description = `${shop.about} Order on Local Shop, pay by UPI, and collect.`;
  return { title, description };
}

/** schema.org LocalBusiness data, as Google's Rich Results Test reads it. */
export function shopJsonLd(shop, site) {
  const a = shop.address;
  return {
    "@context": "https://schema.org",
    "@type": TYPES[shop.kind] ?? "Store",
    "@id": `${shopUrl(site, shop)}#shop`,
    name: shop.name,
    description: shop.about,
    url: shopUrl(site, shop),
    image: `${site.baseUrl}/shops/${shop.id}/card.jpg`,
    priceRange: "₹",
    currenciesAccepted: "INR",
    paymentAccepted: "UPI",
    address: {
      "@type": "PostalAddress",
      streetAddress: a.street,
      addressLocality: a.locality,
      addressRegion: a.region,
      postalCode: a.postalCode,
      addressCountry: a.country,
    },
    openingHoursSpecification: shop.hours.map((h) => ({
      "@type": "OpeningHoursSpecification",
      dayOfWeek: h.days.map((d) => DAYS[d]),
      opens: h.opens,
      closes: h.closes,
    })),
    hasOfferCatalog: {
      "@type": "OfferCatalog",
      name: `Popular at ${shop.name}`,
      itemListElement: popularItems(shop).map((i) => ({
        "@type": "Offer",
        price: (i.pricePaise / 100).toFixed(2),
        priceCurrency: "INR",
        availability: `https://schema.org/${i.stock > 0 ? "InStock" : "OutOfStock"}`,
        itemOffered: { "@type": "Product", name: i.name },
      })),
    },
  };
}

// JSON inside <script>: "</" would end the script early, so it's escaped
const jsonInHtml = (value) => JSON.stringify(value).replace(/</g, "\\u003c");

const CSS = `
:root{--ink:#16211f;--soft:#4a5754;--line:#dfe6e4;--bg:#f6faf9;--card:#fff;--brand:#08705f;--on-brand:#fff}
@media (prefers-color-scheme:dark){:root{--ink:#e7efed;--soft:#b2c0bc;--line:#2c3836;--bg:#0f1514;--card:#172120;--brand:#5fd3bb;--on-brand:#00201a}}
*{box-sizing:border-box}
body{margin:0;font:16px/1.55 system-ui,-apple-system,"Segoe UI",Roboto,"Noto Sans",sans-serif;color:var(--ink);background:var(--bg)}
a{color:var(--brand)}
header,main,footer{max-width:44rem;margin:0 auto;padding:0 1.25rem}
header{padding-top:1rem;padding-bottom:.5rem}
header a{font-weight:700;text-decoration:none;font-size:1.05rem}
h1{font-size:1.85rem;line-height:1.2;margin:.75rem 0 .25rem}
h2{font-size:1.15rem;margin:1.75rem 0 .6rem}
.kind{color:var(--soft);margin:0}
.card{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:1rem 1.1rem}
.order{display:inline-block;margin:1.25rem 0 .25rem;padding:.8rem 1.3rem;border-radius:999px;background:var(--brand);color:var(--on-brand);font-weight:650;text-decoration:none}
ul.items{list-style:none;margin:0;padding:0}
ul.items li{display:flex;justify-content:space-between;gap:1rem;padding:.6rem 0;border-bottom:1px solid var(--line)}
ul.items li:last-child{border-bottom:0}
.price{font-variant-numeric:tabular-nums;white-space:nowrap}
.out{color:var(--soft);font-size:.9rem}
address{font-style:normal}
table{border-collapse:collapse;width:100%}
td{padding:.35rem 0;vertical-align:top}
td+td{text-align:right}
ul.shops{list-style:none;padding:0;margin:0;display:grid;gap:.75rem}
ul.shops a{display:block;text-decoration:none;color:inherit}
ul.shops strong{color:var(--brand);font-size:1.1rem}
footer{color:var(--soft);font-size:.9rem;padding-top:2.5rem;padding-bottom:2rem}
`.trim().replace(/\n/g, "");

function page({ site, path, title, description, image, jsonLd, body }) {
  const url = `${site.baseUrl}${path}`;
  return `<!doctype html>
<html lang="en-IN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${esc(title)}</title>
<meta name="description" content="${esc(description)}">
<link rel="canonical" href="${esc(url)}">
<meta name="theme-color" content="#08705f">
<meta property="og:type" content="website">
<meta property="og:site_name" content="Local Shop">
<meta property="og:title" content="${esc(title)}">
<meta property="og:description" content="${esc(description)}">
<meta property="og:url" content="${esc(url)}">
<meta property="og:locale" content="en_IN">
${image ? `<meta property="og:image" content="${esc(image)}">\n<meta property="og:image:width" content="1200">\n<meta property="og:image:height" content="630">\n<meta name="twitter:card" content="summary_large_image">` : `<meta name="twitter:card" content="summary">`}
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<style>${CSS}</style>
${jsonLd ? `<script type="application/ld+json">${jsonInHtml(jsonLd)}</script>\n` : ""}</head>
<body>
<header><a href="/">Local Shop</a></header>
<main>
${body}
</main>
<footer>Local Shop: order from the shops near you in ${esc(site.city)}, pay by UPI, and collect.</footer>
</body>
</html>
`;
}

/** One shop's page. */
export function shopPage(shop, site) {
  const { title, description } = shopMeta(shop, site);
  const items = popularItems(shop)
    .map(
      (i) =>
        `<li><span>${esc(i.name)}${i.stock > 0 ? "" : ` <span class="out">(out of stock)</span>`}</span><span class="price">${esc(rupees(i.pricePaise))}</span></li>`,
    )
    .join("\n");
  const hours = shop.hours
    .map((h) => `<tr><td>${esc(dayRange(h.days))}</td><td>${esc(clock(h.opens))} to ${esc(clock(h.closes))}</td></tr>`)
    .join("\n");
  const body = `<h1>${esc(shop.name)}</h1>
<p class="kind">${esc(shop.kind)} · ${esc(shop.area)}, ${esc(site.city)}</p>
<p>${esc(shop.about)}</p>
<a class="order" href="${esc(site.appUrl)}">Order from ${esc(shop.name)} in the app</a>
<h2>Popular here</h2>
<div class="card"><ul class="items">
${items}
</ul></div>
<h2>Opening hours</h2>
<div class="card"><table>
${hours}
</table></div>
<h2>Where it is</h2>
<div class="card"><address>${esc(addressLine(shop.address))}</address></div>
<p><a href="/">More shops in ${esc(site.city)}</a></p>`;
  return page({
    site,
    path: `/shops/${shop.id}/`,
    title,
    description,
    image: `${site.baseUrl}/shops/${shop.id}/card.jpg`,
    jsonLd: shopJsonLd(shop, site),
    body,
  });
}

/** The index: every shop, with a link to its page. */
export function indexPage(shops, site) {
  const list = shops
    .map(
      (s) =>
        `<li class="card"><a href="/shops/${esc(s.id)}/"><strong>${esc(s.name)}</strong><br><span class="kind">${esc(s.kind)} · ${esc(s.area)}</span></a></li>`,
    )
    .join("\n");
  const body = `<h1>Order from shops near you in ${esc(site.city)}</h1>
<p>Pick a shop, add what you need, pay by UPI, and collect it when it's ready.</p>
<ul class="shops">
${list}
</ul>
<a class="order" href="${esc(site.appUrl)}">Get the Local Shop app</a>`;
  return page({
    site,
    path: "/",
    title: `Local Shop: order from shops near you in ${site.city}`,
    description: `Order groceries, bread and medicines from local shops in ${site.city}. Pay by UPI and collect when it's ready.`,
    image: null,
    jsonLd: { "@context": "https://schema.org", "@type": "WebSite", name: "Local Shop", url: `${site.baseUrl}/` },
    body,
  });
}

/** Every page's address, for search engines. */
export function sitemap(shops, site, today) {
  const urls = [`${site.baseUrl}/`, ...shops.map((s) => shopUrl(site, s))];
  return `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
${urls.map((u) => `  <url><loc>${esc(u)}</loc><lastmod>${today}</lastmod></url>`).join("\n")}
</urlset>
`;
}

export const robots = (site) => `User-agent: *\nAllow: /\n\nSitemap: ${site.baseUrl}/sitemap.xml\n`;

/** A shop is only published with what its page and Google need. */
export function checkShop(shop) {
  const missing = ["id", "name", "area", "kind", "about", "address", "hours"].filter((k) => !shop[k]);
  if (missing.length) throw new Error(`${shop.id ?? "A shop"} has no ${missing.join(", ")}`);
  if (!/^[a-z0-9-]+$/.test(shop.id)) throw new Error(`${shop.id}: a shop's ID becomes its address: a-z, 0-9 and - only`);
  for (const k of ["street", "locality", "region", "postalCode", "country"]) {
    if (!shop.address[k]) throw new Error(`${shop.id}'s address has no ${k}`);
  }
  for (const h of shop.hours) {
    if (!h.days?.length || !h.days.every((d) => DAYS[d])) throw new Error(`${shop.id}: opening days must be Mo to Su`);
    if (!/^\d\d:\d\d$/.test(h.opens) || !/^\d\d:\d\d$/.test(h.closes)) throw new Error(`${shop.id}: hours are HH:MM`);
  }
}

/** Builds the whole site into `out`. Closed shops aren't published. */
export function build({ shopsFile, out, site, today = new Date().toISOString().slice(0, 10) }) {
  const shops = JSON.parse(readFileSync(shopsFile, "utf8")).shops.filter((s) => s.open !== false);
  shops.forEach(checkShop);
  rmSync(out, { recursive: true, force: true });
  mkdirSync(out, { recursive: true });
  const write = (path, text) => {
    mkdirSync(dirname(join(out, path)), { recursive: true });
    writeFileSync(join(out, path), text);
  };
  write("index.html", indexPage(shops, site));
  for (const shop of shops) {
    write(`shops/${shop.id}/index.html`, shopPage(shop, site));
    const card = join(here, "cards", `${shop.id}.jpg`);
    if (!existsSync(card)) throw new Error(`${shop.id} has no preview card: run npm run cards, and commit it`);
    copyFileSync(card, join(out, "shops", shop.id, "card.jpg"));
  }
  write("sitemap.xml", sitemap(shops, site, today));
  write("robots.txt", robots(site));
  copyFileSync(join(here, "public", "favicon.svg"), join(out, "favicon.svg"));
  copyFileSync(join(here, "public", "404.html"), join(out, "404.html"));
  return shops.map((s) => s.id);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const site = JSON.parse(readFileSync(join(here, "site.json"), "utf8"));
  const shopsFile = process.argv[2] ?? join(here, "..", "assets", "seed", "shops.json");
  const built = build({ shopsFile, out: join(here, "dist"), site });
  console.log(`Built ${built.length} shop pages into dist/: ${built.join(", ")}`);
}
