import { createHmac } from "node:crypto";
import { describe, expect, it, vi } from "vitest";
import { createContractPaymentWebhook } from "./contract-payment-webhook.server";

const now = 1796900000000;
const secret = "fixture-secret";
const reference = "neroxa_contract_v1:11111111-1111-4111-8111-111111111111";
const invoice = {
  id: "invoice",
  organizationId: "org",
  subscriptionId: "sub",
  contractId: "contract",
  currency: "BRL",
  amountCents: 39980,
  status: "PENDING",
  paymentId: null,
} as const;
const intent = {
  invoiceId: invoice.id,
  organizationId: invoice.organizationId,
  subscriptionId: invoice.subscriptionId,
  contractId: invoice.contractId,
  currency: invoice.currency,
  amountCents: invoice.amountCents,
  externalReference: reference,
  provider: "MERCADO_PAGO",
  environment: "TEST",
  collectorId: "987",
  expiresAt: now + 10000,
} as const;
const rawPayment = {
  id: 123,
  collector_id: 987,
  live_mode: false,
  external_reference: reference,
  currency_id: "BRL",
  transaction_amount: 399.8,
  transaction_amount_refunded: 0,
  status: "approved",
  status_detail: "accredited",
  date_approved: new Date(now - 1000).toISOString(),
};

function notification(ts = String(now / 1000), key = secret, id = "123") {
  const hmac = createHmac("sha256", key)
    .update(`id:${id};request-id:fixture-request;ts:${ts};`)
    .digest("hex");
  return new Request(`https://fixture.invalid/webhook?data.id=${id}`, {
    method: "POST",
    headers: {
      "x-signature": `ts=${ts},v1=${hmac}`,
      "x-request-id": "fixture-request",
    },
    body: JSON.stringify({ status: "approved", amount: 1, organizationId: "untrusted" }),
  });
}

function setup(extra: Record<string, unknown> = {}) {
  const fetchPayment = vi.fn(async () => Response.json({ ...rawPayment, ...extra }));
  const loadBinding = vi.fn(async () => ({ invoice, intent }));
  const reconcile = vi.fn(async () => "RECORDED" as const);
  const handler = createContractPaymentWebhook({
    secret,
    accessToken: "fixture-token",
    environment: "TEST",
    collectorId: "987",
    now: () => now,
    fetchPayment,
    loadBinding,
    reconcile,
  });
  return { handler, fetchPayment, loadBinding, reconcile };
}

describe("unmounted contract payment webhook", () => {
  it("checks signature, reads provider, then delegates to atomic repository", async () => {
    const { handler, fetchPayment, reconcile } = setup();
    const result = await handler(notification());
    expect(result.status).toBe(200);
    expect(await result.json()).toEqual({ result: "RECORDED" });
    expect(fetchPayment).toHaveBeenCalledWith(
      "https://api.mercadopago.com/v1/payments/123",
      expect.objectContaining({ method: "GET", redirect: "error" }),
    );
    expect(reconcile).toHaveBeenCalledExactlyOnceWith(
      reference,
      expect.objectContaining({ id: "123", amountCents: 39980 }),
    );
  });

  it.each([
    ["wrong secret", String(now / 1000), "other"],
    ["expired signature", String(now / 1000 - 301), secret],
    ["future signature", String(now / 1000 + 301), secret],
  ])("rejects %s before provider access", async (_label, timestamp, key) => {
    const { handler, fetchPayment, reconcile } = setup();
    expect((await handler(notification(timestamp, key))).status).toBe(401);
    expect(fetchPayment).not.toHaveBeenCalled();
    expect(reconcile).not.toHaveBeenCalled();
  });

  it("accepts milliseconds as well as seconds", async () => {
    const { handler } = setup();
    expect((await handler(notification(String(now)))).status).toBe(200);
  });

  it.each([
    { id: 124 },
    { collector_id: 988 },
    { live_mode: true },
    { transaction_amount: 149.9 },
    { transaction_amount: 399.801 },
    { currency_id: "USD" },
    { transaction_amount_refunded: 1 },
    { status_detail: "pending_review_manual" },
    { status: "pending" },
    { date_approved: null },
  ])("does not reconcile divergent provider data: %j", async (extra) => {
    const { handler, reconcile } = setup(extra);
    expect((await handler(notification())).status).toBeGreaterThanOrEqual(400);
    expect(reconcile).not.toHaveBeenCalled();
  });

  it("does not touch the legacy flow", async () => {
    const { handler, loadBinding, reconcile } = setup({ external_reference: "legacy-reference" });
    const result = await handler(notification());
    expect(await result.json()).toEqual({ result: "IGNORED_NON_CONTRACT_PAYMENT" });
    expect(loadBinding).not.toHaveBeenCalled();
    expect(reconcile).not.toHaveBeenCalled();
  });

  it("returns a retry response on provider failure without leaking details", async () => {
    const { handler, fetchPayment, reconcile } = setup();
    fetchPayment.mockRejectedValueOnce(new Error("sensitive fixture detail"));
    const result = await handler(notification());
    expect(result.status).toBe(503);
    expect(await result.json()).toEqual({ result: "RETRY_OR_REVIEW" });
    expect(reconcile).not.toHaveBeenCalled();
  });
});
