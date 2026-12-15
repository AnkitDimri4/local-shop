// Razorpay: creating an order for an amount, refunding a payment, and checking
// the two signatures it sends (a payment's, from the app, and a webhook's).
// https://razorpay.com/docs/api/orders/ and /docs/webhooks/validate-test/
import { createHmac, timingSafeEqual } from "node:crypto";

const API = "https://api.razorpay.com/v1";
const TIMEOUT_MS = 10_000;

/** Razorpay's API with the key's id and secret; `fetchImpl` is swapped in tests. */
export function makeRazorpay({ keyId, keySecret, fetchImpl = fetch }) {
  const auth = `Basic ${Buffer.from(`${keyId}:${keySecret}`).toString("base64")}`;
  const call = async (path, body) => {
    const res = await fetchImpl(`${API}${path}`, {
      method: "POST",
      headers: { Authorization: auth, "Content-Type": "application/json" },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) {
      throw new Error(`Razorpay ${path} answered ${res.status}: ${data?.error?.description ?? "no reason given"}`);
    }
    return data;
  };
  return {
    keyId,
    /** A Razorpay order for `amount` paise in rupees; `receipt` is our order's id. */
    createOrder: ({ amount, receipt, notes }) => call("/orders", { amount, currency: "INR", receipt, notes }),
    /** Refunds `amount` paise of a payment (all of it when left out). */
    refund: (paymentId, amount) => call(`/payments/${encodeURIComponent(paymentId)}/refund`, amount ? { amount } : {}),
  };
}

const hmac = (secret, text) => createHmac("sha256", secret).update(text).digest("hex");

/** Equal strings, compared in constant time; false for anything that isn't one. */
export function sameSecret(a, b) {
  if (typeof a !== "string" || typeof b !== "string") return false;
  const x = Buffer.from(a);
  const y = Buffer.from(b);
  return x.length === y.length && timingSafeEqual(x, y);
}

/** The signature the app gets after paying: HMAC of "order_id|payment_id" with the key's secret. */
export const paymentSignatureOk = ({ razorpayOrderId, paymentId, signature, keySecret }) =>
  Boolean(keySecret) && sameSecret(hmac(keySecret, `${razorpayOrderId}|${paymentId}`), signature);

/** A webhook's X-Razorpay-Signature: HMAC of the raw body with the webhook's secret. */
export const webhookSignatureOk = ({ rawBody, signature, webhookSecret }) =>
  Boolean(webhookSecret) && sameSecret(hmac(webhookSecret, rawBody), signature);
