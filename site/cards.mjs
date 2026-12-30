// Draws each shop's preview card (1200 × 630), the picture shown when its page
// is shared on WhatsApp or social media, into cards/{id}.jpg. Run it after
// adding a shop or changing a name, and commit the pictures: the build only
// copies them, so it needs no browser. Uses Playwright's Chromium:
//   npm i -g playwright && npx playwright install chromium   (once)
//   node cards.mjs
import { createRequire } from "node:module";
import { mkdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { esc } from "./build.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const require = createRequire(import.meta.url);
const { chromium } = require("playwright");

const card = (shop, city) => `<!doctype html><html><head><meta charset="utf-8"><style>
body{margin:0;width:1200px;height:630px;display:flex;flex-direction:column;justify-content:space-between;
  padding:72px 80px;box-sizing:border-box;font-family:system-ui,"Noto Sans",sans-serif;
  background:linear-gradient(135deg,#08705f,#0b8a76 60%,#16a389);color:#fff}
.brand{font-size:34px;font-weight:700;opacity:.9}
h1{font-size:92px;line-height:1.05;margin:0 0 18px}
p{font-size:40px;margin:0;opacity:.92}
.cta{font-size:34px;font-weight:650;background:#fff;color:#08705f;border-radius:999px;padding:18px 34px;align-self:flex-start}
</style></head><body>
<div class="brand">Local Shop</div>
<div><h1>${esc(shop.name)}</h1><p>${esc(shop.kind)} · ${esc(shop.area)}, ${esc(city)}</p></div>
<div class="cta">Order online, pay by UPI, collect</div>
</body></html>`;

const site = JSON.parse(readFileSync(join(here, "site.json"), "utf8"));
const { shops } = JSON.parse(readFileSync(join(here, "..", "assets", "seed", "shops.json"), "utf8"));
mkdirSync(join(here, "cards"), { recursive: true });
const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 1200, height: 630 }, deviceScaleFactor: 1 });
for (const shop of shops) {
  await page.setContent(card(shop, site.city));
  await page.screenshot({ path: join(here, "cards", `${shop.id}.jpg`), type: "jpeg", quality: 82 });
  console.log(`cards/${shop.id}.jpg`);
}
await browser.close();
