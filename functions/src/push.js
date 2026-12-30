// Push notifications when an order changes. The shopper hears when the shop
// accepts their order, has it ready, or cancels it; the shop's owner hears when
// a paid order arrives, or when the shopper cancels one. Each phone that allowed
// notifications is kept at users/{uid}/devices/{fid}, by its Firebase
// Installation ID; IDs that Firebase says are gone are deleted as they're found.
import { STATUS } from "./orders.js";

/** An order's short reference, as the apps show it: #A7K2Q9. */
export const shortId = (id) => `#${id.slice(-6).toUpperCase()}`;

const rupees = (paise) => {
  const whole = Math.floor(paise / 100);
  const rest = paise % 100;
  const grouped = whole.toLocaleString("en-IN");
  return `₹${grouped}${rest ? `.${String(rest).padStart(2, "0")}` : ""}`;
};

/**
 * What to send, if anything, when order `orderId` changes from `before` to
 * `after`: `{ to: "shopper" | "owner", title, body }`, or null.
 */
export function pushFor({ orderId, before, after }) {
  const from = before?.status;
  const to = after?.status;
  if (!after || from === to) return null;
  const shop = after.shopName || "The shop";
  const refunded = after.payment === "paid" || after.payment === "refunded" ? " Your payment is refunded in full." : "";

  switch (to) {
    case STATUS.placed: {
      const lines = (after.lines ?? []).map((l) => `${l.qty} × ${l.name}`).join(", ");
      return { to: "owner", title: `New order ${shortId(orderId)}: ${rupees(after.totalPaise ?? 0)}`, body: lines || "Open it to see what's in it." };
    }
    case STATUS.accepted:
      return { to: "shopper", title: `${shop} accepted your order`, body: "We'll tell you when it's ready to collect." };
    case STATUS.ready:
      return { to: "shopper", title: "Your order is ready to collect", body: `${shop} has it waiting for you.` };
    case STATUS.cancelled:
      // Still waiting for payment, only the shopper knew of it, and the app
      // told them: no push. Unless it ran out as they paid.
      if (from === STATUS.awaitingPayment && after.cancelledReason !== "out_of_stock") return null;
      if (after.cancelledBy === "shopper") {
        return { to: "owner", title: `Order ${shortId(orderId)} was cancelled`, body: "The shopper cancelled it. Their payment is refunded." };
      }
      if (after.cancelledReason === "out_of_stock") {
        return { to: "shopper", title: "Your order couldn't be placed", body: `Something ran out at ${shop} as you paid.${refunded}` };
      }
      return { to: "shopper", title: `${shop} cancelled your order`, body: `Sorry, they can't make it this time.${refunded}` };
    default:
      return null;
  }
}

// Firebase's answers that mean a phone's ID will never work again
const DEAD = new Set(["messaging/installation-id-not-registered", "messaging/registration-token-not-registered", "messaging/invalid-argument"]);

/** Sends `push` to every phone of `uid`; deletes the IDs that are gone. */
export async function sendToUser({ db, messaging, uid, push, data }) {
  const devices = await db.collection(`users/${uid}/devices`).get();
  if (devices.empty) return { sent: 0, removed: 0 };
  const answer = await messaging.sendEachForMulticast({
    fids: devices.docs.map((d) => d.id),
    notification: { title: push.title, body: push.body },
    data,
    android: { priority: "high", notification: { tag: data.orderId } },
    apns: { payload: { aps: { sound: "default" } } },
  });
  const dead = answer.responses.map((r, i) => (!r.success && DEAD.has(r.error?.code) ? devices.docs[i].ref : null)).filter(Boolean);
  await Promise.all(dead.map((ref) => ref.delete()));
  return { sent: answer.successCount, removed: dead.length };
}

/** An order changed: tell whoever should hear about it. */
export async function onOrderChanged({ db, messaging, orderId, before, after }) {
  const push = pushFor({ orderId, before, after });
  if (!push) return null;
  let uid = after.shopperUid;
  if (push.to === "owner") {
    const shop = await db.doc(`shops/${after.shopId}`).get();
    uid = shop.exists ? shop.get("ownerUid") : null;
  }
  if (!uid) return null;
  // The app opens the order from these; all values must be strings
  const data = { orderId, shopId: String(after.shopId ?? ""), for: push.to };
  return { to: push.to, uid, ...(await sendToUser({ db, messaging, uid, push, data })) };
}
