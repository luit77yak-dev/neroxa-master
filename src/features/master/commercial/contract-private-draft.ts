import { z } from "zod";
import { type verifiedCommercialClaims } from "./custom-commercial-transport";

export const contractDraftActionSchema = z
  .object({ id: z.string().uuid(), clientId: z.string().uuid() })
  .strict();

const epoch = z
  .string()
  .regex(/^[0-9]{1,12}$/)
  .transform(Number)
  .pipe(z.number().int().positive());

const scopeSchema = z.object({
  operatorId: z.string().uuid(),
  sessionId: z.string().uuid(),
  proposalId: z.string().uuid(),
  clientId: z.string().uuid(),
  contractId: z.string().uuid(),
  startsAt: epoch,
  expiresAt: epoch,
});

const receiptSchema = z
  .object({
    id: z.string().uuid(),
    proposal_id: z.string().uuid(),
    client_id: z.string().uuid(),
    status: z.literal("DRAFT"),
    signature_status: z.literal("NOT_SENT"),
    version: z.literal(1),
    billing_started: z.literal(false),
  })
  .strict();

export function verifyContractDraftReceipt(
  raw: unknown,
  input: z.infer<typeof contractDraftActionSchema>,
  expectedContractId?: string,
) {
  const receipt = receiptSchema.parse(raw);
  if (
    receipt.proposal_id !== input.id ||
    receipt.client_id !== input.clientId ||
    (expectedContractId !== undefined && receipt.id !== expectedContractId)
  ) {
    throw new Error("Rascunho contratual não confirmado.");
  }
  return receipt;
}

type Query = (sql: string, values: string[]) => Promise<{ rows: { receipt: unknown }[] }>;

const draftSql =
  "select neroxa_preacceptance.create_contract_draft_v1($1::jsonb,$2::uuid,$3::uuid) as receipt";

// A separate, closed-by-default stage; never use the proposal or legacy dispatcher.
export async function executePrivateContractDraft(
  request: Request,
  raw: z.infer<typeof contractDraftActionSchema>,
  claims: ReturnType<typeof verifiedCommercialClaims>,
  env: Record<string, string | undefined>,
  query: Query,
  now = Math.floor(Date.now() / 1000),
) {
  const input = contractDraftActionSchema.parse(raw);
  const scope = scopeSchema.safeParse({
    operatorId: env["NEROXA_CONTRACT_DRAFT_OPERATOR_ID"],
    sessionId: env["NEROXA_CONTRACT_DRAFT_SESSION_ID"],
    proposalId: env["NEROXA_CONTRACT_DRAFT_PROPOSAL_ID"],
    clientId: env["NEROXA_CONTRACT_DRAFT_CLIENT_ID"],
    contractId: env["NEROXA_CONTRACT_DRAFT_ID"],
    startsAt: env["NEROXA_CONTRACT_DRAFT_STARTS_AT"],
    expiresAt: env["NEROXA_CONTRACT_DRAFT_EXPIRES_AT"],
  });
  if (
    env["NEROXA_CONTRACT_DRAFT_ENABLED"] !== "true" ||
    env["NEROXA_PROMISSAO_TRANSPORT_ENABLED"] !== "true" ||
    env["NEROXA_CUSTOM_COMMERCIAL_ENABLED"] !== "true" ||
    env["NEROXA_PROPOSAL_ONLY_ENABLED"] !== "true" ||
    request.method !== "POST" ||
    new URL(request.url).origin !== "https://master.neroxa.ia.br" ||
    request.headers.get("origin") !== "https://master.neroxa.ia.br" ||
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
    input.id !== scope.data.proposalId ||
    input.clientId !== scope.data.clientId ||
    input.id !== env["NEROXA_PROPOSAL_ONLY_ID"] ||
    input.clientId !== env["NEROXA_PROPOSAL_ONLY_CLIENT_ID"]
  ) {
    throw new Error("Rascunho contratual indisponível.");
  }
  const safeClaims = {
    sub: claims.sub,
    session_id: claims.session_id,
    role: claims.role,
    aud: claims.aud,
    iss: claims.iss,
    aal: claims.aal,
    exp: claims.exp,
  };
  const result = await query(draftSql, [JSON.stringify(safeClaims), input.id, input.clientId]);
  if (result.rows.length !== 1) throw new Error("Rascunho contratual não confirmado.");
  return verifyContractDraftReceipt(result.rows[0]?.receipt, input, scope.data.contractId);
}
