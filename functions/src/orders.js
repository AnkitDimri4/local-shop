// Orders: placing one from the shopper's cart at the catalogue's prices, marking
// it paid (from the app's signature or Razorpay's webhook, once only), and
// moving it on (accepted, ready, collected) or cancelling it with a refund.
// Only these functions write orders: the security rules refuse the app.
import { FieldValue } from "firebase-admin/firestore";
import { paymentSignatureOk, webhookSignatureOk } from "./razorpay.js";

/** A refusal the shopper or owner can act on; `code` is an HttpsError code. */
export class OrderError extends Error {
  constructor(code, message) {
    super(message);
    this.code = code;
  }
}

export const STATUS = {
  awaitingPayment: "awaiting_payment",
  placed: "placed",
  accepted: "accepted",
  ready: "ready",
  collected: "collected",
  cancelled: "cancelled",
};

const MAX_LINES = 50;
const MAX_TOTAL_PAISE = 5_000_000; // ₹50,000: more than any order from a local shop

/**
 * Places an order from `uid`'s cart: one shop, open, every item there and in
 * stock, priced from the catalogue now. Creates the Razorpay order for the total
 * and returns what the app needs to open Razorpay's checkout.
 */
export async function placeOrder({ db, razorpay, uid }) {
  if (!uid) throw new OrderError("unauthenticated", "Sign in to place an order.");
  const cart = await db.collection(`carts/${uid}/lines`).get();
  if (cart.empty) throw new OrderError("failed-precondition", "Your cart is empty.");
  if (cart.size > MAX_LINES) throw new OrderError("invalid-argument", "That’s too many items for one order.");

  const shopIds = new Set(cart.docs.map((d) => d.get("shopId")));
  if (shopIds.size !== 1) throw new OrderError("failed-precondition", "An order comes from one shop at a time.");
  const [shopId] = shopIds;
  const shop = await db.doc(`shops/${shopId}`).get();
  if (!shop.exists) throw new OrderError("not-found", "That shop isn’t on Local Shop any more.");
  if (shop.get("open") === false) throw new OrderError("failed-precondition", `${shop.get("name")} isn’t taking orders right now.`);

  const items = await db.getAll(...cart.docs.map((d) => db.doc(`shops/${shopId}/items/${d.id}`)));
  const lines = [];
  let totalPaise = 0;
  cart.docs.forEach((line, i) => {
    const item = items[i];
    const qty = line.get("qty");
    if (!item.exists) throw new OrderError("failed-precondition", "Something in your cart is no longer sold. Remove it and try again.");
    if (!Number.isInteger(qty) || qty < 1) throw new OrderError("invalid-argument", "Your cart has a quantity that isn’t right.");
    if (item.get("stock") < qty) throw new OrderError("failed-precondition", `${shop.get("name")} has only ${item.get("stock")} of ${item.get("name")}.`);
    const pricePaise = item.get("pricePaise");
    lines.push({ itemId: line.id, name: item.get("name"), qty, pricePaise });
    totalPaise += pricePaise * qty;
  });
  if (totalPaise < 100) throw new OrderError("failed-precondition", "An order needs to be at least ₹1.");
  if (totalPaise > MAX_TOTAL_PAISE) throw new OrderError("failed-precondition", "That’s more than one order can be.");

  const order = db.collection("orders").doc();
  await order.set({
    shopperUid: uid,
    shopId,
    shopName: shop.get("name"),
    lines,
    totalPaise,
    status: STATUS.awaitingPayment,
    payment: "pending",
    createdAt: FieldValue.serverTimestamp(),
  });
  let rz;
  try {
    rz = await razorpay.createOrder({ amount: totalPaise, receipt: order.id, notes: { orderId: order.id } });
  } catch (err) {
    await order.update({ status: STATUS.cancelled, cancelledReason: "payment_unavailable" });
    console.error("Razorpay order failed:", err.message);
    throw new OrderError("unavailable", "Payments aren’t working just now. Please try again in a few minutes.");
  }
  await order.update({ razorpayOrderId: rz.id });
  return { orderId: order.id, razorpayOrderId: rz.id, amountPaise: totalPaise, keyId: razorpay.keyId, shopName: shop.get("name") };
}

/**
 * Marks the order with Razorpay order `razorpayOrderId` paid, once: a second call
 * (the app and the webhook both report it) changes nothing. Takes the stock; if
 * an item ran out meanwhile, cancels it and refunds the whole payment.
 */
export async function markPaid({ db, razorpay, razorpayOrderId, paymentId, amountPaise }) {
  const found = await db.collection("orders").where("razorpayOrderId", "==", razorpayOrderId).limit(1).get();
  if (found.empty) throw new OrderError("not-found", "No order for that payment.");
  const ref = found.docs[0].ref;

  const outcome = await db.runTransaction(async (tx) => {
    const order = await tx.get(ref);
    if (order.get("payment") !== "pending") return { already: true };
    if (amountPaise !== undefined && amountPaise !== order.get("totalPaise")) {
      throw new OrderError("failed-precondition", "The amount paid doesn’t match the order.");
    }
    if (order.get("status") === STATUS.cancelled) {
      // Cancelled while it waited for the payment: keep it cancelled, give the money back
      tx.update(ref, { payment: "paid", paymentId, paidAt: FieldValue.serverTimestamp() });
      return { refund: true };
    }
    const lines = order.get("lines");
    const itemRefs = lines.map((l) => db.doc(`shops/${order.get("shopId")}/items/${l.itemId}`));
    const items = await Promise.all(itemRefs.map((r) => tx.get(r)));
    const short = lines.filter((l, i) => !items[i].exists || items[i].get("stock") < l.qty);
    if (short.length > 0) {
      tx.update(ref, { payment: "paid", paymentId, status: STATUS.cancelled, cancelledReason: "out_of_stock", paidAt: FieldValue.serverTimestamp() });
      return { refund: true };
    }
    lines.forEach((l, i) => tx.update(itemRefs[i], { stock: FieldValue.increment(-l.qty) }));
    tx.update(ref, { payment: "paid", paymentId, status: STATUS.placed, paidAt: FieldValue.serverTimestamp() });
    for (const l of lines) tx.delete(db.doc(`carts/${order.get("shopperUid")}/lines/${l.itemId}`));
    return { placed: true };
  });

  if (outcome.refund) await refundOrder({ razorpay, ref, paymentId });
  return { orderId: ref.id, ...outcome };
}

async function refundOrder({ razorpay, ref, paymentId }) {
  try {
    const refund = await razorpay.refund(paymentId);
    await ref.update({ payment: "refunded", refundId: refund.id, refundedAt: FieldValue.serverTimestamp() });
  } catch (err) {
    // The money is still owed: flag it for the owner and me, and keep the order cancelled
    console.error(`Refund failed for order ${ref.id}:`, err.message);
    await ref.update({ payment: "refund_failed" });
  }
}

/** The app reports a payment: its signature must match this shopper's order. */
export async function confirmPayment({ db, razorpay, keySecret, uid, orderId, paymentId, signature }) {
  if (!uid) throw new OrderError("unauthenticated", "Sign in first.");
  if (typeof orderId !== "string" || typeof paymentId !== "string" || typeof signature !== "string") {
    throw new OrderError("invalid-argument", "That payment report is missing something.");
  }
  const order = await db.doc(`orders/${orderId}`).get();
  if (!order.exists || order.get("shopperUid") !== uid) throw new OrderError("not-found", "No such order.");
  const razorpayOrderId = order.get("razorpayOrderId");
  if (!paymentSignatureOk({ razorpayOrderId, paymentId, signature, keySecret })) {
    throw new OrderError("permission-denied", "That payment couldn’t be confirmed.");
  }
  return markPaid({ db, razorpay, razorpayOrderId, paymentId });
}

/**
 * Razorpay's webhook. Answers 400 to a bad signature (Razorpay stops retrying a
 * 4xx only after a while, which is fine for a forgery) and 200 to everything
 * genuine, including events we don't act on and repeats.
 */
export async function handleWebhook({ db, razorpay, webhookSecret, rawBody, signature }) {
  if (!webhookSignatureOk({ rawBody, signature, webhookSecret })) return { status: 400, body: "bad signature" };
  let event;
  try {
    event = JSON.parse(rawBody);
  } catch {
    return { status: 400, body: "not JSON" };
  }
  if (event.event !== "payment.captured") return { status: 200, body: "ignored" };
  const payment = event.payload?.payment?.entity;
  if (!payment?.order_id || !payment?.id) return { status: 400, body: "no payment" };
  try {
    await markPaid({ db, razorpay, razorpayOrderId: payment.order_id, paymentId: payment.id, amountPaise: payment.amount });
    return { status: 200, body: "ok" };
  } catch (err) {
    if (err instanceof OrderError) {
      console.error(`Webhook for ${payment.order_id}:`, err.message);
      return { status: 200, body: err.code }; // nothing to retry: it won't change
    }
    throw err; // a 500, so Razorpay tries again
  }
}

// Who may move an order from which status to which. Owners run the order;
// shoppers can only cancel before the shop has accepted it.
const OWNER_MOVES = {
  [STATUS.placed]: [STATUS.accepted, STATUS.cancelled],
  [STATUS.accepted]: [STATUS.ready, STATUS.cancelled],
  [STATUS.ready]: [STATUS.collected],
};
const SHOPPER_MOVES = {
  [STATUS.awaitingPayment]: [STATUS.cancelled],
  [STATUS.placed]: [STATUS.cancelled],
};

/** Moves an order on, or cancels it (refunding a paid one in full). */
export async function changeStatus({ db, razorpay, uid, orderId, to }) {
  if (!uid) throw new OrderError("unauthenticated", "Sign in first.");
  const ref = db.doc(`orders/${typeof orderId === "string" ? orderId : "-"}`);
  const order = await ref.get();
  if (!order.exists) throw new OrderError("not-found", "No such order.");
  const shop = await db.doc(`shops/${order.get("shopId")}`).get();
  const isOwner = shop.exists && shop.get("ownerUid") === uid;
  const isShopper = order.get("shopperUid") === uid;
  if (!isOwner && !isShopper) throw new OrderError("not-found", "No such order.");

  const from = order.get("status");
  const allowed = [...(isOwner ? OWNER_MOVES[from] ?? [] : []), ...(isShopper ? SHOPPER_MOVES[from] ?? [] : [])];
  if (!allowed.includes(to)) throw new OrderError("failed-precondition", `An order that is ${from.replace("_", " ")} can’t become ${to}.`);

  await ref.update({ status: to, [`${to}At`]: FieldValue.serverTimestamp(), ...(to === STATUS.cancelled && { cancelledBy: isOwner ? "shop" : "shopper" }) });
  if (to === STATUS.cancelled && order.get("payment") === "paid") {
    await refundOrder({ razorpay, ref, paymentId: order.get("paymentId") });
  }
  return { orderId: ref.id, status: to };
}
