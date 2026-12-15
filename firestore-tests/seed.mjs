// Loads the seed shops (../assets/seed/shops.json) into the local Firestore emulator,
// so the app can run against it. Start the emulator first, from the repo's root:
//   npx --prefix firestore-tests firebase emulators:start --only firestore --project demo-local-shop
// then, in another terminal: npm run seed (here).
import { readFileSync } from "node:fs";
import { initializeTestEnvironment } from "@firebase/rules-unit-testing";
import { doc, setDoc } from "firebase/firestore";

const { shops } = JSON.parse(readFileSync(new URL("../assets/seed/shops.json", import.meta.url), "utf8"));

const env = await initializeTestEnvironment({
  projectId: "demo-local-shop",
  firestore: { host: "127.0.0.1", port: 8085, rules: "rules_version = '2'; service cloud.firestore { match /{d=**} { allow read: if true; } }" },
});

await env.withSecurityRulesDisabled(async (ctx) => {
  const db = ctx.firestore();
  for (const { items, ...shop } of shops) {
    const { id, ...fields } = shop;
    await setDoc(doc(db, `shops/${id}`), fields);
    for (const { id: itemId, ...item } of items) await setDoc(doc(db, `shops/${id}/items/${itemId}`), item);
  }
});

console.log(`Seeded ${shops.length} shops and ${shops.reduce((n, s) => n + s.items.length, 0)} items.`);
await env.cleanup();
