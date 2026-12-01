import test from "node:test";
import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { createTestGateway } from "./mercado-pago.mjs";

const secret = "synthetic-webhook-secret-not-real-123";
const now = () => 1780000000000;
const intent = {
  id: "00000000-0000-4000-8000-000000000001",
  billingId: "00000000-0000-4000-8000-000000000002",
  amountCents: 9900,
  currency: "BRL",
  mode: "TEST",
};
const payment = {
  id: 123,
  live_mode: false,
  collector_id: 456,
  external_reference: intent.id,
  currency_id: "BRL",
  transaction_amount: 99,
  transaction_amount_refunded: 0,
  status: "approved",
  status_detail: "accredited",
  date_approved: "2026-05-28T00:00:00Z",
};
const preference = {
  id: "456-preference",
  collector_id: 456,
  external_reference: intent.id,
  sandbox_init_point: "https://sandbox.mercadopago.com.br/checkout/v1/redirect",
};
const url = "https://example.invalid/webhook?data.id=123&type=payment";

function headers(ts = String(now()), signature) {
  const hash = createHmac("sha256", secret)
    .update("id:123;request-id:synthetic;ts:" + ts + ";")
    .digest("hex");
  return new Headers({
    "x-request-id": "synthetic",
    "x-signature": "ts=" + ts + ",v1=" + (signature ?? hash),
  });
}

function fixture(overrides = {}) {
  const calls = [];
  const gateway = createTestGateway({
    accessToken: "TEST-synthetic",
    webhookSecret: secret,
    collectorId: "456",
    now,
    fetcher: async (path, opts) => {
      calls.push({ path, opts });
      return Response.json(opts.method === "POST" ? preference : { ...payment, ...overrides });
    },
  });
  return { gateway, calls };
}

test("checkout uses reserved reference and exact server amount", async () => {
  const { gateway, calls } = fixture();
  const result = await gateway.createPreference(intent);
  assert.equal(result.preferenceId, preference.id);
  assert.equal(calls[0].path, "https://api.mercadopago.com/checkout/preferences");
  const body = JSON.parse(calls[0].opts.body);
  assert.equal(body.external_reference, intent.id);
  assert.equal(body.items[0].unit_price, 99);
  assert.equal(body.items[0].currency_id, "BRL");
});

test("invalid signature and stale notification never call provider", async () => {
  const { gateway, calls } = fixture();
  await assert.rejects(gateway.readVerifiedPayment(url, headers(undefined, "a".repeat(64))));
  await assert.rejects(gateway.readVerifiedPayment(url, headers(String(now() - 301000))));
  assert.equal(calls.length, 0);
});

test("authoritative provider read confirms a sandbox payment only", async () => {
  const { gateway, calls } = fixture();
  const result = await gateway.readVerifiedPayment(url, headers(), async () => intent);
  assert.equal(result.state, "VERIFIED_TEST_PAYMENT");
  assert.equal(result.billingId, intent.billingId);
  assert.equal(calls[0].path, "https://api.mercadopago.com/v1/payments/123");
});

test("pending payment never becomes a verified payment", async () => {
  const { gateway } = fixture({ status: "pending" });
  const result = await gateway.readVerifiedPayment(url, headers(), async () => intent);
  assert.deepEqual(result, { state: "NOT_APPROVED" });
});

test("wrong merchant, amount, currency, live payment and refund are denied", async () => {
  for (const patch of [
    { collector_id: 999 },
    { transaction_amount: 98.99 },
    { currency_id: "USD" },
    { live_mode: true },
    { transaction_amount_refunded: 1 },
    { external_reference: "invalid" },
  ]) {
    const { gateway } = fixture(patch);
    await assert.rejects(gateway.readVerifiedPayment(url, headers(), async () => intent));
  }
});

test("production credential is denied before any provider call", () => {
  assert.throws(() =>
    createTestGateway({
      accessToken: "APP_USR-synthetic",
      webhookSecret: secret,
      collectorId: "456",
      now,
      fetcher: () => assert.fail("unexpected provider call"),
    }),
  );
});
