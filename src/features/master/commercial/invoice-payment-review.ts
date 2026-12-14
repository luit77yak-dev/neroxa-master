// Offline reference: all arguments must come from authorized server reads.
// No provider calls, payment confirmation, persistence or access grants occur here.
type Invoice = {
  id: string;
  organizationId: string;
  subscriptionId: string;
  contractId: string;
  currency: "BRL";
  amountCents: number;
  status: "PENDING" | "OVERDUE" | "PAID" | "CANCELLED" | "REFUNDED";
  paymentId: string | null;
};

type Intent = {
  invoiceId: string;
  organizationId: string;
  subscriptionId: string;
  contractId: string;
  currency: "BRL";
  amountCents: number;
  externalReference: string;
  provider: "MERCADO_PAGO";
  environment: "TEST" | "LIVE";
  collectorId: string;
  expiresAt: number;
};

type ProviderPayment = {
  id: string;
  externalReference: string;
  currency: string;
  amountCents: number;
  status: string;
  environment: "TEST" | "LIVE";
  collectorId: string;
  approvedAt: number | null;
};

const validCents = (value: number) =>
  Number.isSafeInteger(value) && value > 0 && value <= 999_999_999_999;

const present = (value: string) => Boolean(value.trim()) && value === value.trim();

export function reviewInvoicePayment(invoice: Invoice, intent: Intent, payment: ProviderPayment) {
  if (
    !present(invoice.id) ||
    !present(invoice.organizationId) ||
    !present(invoice.subscriptionId) ||
    !present(invoice.contractId) ||
    !present(intent.externalReference) ||
    !present(intent.collectorId) ||
    !present(payment.id) ||
    invoice.id !== intent.invoiceId ||
    invoice.organizationId !== intent.organizationId ||
    invoice.subscriptionId !== intent.subscriptionId ||
    invoice.contractId !== intent.contractId
  ) {
    throw new Error("Vínculo financeiro inválido.");
  }

  if (
    intent.provider !== "MERCADO_PAGO" ||
    intent.environment !== payment.environment ||
    intent.collectorId !== payment.collectorId ||
    intent.externalReference !== payment.externalReference ||
    invoice.currency !== "BRL" ||
    intent.currency !== invoice.currency ||
    payment.currency !== invoice.currency ||
    !validCents(invoice.amountCents) ||
    invoice.amountCents !== intent.amountCents ||
    invoice.amountCents !== payment.amountCents
  ) {
    throw new Error("Pagamento divergente da fatura.");
  }

  if (payment.status !== "APPROVED") {
    return "REVIEW_NON_APPROVED" as const;
  }

  if (invoice.status === "PAID") {
    if (invoice.paymentId === payment.id) return "ALREADY_RECORDED" as const;
    throw new Error("Fatura já conciliada com outro pagamento.");
  }

  if (
    !["PENDING", "OVERDUE"].includes(invoice.status) ||
    invoice.paymentId !== null ||
    payment.approvedAt === null ||
    !Number.isSafeInteger(payment.approvedAt) ||
    !Number.isSafeInteger(intent.expiresAt) ||
    payment.approvedAt <= 0 ||
    payment.approvedAt > intent.expiresAt
  ) {
    throw new Error("Pagamento exige revisão manual.");
  }

  // This is only eligibility. The server must lock/re-read and reconcile atomically.
  return "ELIGIBLE_FOR_ATOMIC_RECONCILIATION" as const;
}
