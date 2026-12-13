import type { CommercialContract } from "./types";

type SignatureFields = Pick<
  CommercialContract,
  | "signature_status"
  | "customer_signer_name"
  | "customer_signed_at"
  | "neroxa_signer_name"
  | "neroxa_signed_at"
>;

function party(name: string | null, signedAt: string | null) {
  const hasName = Boolean(name?.trim());
  const hasDate = Boolean(signedAt && Number.isFinite(Date.parse(signedAt)));
  return {
    complete: hasName && hasDate,
    partial: (hasName || Boolean(signedAt)) && !(hasName && hasDate),
  };
}

/** Display consistency only. Does not attest identity, instrument hash or signature validity. */
export function reviewSignatureDisplay(contract: SignatureFields) {
  const customer = party(contract.customer_signer_name, contract.customer_signed_at);
  const provider = party(contract.neroxa_signer_name, contract.neroxa_signed_at);
  const status = contract.signature_status;
  const inconsistent =
    customer.partial ||
    provider.partial ||
    (status === "SIGNED" && (!customer.complete || !provider.complete)) ||
    (status === "PENDING_NEROXA" && (!customer.complete || provider.complete)) ||
    ((status === "NOT_SENT" || status === "PENDING_CUSTOMER") &&
      (customer.complete || provider.complete));
  return { customer, provider, inconsistent };
}
