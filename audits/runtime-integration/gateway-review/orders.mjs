// Closed Checkout Pro Orders protocol. No live token or financial write.
const api = "https://api.mercadopago.com";
const identityApi = "https://api.mercadolibre.com/users/me";
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[a-f0-9]{12}$/i;
const testOrder = /^ORDTST[0-9A-Z]{26}$/;
const pay = /^PAY[0-9A-Z]{26}$/;
const numeric = /^[1-9][0-9]{0,17}$/;
const hex = /^[a-f0-9]{64}$/;
const enc = new TextEncoder();

function deny() {
  throw Error("ORDERS_TEST_NOT_CONFIRMED");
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
    x.mode !== "TEST" ||
    x.currency !== "BRL" ||
    !Number.isSafeInteger(x.amountCents) ||
    x.amountCents <= 0 ||
    x.amountCents > 999999999999
  )
    deny();
}

export function createOrdersTestAdapter({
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
      !account.tags.includes("test_user")
    )
      deny();
    return true;
  }

  function verifyTestAccount() {
    identityCheck ??= checkIdentity();
    return identityCheck;
  }

  async function request(path, method, body, key) {
    await verifyTestAccount();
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
      !testOrder.test(order?.id ?? "") ||
      order.type !== "online" ||
      order.processing_mode !== "manual" ||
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
        items: [{ title: "Neroxa - teste", unit_price: total, quantity: 1 }],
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
    if (!testOrder.test(id ?? "")) deny();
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
      !testOrder.test(id ?? "") ||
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
    if (intent.orderId !== id) deny();
    if (order.status !== "processed" || order.status_detail !== "accredited")
      return { state: "NOT_CONFIRMED" };
    const payments = order.transactions?.payments;
    if (
      amount(order.total_paid_amount) !== intent.amountCents ||
      !Array.isArray(payments) ||
      payments.length !== 1 ||
      !pay.test(payments[0]?.id ?? "") ||
      payments[0].status !== "processed" ||
      payments[0].status_detail !== "accredited" ||
      amount(payments[0].amount) !== intent.amountCents ||
      amount(payments[0].paid_amount) !== intent.amountCents ||
      (order.transactions.refunds != null &&
        (!Array.isArray(order.transactions.refunds) || order.transactions.refunds.length !== 0))
    )
      deny();
    // Observation only; last_updated_date is not the payment approval timestamp.
    return {
      state: "OBSERVED_TEST_ORDER",
      orderId: id,
      intentId: intent.id,
      billingId: intent.billingId,
      paymentId: payments[0].id,
      amountCents: intent.amountCents,
    };
  }

  return { createOrder, recoverOrder, observeOrder, verifyTestAccount };
}
