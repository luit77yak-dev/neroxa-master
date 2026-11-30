// Closed UI contract: the host must come from a separately admitted deployment.
import { canPerform } from "@/features/master/permissions";
import type { NeroxaPlatformRole } from "@/features/master/clients/services";
import { issueOrdersPaymentLink } from "./private-finance-transport";
import { paymentLinkReview } from "./orders-checkout-review";
import type { Invoice } from "./types";

export function canIssueOrdersPaymentReview(role: NeroxaPlatformRole | null, invoice: Invoice) {
  return (
    canPerform(role, "manageFinance") &&
    (invoice.status === "PENDING" || invoice.status === "OVERDUE") &&
    invoice.subscription_id !== null &&
    invoice.contract?.status === "ACTIVE" &&
    Number.isFinite(invoice.total_amount) &&
    invoice.total_amount > 0 &&
    invoice.gateway_payment_id === null &&
    invoice.gateway_event_id === null &&
    (invoice.gateway_provider === null || invoice.gateway_provider === "MERCADO_PAGO")
  );
}

export async function issueOrdersPaymentReview(
  role: NeroxaPlatformRole | null,
  invoice: Invoice,
  admittedOrigin: string | null,
) {
  if (!admittedOrigin || !canIssueOrdersPaymentReview(role, invoice) || !invoice.subscription_id)
    throw new Error("Emissão ainda indisponível.");
  // Validate the destination before any mutation. This is not a runtime admission verifier.
  paymentLinkReview(admittedOrigin, "0".repeat(64));
  const receipt = await issueOrdersPaymentLink(invoice.id, {
    organizationId: invoice.client_id,
    subscriptionId: invoice.subscription_id,
  });
  return {
    url: paymentLinkReview(admittedOrigin, receipt.token),
    expiresAt: receipt.expiresAt,
  };
}
