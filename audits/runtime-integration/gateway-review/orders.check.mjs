import test from "node:test";
import assert from "node:assert/strict";
import { createHash, createHmac } from "node:crypto";
import { createOrdersTestAdapter } from "./orders.mjs";

const id = "ORDTST01KS5AJ6HTK2HRQ3XJ3C2JCKP9";
const intent = {
  id: "00000000-0000-4000-8000-000000000001",
  billingId: "00000000-0000-4000-8000-000000000002",
  amountCents: 9900,
  currency: "BRL",
  mode: "TEST",
  orderId: id,
};
const token = "APP_USR-synthetic";
const secret = "synthetic-webhook-secret-not-real-123";
const now = () => 1780000000000;
const order = {
  id,
  type: "online",
  processing_mode: "manual",
  country_code: "BRA",
  currency: "BRL",
  user_id: "456",
  integration_data: { application_id: "789" },
  external_reference: intent.id,
  total_amount: "99.00",
};
const paid = {
  ...order,
  status: "processed",
  status_detail: "accredited",
  total_paid_amount: "99.00",
  transactions: {
    payments: [
      {
        id: "PAY01J67CQQH5904WDBVZEM4JMEP3",
        status: "processed",
        status_detail: "accredited",
        amount: "99.00",
        paid_amount: "99.00",
      },
    ],
  },
};
function fixture(patch = {}, overrides = {}) {
  const calls = [];
  const adapter = createOrdersTestAdapter({
    accessToken: token,
    credentialSha256: createHash("sha256").update(token).digest("hex"),
    webhookSecret: secret,
    merchantId: "456",
    applicationId: "789",
    now,
    fetcher: async (url, opts) => {
      calls.push({ url, opts });
      if (url === "https://api.mercadolibre.com/users/me")
        return Response.json({ id: 456, site_id: "MLB", tags: ["test_user"] });
      const created = {
        ...order,
        status: "created",
        status_detail: "created",
        total_paid_amount: "0.00",
        checkout_url: "https://www.mercadopago.com.br/checkout/v1/redirect?order_id=" + id,
      };
      return Response.json({ ...(opts.method === "POST" ? created : paid), ...patch });
    },
    ...overrides,
  });
  return { adapter, calls };
}
const url = "https://example.invalid/sandbox/webhook?data.id=" + id + "&type=order";
function headers(ts = String(now()), signature) {
  const hash = createHmac("sha256", secret)
    .update("id:" + id.toLowerCase() + ";request-id:synthetic;ts:" + ts + ";")
    .digest("hex");
  return new Headers({
    "x-request-id": "synthetic",
    "x-signature": "ts=" + ts + ",v1=" + (signature ?? hash),
  });
}
test("Orders POST uses frozen amount and persistent idempotency key", async () => {
  const { adapter, calls } = fixture();
  assert.equal((await adapter.createOrder(intent)).orderId, id);
  assert.equal(calls[0].url, "https://api.mercadolibre.com/users/me");
  assert.equal(calls[1].url, "https://api.mercadopago.com/v1/orders");
  assert.equal(calls[1].opts.headers["X-Idempotency-Key"], intent.id);
  const body = JSON.parse(calls[1].opts.body);
  assert.equal(body.total_amount, "99.00");
  assert.equal(body.processing_mode, "manual");
});
test("credential pin mismatch never reaches provider", async () => {
  const { adapter, calls } = fixture({}, { credentialSha256: "a".repeat(64) });
  await assert.rejects(adapter.createOrder(intent));
  assert.equal(calls.length, 0);
});
test("reject live order or foreign redirect", async () => {
  for (const patch of [
    { id: id.replace("ORDTST", "ORD") },
    { checkout_url: "https://example.invalid/" },
    { user_id: "999" },
    { integration_data: { application_id: "999" } },
  ]) {
    await assert.rejects(fixture(patch).adapter.createOrder(intent));
  }
});
test("signature verification precedes provider read", async () => {
  const { adapter, calls } = fixture();
  await assert.rejects(adapter.observeOrder(url, headers(undefined, "a".repeat(64))));
  await assert.rejects(adapter.observeOrder(url, headers(String(now() - 301000))));
  assert.equal(calls.length, 0);
});
test("only a bound test order with exact paid amount is observed", async () => {
  const { adapter, calls } = fixture();
  const result = await adapter.observeOrder(url, headers(), async () => intent);
  assert.equal(result.state, "OBSERVED_TEST_ORDER");
  assert.equal(result.amountCents, 9900);
  assert.equal(calls[0].url, "https://api.mercadolibre.com/users/me");
  assert.equal(calls[1].url, "https://api.mercadopago.com/v1/orders/" + id);
  for (const patch of [
    { total_paid_amount: "98.00" },
    { currency: "USD" },
    { transactions: { ...paid.transactions, refunds: [{ id: "synthetic" }] } },
  ]) {
    await assert.rejects(fixture(patch).adapter.observeOrder(url, headers(), async () => intent));
  }
  await assert.rejects(
    adapter.observeOrder(url, headers(), async () => ({ ...intent, orderId: "other" })),
  );
});
test("pending order is not a payment confirmation", async () => {
  const { adapter } = fixture({ status: "created" });
  assert.deepEqual(await adapter.observeOrder(url, headers(), async () => intent), {
    state: "NOT_CONFIRMED",
  });
});

test("APP_USR must be pinned to a verified Brazilian test seller before any Orders call", async () => {
  for (const account of [
    { id: 456, site_id: "MLB", tags: [] },
    { id: 999, site_id: "MLB", tags: ["test_user"] },
    { id: 456, site_id: "MLA", tags: ["test_user"] },
    { id: 456, site_id: "MLB", tags: "test_user" },
  ]) {
    const urls = [];
    const { adapter } = fixture(
      {},
      {
        fetcher: async (url) => {
          urls.push(url);
          return Response.json(account);
        },
      },
    );
    await assert.rejects(adapter.createOrder(intent));
    assert.deepEqual(urls, ["https://api.mercadolibre.com/users/me"]);
  }
});

test("redirects are never followed and checkout does not need the webhook secret", async () => {
  const { adapter, calls } = fixture({}, { webhookSecret: undefined });
  await adapter.createOrder(intent);
  assert.ok(calls.every((x) => x.opts.redirect === "manual"));
  await assert.rejects(adapter.observeOrder(url, headers(), async () => intent));
  const seen = [];
  const redirected = fixture(
    {},
    {
      fetcher: async (url, opts) => {
        seen.push(url);
        assert.equal(opts.redirect, "manual");
        return new Response(null, { status: 302, headers: { Location: "https://other.invalid" } });
      },
    },
  );
  await assert.rejects(redirected.adapter.createOrder(intent));
  assert.deepEqual(seen, ["https://api.mercadolibre.com/users/me"]);
});

test("recover actual sparse created order using GET only", async () => {
  const { adapter, calls } = fixture({
    status: "created",
    status_detail: undefined,
    total_paid_amount: undefined,
    transactions: undefined,
    capture_mode: "automatic_async",
    checkout_url: "https://www.mercadopago.com.br/checkout/v1/redirect?order_id=" + id,
  });
  assert.equal((await adapter.recoverOrder(intent, id)).orderId, id);
  assert.deepEqual(
    calls.map((x) => x.opts.method),
    ["GET", "GET"],
  );
});

test("recovery rejects wrong identity, amount, paid or ambiguous order", async () => {
  const created = {
    status: "created",
    status_detail: undefined,
    total_paid_amount: undefined,
    transactions: undefined,
    capture_mode: "automatic_async",
    checkout_url: "https://www.mercadopago.com.br/checkout/v1/redirect?order_id=" + id,
  };
  for (const patch of [
    { integration_data: { application_id: "999" } },
    { external_reference: "00000000-0000-4000-8000-000000000003" },
    { total_amount: "98.00" },
    { total_paid_amount: "99.00" },
    { transactions: paid.transactions },
    { status: "processed" },
    { checkout_url: "https://other.invalid/" },
  ]) {
    const { adapter, calls } = fixture({ ...created, ...patch });
    await assert.rejects(adapter.recoverOrder(intent, id));
    assert.ok(calls.every((x) => x.opts.method === "GET"));
  }
});
