// push.js: who hears about which change, and the sending itself on the
// Firestore emulator with a stand-in for Firebase Cloud Messaging.
import { after, beforeEach, describe, test } from "node:test";
import assert from "node:assert/strict";
import { deleteApp, initializeApp } from "firebase-admin/app";
import { getFirestore } from "firebase-admin/firestore";
import { STATUS } from "../src/orders.js";
import { onOrderChanged, pushFor, sendToUser, shortId } from "../src/push.js";

const app = initializeApp({ projectId: "demo-local-shop" }, "push-test");
const db = getFirestore(app);
after(() => deleteApp(app));

const ID = "kq3Xa7k2q9";
const order = (status, extra = {}) => ({
  shopperUid: "shopper-1",
  shopId: "doon",
  shopName: "Doon Bakery",
  lines: [
    { itemId: "rusk", name: "Rusk", qty: 2, pricePaise: 9000 },
    { itemId: "puff", name: "Veg puff", qty: 3, pricePaise: 2500 },
  ],
  totalPaise: 25500,
  status,
  payment: "paid",
  ...extra,
});
const change = (from, to, extra) => pushFor({ orderId: ID, before: order(from), after: order(to, extra) });

describe("who hears what", () => {
  test("the owner hears of a new paid order, with its number and contents", () => {
    const push = change(STATUS.awaitingPayment, STATUS.placed);
    assert.equal(push.to, "owner");
    assert.equal(push.title, "New order #A7K2Q9: ₹255");
    assert.equal(push.body, "2 × Rusk, 3 × Veg puff");
  });

  test("the shopper hears when it's accepted and when it's ready", () => {
    assert.deepEqual(change(STATUS.placed, STATUS.accepted), {
      to: "shopper",
      title: "Doon Bakery accepted your order",
      body: "We'll tell you when it's ready to collect.",
    });
    const ready = change(STATUS.accepted, STATUS.ready);
    assert.equal(ready.to, "shopper");
    assert.equal(ready.title, "Your order is ready to collect");
  });

  test("a shop's cancel tells the shopper about the refund", () => {
    const push = change(STATUS.placed, STATUS.cancelled, { cancelledBy: "shop" });
    assert.equal(push.to, "shopper");
    assert.equal(push.title, "Doon Bakery cancelled your order");
    assert.match(push.body, /refunded in full/);
  });

  test("a shopper's cancel tells the owner", () => {
    const push = change(STATUS.placed, STATUS.cancelled, { cancelledBy: "shopper" });
    assert.equal(push.to, "owner");
    assert.equal(push.title, "Order #A7K2Q9 was cancelled");
  });

  test("an item that ran out as they paid tells the shopper", () => {
    const push = change(STATUS.awaitingPayment, STATUS.cancelled, { cancelledReason: "out_of_stock" });
    assert.equal(push.to, "shopper");
    assert.match(push.body, /ran out.*refunded in full/);
  });

  test("no push for what the app already showed, or nothing new", () => {
    assert.equal(change(STATUS.awaitingPayment, STATUS.cancelled, { cancelledBy: "shopper", payment: "pending" }), null);
    assert.equal(change(STATUS.awaitingPayment, STATUS.cancelled, { cancelledReason: "payment_unavailable", payment: "pending" }), null);
    assert.equal(change(STATUS.ready, STATUS.collected), null);
    assert.equal(change(STATUS.placed, STATUS.placed, { payment: "refunded" }), null);
    assert.equal(pushFor({ orderId: ID, before: order(STATUS.placed), after: undefined }), null);
  });

  test("short numbers match the apps'", () => {
    assert.equal(shortId("demo-a7k2q9"), "#A7K2Q9");
  });
});

// Cloud Messaging, standing in: records what it sent; some phones are gone
function fakeMessaging(dead = []) {
  const fake = {
    sent: [],
    sendEachForMulticast: async (message) => {
      fake.sent.push(message);
      const responses = message.fids.map((t) =>
        dead.includes(t) ? { success: false, error: { code: "messaging/installation-id-not-registered" } } : { success: true },
      );
      return { successCount: responses.filter((r) => r.success).length, responses };
    },
  };
  return fake;
}

const devices = async (uid) => (await db.collection(`users/${uid}/devices`).get()).docs.map((d) => d.id).sort();

describe("sending", () => {
  beforeEach(async () => {
    const host = process.env.FIRESTORE_EMULATOR_HOST;
    await fetch(`http://${host}/emulator/v1/projects/demo-local-shop/databases/(default)/documents`, { method: "DELETE" });
    await db.doc("shops/doon").set({ name: "Doon Bakery", ownerUid: "owner-doon", open: true });
    await db.doc("users/shopper-1/devices/phone-a").set({ platform: "android" });
    await db.doc("users/shopper-1/devices/phone-old").set({ platform: "android" });
    await db.doc("users/owner-doon/devices/owner-phone").set({ platform: "android" });
  });

  test("goes to every phone of the shopper, and opens the order", async () => {
    const messaging = fakeMessaging();
    const result = await onOrderChanged({ db, messaging, orderId: ID, before: order(STATUS.placed), after: order(STATUS.accepted) });
    assert.deepEqual(result, { to: "shopper", uid: "shopper-1", sent: 2, removed: 0 });
    const [message] = messaging.sent;
    assert.deepEqual(message.fids.sort(), ["phone-a", "phone-old"]);
    assert.deepEqual(message.data, { orderId: ID, shopId: "doon", for: "shopper" });
    assert.equal(message.notification.title, "Doon Bakery accepted your order");
  });

  test("a new order goes to the shop's owner, not the shopper", async () => {
    const messaging = fakeMessaging();
    const result = await onOrderChanged({ db, messaging, orderId: ID, before: order(STATUS.awaitingPayment), after: order(STATUS.placed) });
    assert.equal(result.uid, "owner-doon");
    assert.deepEqual(messaging.sent[0].fids, ["owner-phone"]);
    assert.equal(messaging.sent[0].data.for, "owner");
  });

  test("a phone that's gone is deleted; the others stay", async () => {
    const messaging = fakeMessaging(["phone-old"]);
    const result = await sendToUser({ db, messaging, uid: "shopper-1", push: { title: "t", body: "b" }, data: { orderId: ID } });
    assert.deepEqual(result, { sent: 1, removed: 1 });
    assert.deepEqual(await devices("shopper-1"), ["phone-a"]);
  });

  test("someone with no phones gets nothing, and nothing is sent", async () => {
    const messaging = fakeMessaging();
    const result = await sendToUser({ db, messaging, uid: "nobody", push: { title: "t", body: "b" }, data: { orderId: ID } });
    assert.deepEqual(result, { sent: 0, removed: 0 });
    assert.equal(messaging.sent.length, 0);
  });

  test("a change that needs no push sends none", async () => {
    const messaging = fakeMessaging();
    const result = await onOrderChanged({ db, messaging, orderId: ID, before: order(STATUS.ready), after: order(STATUS.collected) });
    assert.equal(result, null);
    assert.equal(messaging.sent.length, 0);
  });
});
