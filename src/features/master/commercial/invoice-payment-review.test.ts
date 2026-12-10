import { describe, expect, it } from "vitest";
import { reviewInvoicePayment } from "./invoice-payment-review";

const invoice = {
  id: "invoice-a",
  organizationId: "org-a",
  subscriptionId: "subscription-a",
  contractId: "contract-a",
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
  currency: "BRL",
  amountCents: invoice.amountCents,
  externalReference: "fixture-reference",
  provider: "MERCADO_PAGO",
  environment: "TEST",
  collectorId: "fixture-collector",
  expiresAt: 2000,
} as const;

const payment = {
  id: "payment-a",
  externalReference: intent.externalReference,
  currency: "BRL",
  amountCents: invoice.amountCents,
  status: "APPROVED",
  environment: "TEST",
  collectorId: intent.collectorId,
  approvedAt: 1000,
} as const;

describe("contract-bound payment review", () => {
  it("permits only eligibility for atomic reconciliation", () => {
    expect(reviewInvoicePayment(invoice, intent, payment)).toBe(
      "ELIGIBLE_FOR_ATOMIC_RECONCILIATION",
    );
  });

  it.each([
    { invoiceId: "other" },
    { organizationId: "other" },
    { subscriptionId: "other" },
    { contractId: "other" },
    { amountCents: 14990 },
    { externalReference: "other" },
  ])("rejects divergent intent: %j", (extra) => {
    expect(() => reviewInvoicePayment(invoice, { ...intent, ...extra }, payment)).toThrow();
  });

  it.each([
    { amountCents: 14990 },
    { amountCents: 74980 },
    { amountCents: NaN },
    { currency: "USD" },
    { externalReference: "other" },
    { collectorId: "other" },
    { approvedAt: null },
    { approvedAt: 2001 },
  ])("rejects divergent payment: %j", (extra) => {
    expect(() => reviewInvoicePayment(invoice, intent, { ...payment, ...extra })).toThrow();
  });

  it("rejects payment from a different provider environment", () => {
    expect(() =>
      reviewInvoicePayment(invoice, intent, { ...payment, environment: "LIVE" }),
    ).toThrow();
  });

  it.each(["PENDING", "REJECTED", "REFUNDED", "CHARGED_BACK"])(
    "does not approve status %s",
    (status) => {
      expect(reviewInvoicePayment(invoice, intent, { ...payment, status })).toBe(
        "REVIEW_NON_APPROVED",
      );
    },
  );

  it("recognizes the already recorded payment without another write", () => {
    expect(
      reviewInvoicePayment({ ...invoice, status: "PAID", paymentId: payment.id }, intent, payment),
    ).toBe("ALREADY_RECORDED");
  });

  it("rejects a different payment on a paid invoice", () => {
    expect(() =>
      reviewInvoicePayment({ ...invoice, status: "PAID", paymentId: "other" }, intent, payment),
    ).toThrow();
  });

  it.each(["CANCELLED", "REFUNDED"] as const)("rejects closed invoice %s", (status) => {
    expect(() => reviewInvoicePayment({ ...invoice, status }, intent, payment)).toThrow();
  });
});
