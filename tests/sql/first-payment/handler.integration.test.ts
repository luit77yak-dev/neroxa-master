import { execFileSync } from "node:child_process";
import { createHmac } from "node:crypto";
import { describe, expect, it, vi } from "vitest";
import { createContractCheckout } from "../../../src/features/master/commercial/contract-checkout.server";
import { createContractPaymentWebhook } from "../../../src/features/master/commercial/contract-payment-webhook.server";

const now = Date.parse("2026-12-10T12:00:00Z");
const secret = "fixture-only-webhook";
const checkoutUrl = "https://sandbox.mercadopago.com.br/checkout/integration";
type CheckoutDeps = Parameters<typeof createContractCheckout>[0];
type WebhookDeps = Parameters<typeof createContractPaymentWebhook>[0];
type Binding = Awaited<ReturnType<WebhookDeps["loadBinding"]>>;

function sql<T>(statement: string, vars: Record<string, string> = {}): T {
  if (process.env.NEROXA_FIXTURE_HTTP !== "1") throw new Error("Fixture not enabled");
  const args = Object.entries(vars).flatMap(([k, v]) => ["-v", `${k}=${v}`]);
  const output = execFileSync("psql", ["-X", "-qAt", "-v", "ON_ERROR_STOP=1", ...args], {
    env: {
      PATH: process.env.PATH,
      PGHOST: "127.0.0.1",
      PGPORT: "5432",
      PGUSER: "fixture",
      PGPASSWORD: "fixture-only",
      PGDATABASE: "neroxa_first_payment_fixture",
    },
    encoding: "utf8",
    timeout: 10000,
    input:
      "DO $$ BEGIN IF current_database() <> 'neroxa_first_payment_fixture' THEN " +
      "RAISE EXCEPTION 'fixture only'; END IF; END $$;\n" +
      "SET neroxa.fixture.role='SUPER_ADMIN';\n" +
      statement +
      "\n",
  }).trim();
  return (output ? JSON.parse(output) : null) as T;
}

function newInvoice() {
  const id = sql<string>("SELECT to_jsonb(fixture_reconciliation.make_invoice(249.90,149.90));");
  return sql<{ id: string; org: string }>(
    "SELECT jsonb_build_object('id',id,'org',organization_id) " +
      "FROM public.neroxa_billing_records WHERE id=:'id';",
    { id },
  );
}

function makePorts(org: string) {
  const reserve: CheckoutDeps["reserve"] = async (invoiceId, organizationId) =>
    sql("SELECT fixture_reconciliation.reserve_preference(:'id',:'org',:'at');", {
      id: invoiceId,
      org: organizationId,
      at: new Date(now).toISOString(),
    });
  const savePreference: CheckoutDeps["savePreference"] = async (reference, providerId, url) => {
    sql("SELECT fixture_reconciliation.save_preference(:'ref',:'pref',:'url');", {
      ref: reference,
      pref: providerId,
      url,
    });
  };
  const markUncertain: CheckoutDeps["markUncertain"] = async (reference) => {
    sql("SELECT fixture_reconciliation.mark_preference_uncertain(:'ref');", { ref: reference });
  };
  const loadBinding: WebhookDeps["loadBinding"] = async (reference) =>
    sql<Binding>(
      "SELECT jsonb_build_object('invoice',jsonb_build_object(" +
        "'id',b.id,'organizationId',b.organization_id,'subscriptionId',b.subscription_id," +
        "'contractId',t.contract_id,'currency',t.currency,'amountCents',(b.amount*100)::bigint," +
        "'status',b.status,'paymentId',b.gateway_payment_id)," +
        "'intent',jsonb_build_object('invoiceId',t.invoice_id,'organizationId',t.organization_id," +
        "'subscriptionId',t.subscription_id,'contractId',t.contract_id,'currency',t.currency," +
        "'amountCents',(t.amount*100)::bigint,'externalReference',t.reference," +
        "'provider','MERCADO_PAGO','environment',t.environment,'collectorId',t.collector," +
        "'expiresAt',(extract(epoch FROM t.expires_at)*1000)::bigint)) " +
        "FROM fixture_reconciliation.intents t JOIN public.neroxa_billing_records b " +
        "ON b.id=t.invoice_id WHERE t.reference=:'ref';",
      { ref: reference },
    );
  const reconcile: WebhookDeps["reconcile"] = async (reference, payment) =>
    sql(
      "SELECT to_jsonb(fixture_reconciliation.reconcile_initial(t.id,:'payment',:'ref'," +
        ":'amount'::numeric,:'currency',:'environment',:'collector',:'status',:'approved')) " +
        "FROM fixture_reconciliation.intents t WHERE t.reference=:'ref';",
      {
        ref: reference,
        payment: payment.id,
        amount: String(payment.amountCents / 100),
        currency: payment.currency,
        environment: payment.environment,
        collector: payment.collectorId,
        status: payment.status,
        approved: new Date(payment.approvedAt!).toISOString(),
      },
    );
  return {
    authenticate: async () => ({ organizationId: org }),
    reserve,
    savePreference,
    markUncertain,
    loadBinding,
    reconcile,
  };
}

function start(org: string, preference: typeof fetch) {
  const ports = makePorts(org);
  return createContractCheckout({
    accessToken: "TEST-fixture",
    notificationUrl: "https://fixture.invalid/webhook",
    returnUrl: "https://fixture.invalid/return",
    allowedCheckoutHosts: ["sandbox.mercadopago.com.br"],
    now: () => now,
    fetchPreference: preference,
    ...ports,
  });
}

function checkoutRequest(id: string) {
  return new Request("https://fixture.invalid/checkout", {
    method: "POST",
    body: JSON.stringify({ invoiceId: id }),
  });
}

function notification() {
  const ts = String(now / 1000);
  const digest = createHmac("sha256", secret)
    .update(`id:123;request-id:fixture-http;ts:${ts};`)
    .digest("hex");
  return new Request("https://fixture.invalid/webhook?data.id=123", {
    method: "POST",
    headers: { "x-signature": `ts=${ts},v1=${digest}`, "x-request-id": "fixture-http" },
  });
}

const fixtureDescribe = describe.skipIf(process.env.NEROXA_FIXTURE_HTTP !== "1");

fixtureDescribe("HTTP handlers with local PostgreSQL", () => {
  it("issues one preference, reconciles once, and preserves recurring price", async () => {
    const bill = newInvoice();
    let reference = "";
    const provider = vi.fn<typeof fetch>(async (_url, options) => {
      const payload = JSON.parse(String(options?.body));
      reference = payload.external_reference;
      const prices = payload.items.map((item: { unit_price: number }) => item.unit_price);
      expect(prices).toEqual([249.9, 149.9]);
      return Response.json({
        id: "integration-preference",
        external_reference: reference,
        sandbox_init_point: checkoutUrl,
      });
    });
    const checkout = start(bill.org, provider);
    expect((await checkout(checkoutRequest(bill.id))).status).toBe(200);
    expect((await checkout(checkoutRequest(bill.id))).status).toBe(200);
    expect(provider).toHaveBeenCalledTimes(1);
    const ports = makePorts(bill.org);
    const webhook = createContractPaymentWebhook({
      secret,
      accessToken: "TEST-fixture",
      environment: "TEST",
      collectorId: "987",
      now: () => now,
      fetchPayment: async () =>
        Response.json({
          id: 123,
          collector_id: 987,
          live_mode: false,
          external_reference: reference,
          currency_id: "BRL",
          transaction_amount: 399.8,
          transaction_amount_refunded: 0,
          status: "approved",
          status_detail: "accredited",
          date_approved: new Date(now + 1000).toISOString(),
        }),
      ...ports,
    });
    expect(await (await webhook(notification())).json()).toEqual({ result: "RECORDED" });
    expect(await (await webhook(notification())).json()).toEqual({ result: "ALREADY_RECORDED" });
    expect(
      sql(
        "SELECT jsonb_build_object('amount',b.amount,'price',s.price,'status',b.status," +
          "'receipts',(SELECT count(*) FROM fixture_reconciliation.receipts WHERE invoice_id=b.id)) " +
          "FROM public.neroxa_billing_records b JOIN public.neroxa_subscriptions s " +
          "ON s.id=b.subscription_id WHERE b.id=:'id';",
        { id: bill.id },
      ),
    ).toEqual({ amount: 399.8, price: 149.9, status: "PAID", receipts: 1 });
  }, 20000);

  it("rejects another organization before calling the gateway", async () => {
    const bill = newInvoice();
    const provider = vi.fn<typeof fetch>();
    const checkout = start("11111111-1111-4111-8111-111111111111", provider);
    expect((await checkout(checkoutRequest(bill.id))).status).toBe(503);
    expect(provider).not.toHaveBeenCalled();
  });

  it("persists uncertainty and blocks a second provider creation", async () => {
    const bill = newInvoice();
    const provider = vi.fn<typeof fetch>().mockRejectedValue(new Error("fixture timeout"));
    const checkout = start(bill.org, provider);
    expect((await checkout(checkoutRequest(bill.id))).status).toBe(503);
    expect((await checkout(checkoutRequest(bill.id))).status).toBe(409);
    expect(provider).toHaveBeenCalledTimes(1);
  });
});
