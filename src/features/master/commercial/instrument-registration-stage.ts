import { z } from "zod";
import {
  type instrumentRegistrationSchema,
  promissaoProposalScopeSchema,
  type verifiedCommercialClaims,
} from "./custom-commercial-transport";
import type { CommercialContract, CommercialProposal } from "./types";

const epoch = z
  .string()
  .regex(/^[0-9]{1,12}$/)
  .transform(Number)
  .pipe(z.number().int().positive());

const registrationScope = z.object({
  contractId: z.string().uuid(),
  operatorId: z.string().uuid(),
  sessionId: z.string().uuid(),
  sha256: z.string().regex(/^[a-f0-9]{64}$/),
  startsAt: epoch,
  expiresAt: epoch,
});

const masterOrigin = "https://master.neroxa.ia.br";

// The proposal-only fence stays on. The database must separately authorize the exact document.
export function assertInstrumentRegistrationStage(
  request: Request,
  input: z.infer<typeof instrumentRegistrationSchema>,
  claims: ReturnType<typeof verifiedCommercialClaims>,
  env: Record<string, string | undefined>,
  now = Math.floor(Date.now() / 1000),
) {
  const scope = registrationScope.safeParse({
    contractId: env["NEROXA_CONTRACT_DRAFT_ID"],
    operatorId: env["NEROXA_INSTRUMENT_OPERATOR_ID"],
    sessionId: env["NEROXA_INSTRUMENT_SESSION_ID"],
    sha256: env["NEROXA_INSTRUMENT_SHA256"],
    startsAt: env["NEROXA_INSTRUMENT_STARTS_AT"],
    expiresAt: env["NEROXA_INSTRUMENT_EXPIRES_AT"],
  });
  if (
    env["NEROXA_CUSTOM_COMMERCIAL_ENABLED"] !== "true" ||
    env["NEROXA_PROPOSAL_ONLY_ENABLED"] !== "true" ||
    env["NEROXA_INSTRUMENT_REGISTRATION_ENABLED"] !== "true" ||
    request.method !== "POST" ||
    new URL(request.url).origin !== masterOrigin ||
    request.headers.get("origin") !== masterOrigin ||
    !scope.success ||
    !Number.isSafeInteger(now) ||
    scope.data.expiresAt - scope.data.startsAt > 86400 ||
    now < scope.data.startsAt ||
    now >= scope.data.expiresAt ||
    claims.exp <= now ||
    claims.aal !== "aal2" ||
    claims.role !== "authenticated" ||
    claims.aud !== "authenticated" ||
    claims.iss !== "https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1" ||
    claims.sub !== scope.data.operatorId ||
    claims.session_id !== scope.data.sessionId ||
    input.id !== scope.data.contractId ||
    input.version !== 1 ||
    input.sha256 !== scope.data.sha256
  ) {
    throw new Error("Registro do instrumento ainda indisponível.");
  }
}

type Terms = Pick<
  CommercialContract,
  | "client_id"
  | "plan_id"
  | "system_id"
  | "commercial_model"
  | "billing_period"
  | "currency"
  | "setup_value"
  | "recurring_value"
  | "maintenance_value"
  | "custom_scope"
  | "custom_scope_version"
>;

function hasPromissaoTerms(terms: Terms) {
  return (
    terms.custom_scope_version === 1 &&
    promissaoProposalScopeSchema.safeParse(terms.custom_scope).success &&
    terms.commercial_model === "SUBSCRIPTION" &&
    terms.billing_period === "MONTHLY" &&
    terms.currency === "BRL" &&
    terms.setup_value === 149.9 &&
    terms.recurring_value === 99.9 &&
    (terms.maintenance_value === null || terms.maintenance_value === 0)
  );
}

// Presentation guard only. Neither this nor the visible button is a database permission.
export function mayPreparePromissaoInstrument(
  contract: Terms &
    Pick<CommercialContract, "proposal_id" | "status" | "signature_status" | "version">,
  proposal: (Terms & Pick<CommercialProposal, "id" | "status">) | undefined,
) {
  return (
    !!proposal &&
    contract.proposal_id === proposal.id &&
    proposal.status === "ACCEPTED" &&
    contract.status === "DRAFT" &&
    contract.signature_status === "NOT_SENT" &&
    contract.version === 1 &&
    contract.client_id === proposal.client_id &&
    !!contract.plan_id &&
    contract.plan_id === proposal.plan_id &&
    !!contract.system_id &&
    contract.system_id === proposal.system_id &&
    contract.maintenance_value === proposal.maintenance_value &&
    hasPromissaoTerms(contract) &&
    hasPromissaoTerms(proposal)
  );
}
