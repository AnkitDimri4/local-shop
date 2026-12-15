// firestore.rules on the local emulator: each rule, and each thing it must refuse.
// Run with `npm test` here (it starts the emulator, runs these, and stops it).
import { after, before, beforeEach, describe, test } from "node:test";
import { readFileSync } from "node:fs";
import { assertFails, assertSucceeds, initializeTestEnvironment } from "@firebase/rules-unit-testing";
import { deleteDoc, doc, getDoc, setDoc, updateDoc } from "firebase/firestore";

const OWNER = "owner-doon";
const SHOPPER = "shopper-1";
const OTHER = "shopper-2";

let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: "demo-local-shop",
    firestore: { rules: readFileSync(new URL("../firestore.rules", import.meta.url), "utf8"), host: "127.0.0.1", port: 8085 },
  });
});

after(() => env.cleanup());

// Each test starts from the same shop, two items and one order, written past the rules
beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, "shops/doon"), { name: "Doon Bakery", area: "Paltan Bazaar", kind: "Bakery", ownerUid: OWNER, open: true });
    await setDoc(doc(db, "shops/doon/items/bread"), { name: "White bread", category: "Breads", pricePaise: 4000, stock: 5 });
    await setDoc(doc(db, "shops/doon/items/samosa"), { name: "Bun samosa", category: "Savoury", pricePaise: 3000, stock: 0 });
    await setDoc(doc(db, "orders/o1"), { shopperUid: SHOPPER, shopId: "doon", totalPaise: 8000, status: "placed" });
  });
});

const as = (uid) => (uid ? env.authenticatedContext(uid) : env.unauthenticatedContext()).firestore();
const bread = { name: "White bread", category: "Breads", pricePaise: 4000, stock: 5 };

describe("shops", () => {
  test("anyone reads a shop and its catalogue, signed in or not", async () => {
    await assertSucceeds(getDoc(doc(as(null), "shops/doon")));
    await assertSucceeds(getDoc(doc(as(null), "shops/doon/items/bread")));
  });

  test("nobody creates or deletes a shop from the app, not even its owner", async () => {
    await assertFails(setDoc(doc(as(OWNER), "shops/new"), { name: "New", area: "Here", kind: "Bakery", ownerUid: OWNER, open: true }));
    await assertFails(deleteDoc(doc(as(OWNER), "shops/doon")));
  });

  test("the owner changes the name, area and open; nothing else, and nobody else", async () => {
    await assertSucceeds(updateDoc(doc(as(OWNER), "shops/doon"), { open: false, area: "Paltan Bazaar, Dehradun" }));
    await assertFails(updateDoc(doc(as(OWNER), "shops/doon"), { ownerUid: OTHER }));
    await assertFails(updateDoc(doc(as(OWNER), "shops/doon"), { name: "" }));
    await assertFails(updateDoc(doc(as(OWNER), "shops/doon"), { open: "yes" }));
    await assertFails(updateDoc(doc(as(SHOPPER), "shops/doon"), { open: false }));
    await assertFails(updateDoc(doc(as(null), "shops/doon"), { open: false }));
  });
});

describe("catalogue items", () => {
  test("the owner adds, changes and removes items", async () => {
    await assertSucceeds(setDoc(doc(as(OWNER), "shops/doon/items/rusk"), { name: "Rusk", category: "Biscuits", pricePaise: 9000, stock: 3 }));
    await assertSucceeds(updateDoc(doc(as(OWNER), "shops/doon/items/bread"), { stock: 0 }));
    await assertSucceeds(deleteDoc(doc(as(OWNER), "shops/doon/items/bread")));
  });

  test("a shopper, or someone signed out, can't touch the catalogue", async () => {
    await assertFails(updateDoc(doc(as(SHOPPER), "shops/doon/items/bread"), { pricePaise: 100 }));
    await assertFails(setDoc(doc(as(SHOPPER), "shops/doon/items/free"), { ...bread, pricePaise: 1 }));
    await assertFails(deleteDoc(doc(as(null), "shops/doon/items/bread")));
  });

  test("an item must have the right fields: a price in whole paise above zero, stock not below zero", async () => {
    const put = (data) => setDoc(doc(as(OWNER), "shops/doon/items/x"), data);
    await assertFails(put({ ...bread, pricePaise: 0 }));
    await assertFails(put({ ...bread, pricePaise: 40.5 }));
    await assertFails(put({ ...bread, pricePaise: "40" }));
    await assertFails(put({ ...bread, stock: -1 }));
    await assertFails(put({ ...bread, name: "" }));
    await assertFails(put({ ...bread, discount: 10 }));
    const { stock, ...noStock } = bread;
    await assertFails(put(noStock));
  });
});

describe("carts", () => {
  const line = (uid, itemId = "bread") => doc(as(uid), `carts/${uid}/lines/${itemId}`);

  test("a shopper adds, changes, reads and removes their own cart lines", async () => {
    await assertSucceeds(setDoc(line(SHOPPER), { shopId: "doon", qty: 2 }));
    await assertSucceeds(updateDoc(line(SHOPPER), { qty: 5 }));
    await assertSucceeds(getDoc(line(SHOPPER)));
    await assertSucceeds(deleteDoc(line(SHOPPER)));
  });

  test("nobody reads or writes someone else's cart, or a cart while signed out", async () => {
    await env.withSecurityRulesDisabled((ctx) => setDoc(doc(ctx.firestore(), `carts/${SHOPPER}/lines/bread`), { shopId: "doon", qty: 1 }));
    await assertFails(getDoc(doc(as(OTHER), `carts/${SHOPPER}/lines/bread`)));
    await assertFails(setDoc(doc(as(OTHER), `carts/${SHOPPER}/lines/bread`), { shopId: "doon", qty: 1 }));
    await assertFails(deleteDoc(doc(as(OTHER), `carts/${SHOPPER}/lines/bread`)));
    await assertFails(setDoc(doc(as(null), `carts/${SHOPPER}/lines/bread`), { shopId: "doon", qty: 1 }));
  });

  test("a cart line never holds a price: checkout reads it on the server", async () => {
    await assertFails(setDoc(line(SHOPPER), { shopId: "doon", qty: 1, pricePaise: 1 }));
  });

  test("only whole quantities from 1 to 99, and never more than the shop has", async () => {
    await assertFails(setDoc(line(SHOPPER), { shopId: "doon", qty: 0 }));
    await assertFails(setDoc(line(SHOPPER), { shopId: "doon", qty: 1.5 }));
    await assertFails(setDoc(line(SHOPPER), { shopId: "doon", qty: 6 })); // stock is 5
    await assertFails(setDoc(line(SHOPPER, "samosa"), { shopId: "doon", qty: 1 })); // out of stock
  });

  test("only items that exist, in the shop named", async () => {
    await assertFails(setDoc(line(SHOPPER, "cake"), { shopId: "doon", qty: 1 }));
    await assertFails(setDoc(line(SHOPPER), { shopId: "nowhere", qty: 1 }));
  });
});

describe("orders", () => {
  test("its shopper and the shop's owner read an order; nobody else does", async () => {
    await assertSucceeds(getDoc(doc(as(SHOPPER), "orders/o1")));
    await assertSucceeds(getDoc(doc(as(OWNER), "orders/o1")));
    await assertFails(getDoc(doc(as(OTHER), "orders/o1")));
    await assertFails(getDoc(doc(as(null), "orders/o1")));
  });

  test("nobody writes an order from the app: only Cloud Functions do (FIL-151)", async () => {
    await assertFails(setDoc(doc(as(SHOPPER), "orders/o2"), { shopperUid: SHOPPER, shopId: "doon", totalPaise: 1, status: "paid" }));
    await assertFails(updateDoc(doc(as(SHOPPER), "orders/o1"), { status: "paid" }));
    await assertFails(updateDoc(doc(as(OWNER), "orders/o1"), { status: "accepted" }));
    await assertFails(deleteDoc(doc(as(OWNER), "orders/o1")));
  });
});

describe("anything else", () => {
  test("is closed: users and other collections wait for their own rules", async () => {
    await assertFails(setDoc(doc(as(SHOPPER), `users/${SHOPPER}`), { name: "Me" }));
    await assertFails(getDoc(doc(as(SHOPPER), "secrets/x")));
  });
});
