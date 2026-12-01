// REVIEW ONLY. Commercial Orders protocol candidate; no runtime entry, credentials or SQL writes.
const api = "https://api.mercadopago.com";
const identityApi = "https://api.mercadolibre.com/users/me";
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[a-f0-9]{12}$/i;
const liveOrder = /^ORD[0-9A-Z]{26}$/;
const pay = /^PAY[0-9A-Z]{26}$/;
const numeric = /^[1-9][0-9]{0,17}$/;
const hex = /^[a-f0-9]{64}$/;
const enc = new TextEncoder();

function deny() {
  throw Error("ORDERS_LIVE_NOT_CONFIRMED");
}

function amount(value) {
  if (typeof value !== "string" || !/^(0|[1-9][0-9]{0,9})(\.[0-9]{1,2})?$/.test(value)) deny();
  const [whole, fraction = ""] = value.split(".");
  return Number(whole) * 100 + Number(fraction.padEnd(2, "0"));
}

function intentCheck(x) {
  if (
    !uuid.test(x?.id ?? "") ||
    !uuid.test(x?.billingId ?? "") ||
    x.mode !== "PRODUCTION" ||
    x.currency !== "BRL" ||
    !Number.isSafeInteger(x.amountCents) ||
    x.amountCents <= 0 ||
    x.amountCents > 999999999999
  )
    deny();
}

// REVIEW ONLY: compare one normalized provider report row to a freshly verified Orders proof.
// The caller must independently authenticate the report source; a matching row is not authorization.
export function reviewAccountMoneyApproval(proof, row) {
  intentCheck({
    id: proof?.intentId,
    billingId: proof?.billingId,
    mode: "PRODUCTION",
    currency: "BRL",
    amountCents: proof?.amountCents,
  });
  if (
    proof.state !== "ACCREDITED_TIMESTAMP_UNVERIFIED" ||
    !liveOrder.test(proof.orderId ?? "") ||
    !pay.test(proof.paymentId ?? "") ||
    !numeric.test(proof.merchantId ?? "") ||
    !numeric.test(proof.applicationId ?? "") ||
    row?.TRANSACTION_TYPE !== "SETTLEMENT" ||
    row.SOURCE_ID !== proof.paymentId ||
    row.ORDER_MP !== proof.orderId ||
    row.EXTERNAL_REFERENCE !== proof.intentId ||
    row.USER_ID !== proof.merchantId ||
    row.APPLICATION_ID !== proof.applicationId ||
    row.TRANSACTION_CURRENCY !== "BRL" ||
    amount(row.TRANSACTION_AMOUNT) !== proof.amountCents
  )
    deny();

  const stamp = row.SETTLEMENT_DATE;
  if (
    typeof stamp !== "string" ||
    !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(Z|[+-]\d{2}:?\d{2})$/.test(stamp)
  )
    deny();
  const day = stamp.slice(0, 10);
  const calendar = new Date(day + "T00:00:00Z");
  const parsed = new Date(stamp.replace(/([+-]\d{2})(\d{2})$/, "$1:$2"));
  if (
    !Number.isFinite(calendar.getTime()) ||
    calendar.toISOString().slice(0, 10) !== day ||
    !Number.isFinite(parsed.getTime()) ||
    Number(stamp.slice(11, 13)) > 23
  )
    deny();
  return {
    ...proof,
    state: "REPORT_APPROVAL_MATCH_REVIEW",
    approvedAt: parsed.toISOString(),
    approvalSource: "ACCOUNT_MONEY_SETTLEMENT_DATE",
  };
}

export function createOrdersLiveReviewAdapter({
  accessToken,
  credentialSha256,
  webhookSecret,
  merchantId,
  applicationId,
  fetcher,
  now = Date.now,
}) {
  // APP_USR is also used by automatically generated test sellers. Prefix alone proves nothing.
  if (
    typeof accessToken !== "string" ||
    !accessToken.startsWith("APP_USR-") ||
    !hex.test(credentialSha256 ?? "") ||
    typeof merchantId !== "string" ||
    !numeric.test(merchantId) ||
    typeof applicationId !== "string" ||
    !numeric.test(applicationId) ||
    merchantId === "3889434290" ||
    ["768717810156371", "441409778419861", "3706809251080376"].includes(applicationId) ||
    typeof fetcher !== "function"
  )
    deny();

  // The adapter is created per Worker request. Cache only this request's verified identity,
  // never an account-wide or persistent approval. Fail closed on an ambiguous response.
  let identityCheck;
  async function checkIdentity() {
    const digest = await crypto.subtle.digest("SHA-256", enc.encode(accessToken));
    const actual = Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join(
      "",
    );
    if (actual !== credentialSha256) deny();
    const response = await fetcher(identityApi, {
      method: "GET",
      redirect: "manual",
      cache: "no-store",
      signal: AbortSignal.timeout(5000),
      headers: { Authorization: "Bearer " + accessToken, Accept: "application/json" },
    });
    if (!response.ok) deny();
    const account = await response.json();
    if (
      String(account?.id) !== merchantId ||
      account.site_id !== "MLB" ||
      !Array.isArray(account.tags) ||
      account.tags.includes("test_user")
    )
      deny();
    return true;
  }

  function verifyLiveAccount() {
    identityCheck ??= checkIdentity();
    return identityCheck;
  }

  async function request(path, method, body, key) {
    await verifyLiveAccount();
    const res = await fetcher(api + path, {
      method,
      redirect: "manual",
      cache: "no-store",
      signal: AbortSignal.timeout(5000),
      headers: {
        Authorization: "Bearer " + accessToken,
        "Content-Type": "application/json",
        Accept: "application/json",
        ...(key ? { "X-Idempotency-Key": key } : {}),
      },
      ...(body ? { body: JSON.stringify(body) } : {}),
    });
    if (!res.ok) deny();
    return res.json();
  }

  function scope(order, intent) {
    intentCheck(intent);
    if (
      !liveOrder.test(order?.id ?? "") ||
      order.type !== "online" ||
      order.processing_mode !== "manual" ||
      order.capture_mode !== "automatic_async" ||
      order.country_code !== "BRA" ||
      order.currency !== "BRL" ||
      order.user_id !== merchantId ||
      order.integration_data?.application_id !== applicationId ||
      order.external_reference !== intent.id ||
      amount(order.total_amount) !== intent.amountCents
    )
      deny();
  }

  async function createOrder(intent) {
    intentCheck(intent);
    const total = (intent.amountCents / 100).toFixed(2);
    // Persistent intent UUID is the idempotency key. No automatic retry or alternate key.
    const order = await request(
      "/v1/orders",
      "POST",
      {
        type: "online",
        processing_mode: "manual",
        capture_mode: "automatic_async",
        total_amount: total,
        external_reference: intent.id,
        items: [{ title: "Neroxa - assinatura", unit_price: total, quantity: 1 }],
      },
      intent.id,
    );
    scope(order, intent);
    return unpaidCheckout(order);
  }

  function unpaidCheckout(order) {
    // Actual created Orders omit status_detail, total_paid_amount and transactions.
    // Missing payment evidence is never treated as a paid order.
    if (
      order.status !== "created" ||
      (order.status_detail !== undefined && order.status_detail !== "created") ||
      (order.total_paid_amount !== undefined && amount(order.total_paid_amount) !== 0) ||
      order.transactions !== undefined
    )
      deny();
    const u = new URL(order.checkout_url);
    if (
      u.origin !== "https://www.mercadopago.com.br" ||
      u.username ||
      u.password ||
      u.hash ||
      u.pathname !== "/checkout/v1/redirect" ||
      u.searchParams.getAll("order_id").length !== 1 ||
      u.searchParams.get("order_id") !== order.id
    )
      deny();
    return { orderId: order.id, checkoutUrl: u.href };
  }

  async function recoverOrder(intent, id) {
    intentCheck(intent);
    if (!liveOrder.test(id ?? "")) deny();
    const order = await request("/v1/orders/" + id, "GET");
    scope(order, intent);
    if (order.id !== id || order.capture_mode !== "automatic_async") deny();
    return unpaidCheckout(order);
  }

  async function verifyNotification(url, headers) {
    if (typeof webhookSecret !== "string" || webhookSecret.length < 32) deny();
    const u = new URL(url);
    const ids = u.searchParams.getAll("data.id");
    const id = ids[0];
    const rid = headers.get("x-request-id");
    const sig = headers.get("x-signature");
    if (
      ids.length !== 1 ||
      !liveOrder.test(id ?? "") ||
      u.searchParams.getAll("type").length !== 1 ||
      u.searchParams.get("type") !== "order" ||
      !/^[A-Za-z0-9_-]{1,128}$/.test(rid ?? "") ||
      typeof sig !== "string" ||
      sig.length > 180
    )
      deny();
    const parts = sig.split(",").map((x) => x.trim());
    const ts = parts.find((x) => x.startsWith("ts="))?.slice(3);
    const hash = parts.find((x) => x.startsWith("v1="))?.slice(3);
    if (parts.length !== 2 || !/^\d{10}(\d{3})?$/.test(ts ?? "") || !hex.test(hash ?? "")) deny();
    if (Math.abs(now() - (ts.length === 10 ? Number(ts) * 1000 : Number(ts))) > 300000) deny();
    const key = await crypto.subtle.importKey(
      "raw",
      enc.encode(webhookSecret),
      { name: "HMAC", hash: "SHA-256" },
      false,
      ["verify"],
    );
    const bytes = Uint8Array.from(hash.match(/../g), (x) => parseInt(x, 16));
    const manifest = enc.encode(
      "id:" + id.toLowerCase() + ";request-id:" + rid + ";ts:" + ts + ";",
    );
    if (!(await crypto.subtle.verify("HMAC", key, bytes, manifest))) deny();
    return id;
  }

  async function observeOrder(url, headers, loadIntent) {
    const id = await verifyNotification(url, headers);
    const order = await request("/v1/orders/" + id, "GET");
    if (order?.id !== id || !uuid.test(order.external_reference ?? "")) deny();
    const intent = await loadIntent(order.external_reference);
    scope(order, intent);
    if (
      intent.orderId !== id ||
      intent.merchantId !== merchantId ||
      intent.applicationId !== applicationId
    )
      deny();
    // Pending or unknown states never constitute proof of payment or reversal.
    const reversal =
      order.status === "refunded" && order.status_detail === "refunded"
        ? "FULL_REFUND"
        : order.status === "processed" && order.status_detail === "partially_refunded"
          ? "PARTIAL_REFUND"
          : order.status === "charged_back" &&
              ["in_process", "settled", "reimbursed"].includes(order.status_detail)
            ? "CHARGEBACK"
            : null;
    const accredited = order.status === "processed" && order.status_detail === "accredited";
    if (!accredited && !reversal) return { state: "NOT_CONFIRMED" };
    const tx = order.transactions;
    const payments = tx?.payments;
    if (
      !Array.isArray(payments) ||
      payments.length !== 1 ||
      !pay.test(payments[0]?.id ?? "") ||
      amount(payments[0].amount) !== intent.amountCents
    )
      deny();
    const payment = payments[0];
    const refunds = tx.refunds === undefined ? [] : tx.refunds;
    const chargebacks = tx.chargebacks === undefined ? [] : tx.chargebacks;
    if (!Array.isArray(refunds) || !Array.isArray(chargebacks)) deny();
    const proof = {
      orderId: id,
      intentId: intent.id,
      billingId: intent.billingId,
      paymentId: payment.id,
      merchantId,
      applicationId,
      amountCents: intent.amountCents,
    };
    if (reversal) {
      // Existing committed payment binding is mandatory. Unbound reversals need reconciliation.
      if (intent.state !== "CONFIRMED" || intent.paymentId !== payment.id) deny();
      if (reversal === "CHARGEBACK") {
        if (
          payment.status !== "charged_back" ||
          !["in_process", "settled", "reimbursed"].includes(payment.status_detail) ||
          !chargebacks.length ||
          chargebacks.some(
            (c) =>
              !/^CBK[0-9A-Z]{26}$/.test(c?.id ?? "") ||
              c.transaction_id !== payment.id ||
              !["in_process", "settled", "reimbursed"].includes(c.status),
          )
        )
          deny();
      } else {
        if (
          payment.status !== (reversal === "FULL_REFUND" ? "refunded" : "processed") ||
          payment.status_detail !== order.status_detail ||
          chargebacks.length ||
          !refunds.length ||
          new Set(refunds.map((r) => r?.id)).size !== refunds.length ||
          refunds.some(
            (r) =>
              !/^REF[0-9A-Z]{26}$/.test(r?.id ?? "") ||
              r.transaction_id !== payment.id ||
              r.status !== "processed" ||
              amount(r.amount) <= 0,
          )
        )
          deny();
        const sum = refunds.reduce((n, r) => n + amount(r.amount), 0);
        if (
          !Number.isSafeInteger(sum) ||
          (reversal === "FULL_REFUND" ? sum !== intent.amountCents : sum >= intent.amountCents)
        )
          deny();
      }
      return { ...proof, state: "REVERSAL_REVIEW", reason: reversal };
    }
    if (
      amount(order.total_paid_amount) !== intent.amountCents ||
      payment.status !== "processed" ||
      payment.status_detail !== "accredited" ||
      amount(payment.paid_amount) !== intent.amountCents ||
      refunds.length ||
      chargebacks.length
    )
      deny();
    // The documented Orders GET does not establish an immutable approval timestamp.
    // Never emit CONFIRMED or synthesize approved_at from observation/last_updated_date.
    return { ...proof, state: "ACCREDITED_TIMESTAMP_UNVERIFIED" };
  }

  return { createOrder, recoverOrder, observeOrder, verifyLiveAccount };
}
