// REVIEW ONLY: server protocol, test credentials only. No DB or HTTP route.
const api = "https://api.mercadopago.com";
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const numericId = (v) =>
  (typeof v === "string" || (typeof v === "number" && Number.isSafeInteger(v))) &&
  /^[1-9][0-9]{0,17}$/.test(String(v));
const hex = /^[a-f0-9]{64}$/;
const encoder = new TextEncoder();
const checkoutHosts = new Set(["sandbox.mercadopago.com.br", "sandbox.mercadopago.com"]);

function denied() {
  throw Error("GATEWAY_NOT_CONFIRMED");
}

function cents(v) {
  const s = String(v);
  if (!/^(0|[1-9][0-9]{0,9})(\.[0-9]{1,2})?$/.test(s)) denied();
  const [whole, fraction = ""] = s.split(".");
  return Number(whole) * 100 + Number(fraction.padEnd(2, "0"));
}

// intent must come from an independently admitted, persistent billing reservation.
function checkIntent(intent) {
  if (
    !uuid.test(intent?.id ?? "") ||
    !uuid.test(intent?.billingId ?? "") ||
    !Number.isSafeInteger(intent?.amountCents) ||
    intent.amountCents <= 0 ||
    intent.amountCents > 999999999999 ||
    intent.currency !== "BRL" ||
    intent.mode !== "TEST"
  )
    denied();
}

function checkCheckoutUrl(raw) {
  const u = new URL(raw);
  if (
    u.protocol !== "https:" ||
    !checkoutHosts.has(u.hostname) ||
    u.username ||
    u.password ||
    u.port
  )
    denied();
  return u.href;
}

export function createTestGateway({
  accessToken,
  webhookSecret,
  collectorId,
  fetcher,
  now,
  notificationUrl,
}) {
  if (
    typeof accessToken !== "string" ||
    !accessToken.startsWith("TEST-") ||
    typeof webhookSecret !== "string" ||
    webhookSecret.length < 32 ||
    !numericId(collectorId) ||
    typeof fetcher !== "function" ||
    typeof now !== "function"
  )
    denied();

  async function request(path, method, body) {
    const res = await fetcher(api + path, {
      method,
      redirect: "error",
      cache: "no-store",
      signal: AbortSignal.timeout(5000),
      headers: {
        Authorization: "Bearer " + accessToken,
        "Content-Type": "application/json",
      },
      ...(body ? { body: JSON.stringify(body) } : {}),
    });
    if (!res.ok) denied();
    return res.json();
  }

  async function createPreference(intent) {
    checkIntent(intent);
    // No automatic retry on ambiguous response. Recover from provider before another POST.
    const r = await request("/checkout/preferences", "POST", {
      external_reference: intent.id,
      ...(notificationUrl ? { notification_url: notificationUrl } : {}),
      items: [
        {
          id: intent.billingId,
          title: "Neroxa - cobranca de teste",
          quantity: 1,
          currency_id: "BRL",
          unit_price: intent.amountCents / 100,
        },
      ],
    });
    if (
      typeof r?.id !== "string" ||
      !/^[A-Za-z0-9_-]{1,150}$/.test(r.id) ||
      r.external_reference !== intent.id ||
      !numericId(r.collector_id) ||
      String(r.collector_id) !== String(collectorId)
    )
      denied();
    return { preferenceId: r.id, checkoutUrl: checkCheckoutUrl(r.sandbox_init_point) };
  }

  async function verifyNotification(requestUrl, headers) {
    const u = new URL(requestUrl);
    const ids = u.searchParams.getAll("data.id");
    const id = ids[0];
    const rid = headers.get("x-request-id");
    const sig = headers.get("x-signature");
    if (
      ids.length !== 1 ||
      !numericId(id) ||
      u.searchParams.getAll("type").length !== 1 ||
      u.searchParams.get("type") !== "payment" ||
      !/^[A-Za-z0-9_-]{1,128}$/.test(rid ?? "") ||
      typeof sig !== "string" ||
      sig.length > 180
    )
      denied();
    const parts = sig.split(",").map((x) => x.trim());
    const ts = parts.find((x) => x.startsWith("ts="))?.slice(3);
    const hash = parts.find((x) => x.startsWith("v1="))?.slice(3);
    if (parts.length !== 2 || !/^\d{10}(\d{3})?$/.test(ts ?? "") || !hex.test(hash ?? "")) denied();
    const millis = ts.length === 10 ? Number(ts) * 1000 : Number(ts);
    if (Math.abs(now() - millis) > 300000) denied();
    const key = await crypto.subtle.importKey(
      "raw",
      encoder.encode(webhookSecret),
      { name: "HMAC", hash: "SHA-256" },
      false,
      ["verify"],
    );
    const signature = Uint8Array.from(hash.match(/../g), (x) => parseInt(x, 16));
    const manifest = encoder.encode("id:" + id + ";request-id:" + rid + ";ts:" + ts + ";");
    if (!(await crypto.subtle.verify("HMAC", key, signature, manifest))) denied();
    return id;
  }

  async function readVerifiedPayment(requestUrl, headers, loadIntent) {
    const id = await verifyNotification(requestUrl, headers);
    const p = await request("/v1/payments/" + id, "GET");
    if (
      !numericId(p?.id) ||
      String(p.id) !== id ||
      p.live_mode !== false ||
      !numericId(p.collector_id) ||
      String(p.collector_id) !== String(collectorId) ||
      p.currency_id !== "BRL" ||
      !uuid.test(p.external_reference ?? "")
    )
      denied();
    const intent = await loadIntent(p.external_reference);
    checkIntent(intent);
    if (intent.id !== p.external_reference || cents(p.transaction_amount) !== intent.amountCents)
      denied();
    if (p.status !== "approved" || p.status_detail !== "accredited")
      return { state: "NOT_APPROVED" };
    if (cents(p.transaction_amount_refunded) !== 0) denied();
    if (typeof p.date_approved !== "string" || !Number.isFinite(Date.parse(p.date_approved)))
      denied();
    return {
      state: "VERIFIED_TEST_PAYMENT",
      intentId: intent.id,
      billingId: intent.billingId,
      paymentId: id,
      amountCents: intent.amountCents,
      currency: "BRL",
      approvedAt: p.date_approved,
    };
  }

  return { createPreference, readVerifiedPayment };
}
