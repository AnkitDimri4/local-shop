// orders.js on the Firestore emulator, with a stand-in for Razorpay that records
// what it was asked. Run with `npm test` here (it starts and stops the emulator).
import { after, beforeEach, describe, test } from "node:test";
import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { deleteApp, initializeApp } from "firebase-admin/app";
import { getFirestore } from "firebase-admin/firestore";
import { STATUS, changeStatus, confirmPayment, handleWebhook, markPaid, placeOrder } from "../src/orders.js";
import { makeRazorpay, paymentSignatureOk, webhookSignatureOk } from "../src/razorpay.js";

const app = initializeApp({ projectId: "demo-local-shop" }, "orders-test");
const db = getFirestore(app);
after(() => deleteApp(app));

const KEY_SECRET = "test-key-secret";
const WEBHOOK_SECRET = "test-webhook-secret";
const SHOPPER = "shopper-1";
const OWNER = "owner-doon";

const sign = (secret, text) => createHmac("sha256", secret).update(text).digest("hex");

// Razorpay, standing in: numbered orders and refunds, and a switch to fail
function fakeRazorpay() {
  const fake = {
    keyId: "rzp_test_x",
    orders: [],
    refunds: [],
    down: false,
    createOrder: async (order) => {
      if (fake.down) throw new Error("Razorpay is down");
      fake.orders.push(order);
      return { id: `order_${fake.orders.length}` };
    },
    refund: async (paymentId) => {
      fake.refunds.push(paymentId);
      return { id: `rfnd_${fake.refunds.length}` };
    },
  };
  return fake;
}

let razorpay;

beforeEach(async () => {
  razorpay = fakeRazorpay();
  const host = process.env.FIRESTORE_EMULATOR_HOST;
  await fetch(`http://${host}/emulator/v1/projects/demo-local-shop/databases/(default)/documents`, { method: "DELETE" });
  const batch = db.batch();
  batch.set(db.doc("shops/doon"), { name: "Doon Bakery", area: "Paltan Bazaar", kind: "Bakery", ownerUid: OWNER, open: true });
  batch.set(db.doc("shops/doon/items/bread"), { name: "White bread", category: "Breads", pricePaise: 4000, stock: 5 });
  batch.set(db.doc("shops/doon/items/puff"), { name: "Veg puff", category: "Savoury", pricePaise: 2500, stock: 10 });
  batch.set(db.doc("shops/sharma"), { name: "Sharma General Store", area: "Rajpur Road", ownerUid: "owner-sharma", open: true });
  batch.set(db.doc("shops/sharma/items/sugar"), { name: "Sugar, 1 kg", category: "Staples", pricePaise: 4800, stock: 30 });
  await batch.commit();
});

const cart = async (lines, uid = SHOPPER) => {
  for (const [itemId, shopId, qty] of lines) await db.doc(`carts/${uid}/lines/${itemId}`).set({ shopId, qty });
};
const order = async (id) => (await db.doc(`orders/${id}`).get()).data();
const stock = async (shop, item) => (await db.doc(`shops/${shop}/items/${item}`).get()).get("stock");

/** Places an order of 2 bread and 1 puff (₹105), and returns it. */
const placed = async () => {
  await cart([["bread", "doon", 2], ["puff", "doon", 1]]);
  return placeOrder({ db, razorpay, uid: SHOPPER });
};

describe("placing an order", () => {
  test("prices it from the catalogue, not the cart, and creates a Razorpay order for the total", async () => {
    const result = await placed();
    assert.equal(result.amountPaise, 10500);
    assert.equal(result.razorpayOrderId, "order_1");
    assert.equal(result.keyId, "rzp_test_x");
    assert.deepEqual(razorpay.orders, [{ amount: 10500, receipt: result.orderId, notes: { orderId: result.orderId } }]);

    const saved = await order(result.orderId);
    assert.equal(saved.status, STATUS.awaitingPayment);
    assert.equal(saved.payment, "pending");
    assert.equal(saved.shopperUid, SHOPPER);
    assert.equal(saved.totalPaise, 10500);
    assert.deepEqual(saved.lines.map((l) => [l.itemId, l.qty, l.pricePaise]), [["bread", 2, 4000], ["puff", 1, 2500]]);
  });

  test("refuses: signed out, an empty cart, two shops, a closed shop, too few in stock, an item gone", async () => {
    const refuses = (code) => (err) => err.code === code;
    await assert.rejects(placeOrder({ db, razorpay, uid: null }), refuses("unauthenticated"));
    await assert.rejects(placeOrder({ db, razorpay, uid: SHOPPER }), refuses("failed-precondition"));

    await cart([["bread", "doon", 1], ["sugar", "sharma", 1]]);
    await assert.rejects(placeOrder({ db, razorpay, uid: SHOPPER }), /one shop/);
    await db.doc(`carts/${SHOPPER}/lines/sugar`).delete();

    await db.doc("shops/doon").update({ open: false });
    await assert.rejects(placeOrder({ db, razorpay, uid: SHOPPER }), /isn’t taking orders/);
    await db.doc("shops/doon").update({ open: true });

    await db.doc(`carts/${SHOPPER}/lines/bread`).set({ shopId: "doon", qty: 6 });
    await assert.rejects(placeOrder({ db, razorpay, uid: SHOPPER }), /has only 5 of White bread/);

    await db.doc(`carts/${SHOPPER}/lines/cake`).set({ shopId: "doon", qty: 1 });
    await db.doc(`carts/${SHOPPER}/lines/bread`).set({ shopId: "doon", qty: 1 });
    await assert.rejects(placeOrder({ db, razorpay, uid: SHOPPER }), /no longer sold/);
    assert.equal(razorpay.orders.length, 0, "no Razorpay order for a refused one");
  });

  test("if Razorpay is down, the order is cancelled and the shopper told to try again", async () => {
    razorpay.down = true;
    await cart([["bread", "doon", 1]]);
    await assert.rejects(placeOrder({ db, razorpay, uid: SHOPPER }), /Payments aren’t working/);
    const orders = await db.collection("orders").get();
    assert.equal(orders.docs[0].get("status"), STATUS.cancelled);
  });
});

describe("paying", () => {
  test("a good signature from the app marks it paid, takes the stock, and empties the cart", async () => {
    const { orderId, razorpayOrderId } = await placed();
    const signature = sign(KEY_SECRET, `${razorpayOrderId}|pay_1`);
    const result = await confirmPayment({ db, razorpay, keySecret: KEY_SECRET, uid: SHOPPER, orderId, paymentId: "pay_1", signature });
    assert.equal(result.placed, true);

    const saved = await order(orderId);
    assert.equal(saved.payment, "paid");
    assert.equal(saved.status, STATUS.placed);
    assert.equal(saved.paymentId, "pay_1");
    assert.equal(await stock("doon", "bread"), 3);
    assert.equal(await stock("doon", "puff"), 9);
    assert.equal((await db.collection(`carts/${SHOPPER}/lines`).get()).size, 0);
  });

  test("a wrong signature, or someone else's order, is refused and changes nothing", async () => {
    const { orderId, razorpayOrderId } = await placed();
    await assert.rejects(
      confirmPayment({ db, razorpay, keySecret: KEY_SECRET, uid: SHOPPER, orderId, paymentId: "pay_1", signature: "0".repeat(64) }),
      (err) => err.code === "permission-denied",
    );
    const signedForAnother = sign(KEY_SECRET, `${razorpayOrderId}|pay_1`);
    await assert.rejects(
      confirmPayment({ db, razorpay, keySecret: KEY_SECRET, uid: "shopper-2", orderId, paymentId: "pay_1", signature: signedForAnother }),
      (err) => err.code === "not-found",
    );
    assert.equal((await order(orderId)).payment, "pending");
    assert.equal(await stock("doon", "bread"), 5);
  });

  test("the app's report and the webhook both arriving count once: the stock is taken once", async () => {
    const { razorpayOrderId } = await placed();
    await markPaid({ db, razorpay, razorpayOrderId, paymentId: "pay_1", amountPaise: 10500 });
    const again = await markPaid({ db, razorpay, razorpayOrderId, paymentId: "pay_1", amountPaise: 10500 });
    assert.equal(again.already, true);
    assert.equal(await stock("doon", "bread"), 3);
  });

  test("an amount that isn't the order's total is refused", async () => {
    const { orderId, razorpayOrderId } = await placed();
    await assert.rejects(markPaid({ db, razorpay, razorpayOrderId, paymentId: "pay_1", amountPaise: 100 }), /doesn’t match/);
    assert.equal((await order(orderId)).payment, "pending");
  });

  test("if an item ran out while they paid, the order is cancelled and refunded in full", async () => {
    const { orderId, razorpayOrderId } = await placed();
    await db.doc("shops/doon/items/bread").update({ stock: 1 });
    const result = await markPaid({ db, razorpay, razorpayOrderId, paymentId: "pay_1", amountPaise: 10500 });
    assert.equal(result.refund, true);
    const saved = await order(orderId);
    assert.equal(saved.status, STATUS.cancelled);
    assert.equal(saved.cancelledReason, "out_of_stock");
    assert.equal(saved.payment, "refunded");
    assert.deepEqual(razorpay.refunds, ["pay_1"]);
    assert.equal(await stock("doon", "bread"), 1, "no stock taken");
  });

  test("a payment for an order the shopper had cancelled is refunded, and the order stays cancelled", async () => {
    const { orderId, razorpayOrderId } = await placed();
    await changeStatus({ db, razorpay, uid: SHOPPER, orderId, to: STATUS.cancelled });
    await markPaid({ db, razorpay, razorpayOrderId, paymentId: "pay_1", amountPaise: 10500 });
    const saved = await order(orderId);
    assert.equal(saved.status, STATUS.cancelled);
    assert.equal(saved.payment, "refunded");
    assert.equal(await stock("doon", "bread"), 5);
  });
});

describe("Razorpay's webhook", () => {
  const event = (razorpayOrderId, amount = 10500, kind = "payment.captured") =>
    JSON.stringify({ event: kind, payload: { payment: { entity: { id: "pay_9", order_id: razorpayOrderId, amount, status: "captured" } } } });

  test("a signed payment.captured marks the order paid", async () => {
    const { orderId, razorpayOrderId } = await placed();
    const rawBody = event(razorpayOrderId);
    const answer = await handleWebhook({ db, razorpay, webhookSecret: WEBHOOK_SECRET, rawBody, signature: sign(WEBHOOK_SECRET, rawBody) });
    assert.equal(answer.status, 200);
    assert.equal((await order(orderId)).status, STATUS.placed);
  });

  test("a forged or missing signature gets a 400 and changes nothing", async () => {
    const { orderId, razorpayOrderId } = await placed();
    const rawBody = event(razorpayOrderId);
    for (const signature of [undefined, "", sign("wrong-secret", rawBody), sign(WEBHOOK_SECRET, rawBody + " ")]) {
      const answer = await handleWebhook({ db, razorpay, webhookSecret: WEBHOOK_SECRET, rawBody, signature });
      assert.equal(answer.status, 400);
    }
    assert.equal((await order(orderId)).payment, "pending");
  });

  test("other events, and a wrong amount, are answered 200 and ignored (nothing to retry)", async () => {
    const { orderId, razorpayOrderId } = await placed();
    for (const rawBody of [event(razorpayOrderId, 10500, "payment.failed"), event(razorpayOrderId, 1)]) {
      const answer = await handleWebhook({ db, razorpay, webhookSecret: WEBHOOK_SECRET, rawBody, signature: sign(WEBHOOK_SECRET, rawBody) });
      assert.equal(answer.status, 200);
    }
    assert.equal((await order(orderId)).payment, "pending");
  });
});

describe("order status", () => {
  const paidOrder = async () => {
    const { orderId, razorpayOrderId } = await placed();
    await markPaid({ db, razorpay, razorpayOrderId, paymentId: "pay_1", amountPaise: 10500 });
    return orderId;
  };

  test("the shop's owner moves it on: accepted, ready, collected", async () => {
    const orderId = await paidOrder();
    for (const to of [STATUS.accepted, STATUS.ready, STATUS.collected]) {
      await changeStatus({ db, razorpay, uid: OWNER, orderId, to });
      assert.equal((await order(orderId)).status, to);
    }
  });

  test("no skipping steps, no going back, and the shopper can't move it on", async () => {
    const orderId = await paidOrder();
    await assert.rejects(changeStatus({ db, razorpay, uid: OWNER, orderId, to: STATUS.collected }), /can’t become/);
    await assert.rejects(changeStatus({ db, razorpay, uid: SHOPPER, orderId, to: STATUS.accepted }), /can’t become/);
    await changeStatus({ db, razorpay, uid: OWNER, orderId, to: STATUS.accepted });
    await assert.rejects(changeStatus({ db, razorpay, uid: OWNER, orderId, to: STATUS.placed }), /can’t become/);
  });

  test("anyone else is told there's no such order", async () => {
    const orderId = await paidOrder();
    await assert.rejects(changeStatus({ db, razorpay, uid: "owner-sharma", orderId, to: STATUS.accepted }), (err) => err.code === "not-found");
    await assert.rejects(changeStatus({ db, razorpay, uid: null, orderId, to: STATUS.cancelled }), (err) => err.code === "unauthenticated");
  });

  test("the shopper can cancel until the shop accepts it, and a paid order is refunded", async () => {
    const orderId = await paidOrder();
    await changeStatus({ db, razorpay, uid: SHOPPER, orderId, to: STATUS.cancelled });
    const saved = await order(orderId);
    assert.equal(saved.status, STATUS.cancelled);
    assert.equal(saved.cancelledBy, "shopper");
    assert.equal(saved.payment, "refunded");
    assert.deepEqual(razorpay.refunds, ["pay_1"]);

    const second = await paidOrder();
    await changeStatus({ db, razorpay, uid: OWNER, orderId: second, to: STATUS.accepted });
    await assert.rejects(changeStatus({ db, razorpay, uid: SHOPPER, orderId: second, to: STATUS.cancelled }), /can’t become/);
  });

  test("the shop can cancel an accepted order, refunding it", async () => {
    const orderId = await paidOrder();
    await changeStatus({ db, razorpay, uid: OWNER, orderId, to: STATUS.accepted });
    await changeStatus({ db, razorpay, uid: OWNER, orderId, to: STATUS.cancelled });
    const saved = await order(orderId);
    assert.equal(saved.cancelledBy, "shop");
    assert.equal(saved.payment, "refunded");
  });
});

describe("Razorpay itself", () => {
  test("creates an order with the key's basic auth, in rupees, and refunds by payment", async () => {
    const calls = [];
    const fetchImpl = async (url, init) => {
      calls.push({ url, auth: init.headers.Authorization, body: JSON.parse(init.body) });
      return { ok: true, json: async () => ({ id: "order_x" }) };
    };
    const rz = makeRazorpay({ keyId: "rzp_test_id", keySecret: "s3cret", fetchImpl });
    await rz.createOrder({ amount: 10500, receipt: "o1" });
    await rz.refund("pay_1");
    assert.equal(calls[0].url, "https://api.razorpay.com/v1/orders");
    assert.equal(calls[0].auth, `Basic ${Buffer.from("rzp_test_id:s3cret").toString("base64")}`);
    assert.deepEqual(calls[0].body, { amount: 10500, currency: "INR", receipt: "o1" });
    assert.equal(calls[1].url, "https://api.razorpay.com/v1/payments/pay_1/refund");
  });

  test("an error from Razorpay is thrown with its reason", async () => {
    const fetchImpl = async () => ({ ok: false, status: 400, json: async () => ({ error: { description: "amount too low" } }) });
    const rz = makeRazorpay({ keyId: "k", keySecret: "s", fetchImpl });
    await assert.rejects(rz.createOrder({ amount: 1, receipt: "o" }), /400: amount too low/);
  });

  test("signatures: only the exact HMAC passes, and never without a secret", () => {
    const good = sign(KEY_SECRET, "order_1|pay_1");
    assert.equal(paymentSignatureOk({ razorpayOrderId: "order_1", paymentId: "pay_1", signature: good, keySecret: KEY_SECRET }), true);
    assert.equal(paymentSignatureOk({ razorpayOrderId: "order_1", paymentId: "pay_2", signature: good, keySecret: KEY_SECRET }), false);
    assert.equal(paymentSignatureOk({ razorpayOrderId: "order_1", paymentId: "pay_1", signature: good, keySecret: "" }), false);
    assert.equal(webhookSignatureOk({ rawBody: "{}", signature: sign("w", "{}"), webhookSecret: "w" }), true);
    assert.equal(webhookSignatureOk({ rawBody: "{}", signature: 42, webhookSecret: "w" }), false);
  });
});
