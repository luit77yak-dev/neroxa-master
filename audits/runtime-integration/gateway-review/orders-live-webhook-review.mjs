// REVIEW ONLY. No entrypoint, usable bindings, service grant or deployment.
// transaction must check the supplied predicate before COMMIT and recheck admission.
// The only gateway instance permitted at eventual composition is the live review adapter.
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const orderId = /^ORD[0-9A-Z]{26}$/;
const paymentId = /^PAY[0-9A-Z]{26}$/;
const numeric = /^[1-9][0-9]{0,17}$/;
const reply = (status) =>
  Response.json(status === 200 ? { accepted: true } : {}, {
    status,
    headers: { "Cache-Control": "no-store" },
  });

export function createOrdersLiveWebhookReview({
  host,
  merchantId,
  applicationId,
  gateway,
  authorize,
  transaction,
}) {
  const admission = async () => {
    if ((await authorize()) !== true) throw Error("ORDERS_ADMISSION_DENIED");
  };
  async function db(operation, input, check) {
    await admission();
    const receipt = await transaction(operation, input, check, admission);
    if (!check(receipt)) throw Error("ORDERS_RECEIPT_DENIED");
    await admission();
    return receipt;
  }
  return async function handle(request) {
    try {
      const url = new URL(request.url);
      if (request.method !== "POST" || url.pathname !== "/orders/webhook") return reply(404);
      if (
        url.protocol !== "https:" ||
        url.host !== host ||
        !/^[a-z0-9.-]+$/.test(host ?? "") ||
        !numeric.test(merchantId ?? "") ||
        !numeric.test(applicationId ?? "")
      )
        return reply(503);
      await admission();
      const proof = await gateway.observeOrder(request.url, request.headers, (id) =>
        db(
          "read",
          { id },
          (r) =>
            uuid.test(id) &&
            r?.id === id &&
            uuid.test(r.billingId ?? "") &&
            r.mode === "PRODUCTION" &&
            r.currency === "BRL" &&
            r.merchantId === merchantId &&
            r.applicationId === applicationId &&
            Number.isSafeInteger(r.amountCents) &&
            r.amountCents > 0 &&
            r.amountCents <= 999999999999 &&
            orderId.test(r.orderId ?? "") &&
            ((r.state === "READY" && r.paymentId === null) ||
              (r.state === "CONFIRMED" && paymentId.test(r.paymentId ?? ""))),
        ),
      );
      // No financial effect or success acknowledgment for an unknown/unconfirmed state.
      if (!["ACCREDITED_TIMESTAMP_UNVERIFIED", "REVERSAL_REVIEW"].includes(proof?.state))
        return reply(503);
      if (
        !uuid.test(proof.intentId ?? "") ||
        !uuid.test(proof.billingId ?? "") ||
        !orderId.test(proof.orderId ?? "") ||
        !paymentId.test(proof.paymentId ?? "") ||
        proof.merchantId !== merchantId ||
        proof.applicationId !== applicationId ||
        !Number.isSafeInteger(proof.amountCents) ||
        proof.amountCents <= 0 ||
        proof.amountCents > 999999999999
      )
        return reply(503);
      const input = {
        id: proof.intentId,
        order_id: proof.orderId,
        payment_id: proof.paymentId,
        merchant_id: merchantId,
        application_id: applicationId,
        amount_cents: proof.amountCents,
      };
      if (proof.state === "REVERSAL_REVIEW") {
        if (!["FULL_REFUND", "PARTIAL_REFUND", "CHARGEBACK"].includes(proof.reason))
          return reply(503);
        await db(
          "reverse",
          { ...input, reason: proof.reason },
          (r) =>
            r?.id === proof.intentId &&
            r.state === "REVIEW_REQUIRED" &&
            typeof r.changed === "boolean" &&
            uuid.test(r.audit_id ?? ""),
        );
      } else {
        await db(
          "confirm-observed",
          { ...input, evidence: "ORDERS_PROCESSED_ACCREDITED" },
          (r) =>
            r?.id === proof.intentId &&
            r.billingId === proof.billingId &&
            r.mode === "PRODUCTION" &&
            r.state === "CONFIRMED" &&
            r.orderId === proof.orderId &&
            r.paymentId === proof.paymentId &&
            typeof r.changed === "boolean" &&
            uuid.test(r.audit_id ?? ""),
        );
      }
      return reply(200);
    } catch {
      return reply(503);
    }
  };
}
