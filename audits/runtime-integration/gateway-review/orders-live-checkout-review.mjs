// REVIEW ONLY. The request-scoped invoice authorization is supplied by trusted server code.
// No HTTP entrypoint, customer capability issuer, usable credentials or deployed binding.
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const orderId = /^ORD[0-9A-Z]{26}$/;
const numeric = /^[1-9][0-9]{0,17}$/;

export function createOrdersLiveCheckoutReview({
  merchantId,
  applicationId,
  gateway,
  authorize,
  authorizeInvoice,
  transaction,
}) {
  async function admission() {
    if ((await authorize()) !== true) throw Error("ORDERS_ADMISSION_DENIED");
  }
  return async function checkout() {
    await admission();
    const billingId = await authorizeInvoice();
    if (
      typeof billingId !== "string" ||
      !uuid.test(billingId) ||
      !numeric.test(merchantId ?? "") ||
      !numeric.test(applicationId ?? "")
    )
      throw Error("ORDERS_INVOICE_DENIED");
    async function gate() {
      await admission();
      if ((await authorizeInvoice()) !== billingId) throw Error("ORDERS_INVOICE_DENIED");
    }
    async function db(operation, input, check) {
      await gate();
      // SQL revalidates and locks the capability; do not open a nested resolve transaction.
      const receipt = await transaction(operation, input, check, admission);
      if (!check(receipt)) throw Error("ORDERS_RECEIPT_DENIED");
      return receipt;
    }
    const scope = (r) =>
      uuid.test(r?.id ?? "") &&
      r.billingId === billingId &&
      r.mode === "PRODUCTION" &&
      r.currency === "BRL" &&
      r.merchantId === merchantId &&
      r.applicationId === applicationId &&
      Number.isSafeInteger(r.amountCents) &&
      r.amountCents > 0 &&
      r.amountCents <= 999999999999;

    await gate();
    await gateway.verifyLiveAccount();
    const intent = await db(
      "reserve",
      { billing_id: billingId, merchant_id: merchantId, application_id: applicationId },
      (r) =>
        scope(r) &&
        ((r.state === "RESERVED" && r.orderId === null) ||
          (r.state === "READY" && orderId.test(r.orderId ?? ""))),
    );
    const same = (r) => scope(r) && r.id === intent.id && r.amountCents === intent.amountCents;
    if (intent.state === "READY") {
      await gate();
      const order = await gateway.recoverOrder(intent, intent.orderId);
      if (order.orderId !== intent.orderId) throw Error("ORDERS_RECOVERY_DENIED");
      await gate();
      return { checkoutUrl: order.checkoutUrl };
    }
    const claimed = await db(
      "claim",
      { id: intent.id },
      (r) => same(r) && r.state === "CREATING" && r.orderId === null,
    );
    // The durable claim precedes the only POST. Never retry ambiguous creation.
    await gate();
    const order = await gateway.createOrder(claimed);
    await db(
      "attach",
      { id: intent.id, order_id: order.orderId },
      (r) => same(r) && r.state === "READY" && r.orderId === order.orderId,
    );
    await gate();
    return { checkoutUrl: order.checkoutUrl };
  };
}
