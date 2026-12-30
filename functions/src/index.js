// The Cloud Functions the app calls, Razorpay's webhook, and the push sent when
// an order changes. The logic is in orders.js and push.js, which tests run
// against the Firestore emulator; this only wires it to Firebase.
// Region: Mumbai. Secrets live in Firebase's secret manager:
//   firebase functions:secrets:set RAZORPAY_KEY_ID (and _KEY_SECRET, _WEBHOOK_SECRET)
import { initializeApp } from "firebase-admin/app";
import { getFirestore } from "firebase-admin/firestore";
import { getMessaging } from "firebase-admin/messaging";
import { onDocumentUpdated } from "firebase-functions/firestore";
import { HttpsError, onCall, onRequest } from "firebase-functions/https";
import { defineSecret } from "firebase-functions/params";
import { OrderError, changeStatus, confirmPayment, handleWebhook, placeOrder } from "./orders.js";
import { onOrderChanged } from "./push.js";
import { makeRazorpay } from "./razorpay.js";

initializeApp();
const db = getFirestore();

const KEY_ID = defineSecret("RAZORPAY_KEY_ID");
const KEY_SECRET = defineSecret("RAZORPAY_KEY_SECRET");
const WEBHOOK_SECRET = defineSecret("RAZORPAY_WEBHOOK_SECRET");
const SECRETS = [KEY_ID, KEY_SECRET];
const options = { region: "asia-south1", secrets: SECRETS, maxInstances: 5 };

const razorpay = () => makeRazorpay({ keyId: KEY_ID.value(), keySecret: KEY_SECRET.value() });

// An OrderError becomes the app's message; anything else stays a plain "internal"
const asHttps = async (work) => {
  try {
    return await work();
  } catch (err) {
    if (err instanceof OrderError) throw new HttpsError(err.code, err.message);
    console.error(err);
    throw new HttpsError("internal", "Something went wrong. Please try again.");
  }
};

/** Places an order from the caller's cart and creates its Razorpay order. */
export const createOrder = onCall(options, (req) =>
  asHttps(() => placeOrder({ db, razorpay: razorpay(), uid: req.auth?.uid })),
);

/** The app reports a payment, with Razorpay's signature. */
export const verifyPayment = onCall(options, (req) =>
  asHttps(() =>
    confirmPayment({
      db,
      razorpay: razorpay(),
      keySecret: KEY_SECRET.value(),
      uid: req.auth?.uid,
      orderId: req.data?.orderId,
      paymentId: req.data?.paymentId,
      signature: req.data?.signature,
    }),
  ),
);

/** A shop's owner moves an order on; either side cancels when it may. */
export const updateOrderStatus = onCall(options, (req) =>
  asHttps(() => changeStatus({ db, razorpay: razorpay(), uid: req.auth?.uid, orderId: req.data?.orderId, to: req.data?.status })),
);

/** Razorpay's webhook: payment.captured, signed with the webhook's secret. */
export const razorpayWebhook = onRequest({ ...options, secrets: [...SECRETS, WEBHOOK_SECRET] }, async (req, res) => {
  if (req.method !== "POST") {
    res.status(405).send("POST only");
    return;
  }
  const answer = await handleWebhook({
    db,
    razorpay: razorpay(),
    webhookSecret: WEBHOOK_SECRET.value(),
    rawBody: req.rawBody?.toString("utf8") ?? "",
    signature: req.get("x-razorpay-signature"),
  });
  res.status(answer.status).send(answer.body);
});

/** An order changed: a push to the shopper or the shop's owner (push.js). */
export const orderPush = onDocumentUpdated({ document: "orders/{orderId}", region: "asia-south1", maxInstances: 5 }, (event) =>
  onOrderChanged({
    db,
    messaging: getMessaging(),
    orderId: event.params.orderId,
    before: event.data?.before.data(),
    after: event.data?.after.data(),
  }),
);
