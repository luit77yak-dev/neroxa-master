import type { CommercialContract, CommercialProposal } from "./types";

type Terms = Pick<
  CommercialProposal,
  | "client_id"
  | "plan_id"
  | "system_id"
  | "commercial_model"
  | "billing_period"
  | "setup_value"
  | "recurring_value"
  | "maintenance_value"
  | "currency"
>;
type DraftContract = Terms &
  Pick<CommercialContract, "proposal_id" | "status" | "signature_status">;
type AcceptedProposal = Terms & Pick<CommercialProposal, "id" | "status">;

// PostgreSQL numeric(12,2): maximum 9,999,999,999.99 BRL.
const MAX_BILLING_CENTS = 999_999_999_999;

function cents(value: number | null, label: string): number {
  if (typeof value !== "number" || !Number.isFinite(value) || value < 0) {
    throw new Error(`Valor inválido: ${label}.`);
  }
  const rounded = Math.round(value * 100);
  if (
    !Number.isSafeInteger(rounded) ||
    rounded / 100 !== value ||
    rounded > MAX_BILLING_CENTS
  ) {
    throw new Error(`Precisão monetária inválida: ${label}.`);
  }
  return rounded;
}

function validateMonthlyAmounts(contract: DraftContract, proposal: AcceptedProposal) {
  if (
    proposal.status !== "ACCEPTED" ||
    !proposal.id ||
    !proposal.client_id ||
    !proposal.plan_id ||
    !proposal.system_id ||
    contract.proposal_id !== proposal.id ||
    contract.client_id !== proposal.client_id ||
    contract.plan_id !== proposal.plan_id ||
    contract.system_id !== proposal.system_id
  ) {
    throw new Error("Contrato sem vínculo íntegro com a proposta aceita.");
  }
  for (const terms of [proposal, contract]) {
    if (
      terms.commercial_model !== "SUBSCRIPTION" ||
      terms.billing_period !== "MONTHLY" ||
      terms.currency !== "BRL" ||
      (terms.maintenance_value !== null && terms.maintenance_value !== 0)
    ) {
      throw new Error("Condições incompatíveis com o modelo mensal V1.");
    }
  }
  const setupCents = cents(proposal.setup_value, "implantação");
  const monthlyCents = cents(proposal.recurring_value, "mensalidade");
  if (
    cents(contract.setup_value, "implantação do contrato") !== setupCents ||
    cents(contract.recurring_value, "mensalidade do contrato") !== monthlyCents
  ) {
    throw new Error("Os valores do contrato divergem da proposta aceita.");
  }
  if (monthlyCents === 0) throw new Error("Mensalidade precisa ser positiva.");
  const firstPaymentCents = setupCents + monthlyCents;
  if (!Number.isSafeInteger(firstPaymentCents) || firstPaymentCents > MAX_BILLING_CENTS) {
    throw new Error("Primeiro pagamento fora do intervalo suportado.");
  }
  return { setupCents, monthlyCents, firstPaymentCents, currency: "BRL" as const };
}

/** Internal preview, not an invoice or authorization. */
export function prepareMonthlyDraftAmounts(contract: DraftContract, proposal: AcceptedProposal) {
  if (contract.status !== "DRAFT" || contract.signature_status !== "NOT_SENT") {
    throw new Error("Somente rascunhos ainda não enviados.");
  }
  return validateMonthlyAmounts(contract, proposal);
}

/** Pure reference for future server-side validation; never activates or creates a charge. */
export function prepareSignedMonthlyBilling(contract: DraftContract, proposal: AcceptedProposal) {
  if (contract.status !== "DRAFT" || contract.signature_status !== "SIGNED") {
    throw new Error("Somente contratos assinados e ainda não ativados.");
  }
  const amounts = validateMonthlyAmounts(contract, proposal);
  return {
    ...amounts,
    firstInvoiceCents: amounts.firstPaymentCents,
    renewalInvoiceCents: amounts.monthlyCents,
  };
}
