import { z } from "zod";
import {
  resolveProposalStageId,
  verifyProposalStageDraftReceipt,
  verifyProposalStageSentReceipt,
  type commercialActionSchema,
  type verifiedCommercialClaims,
} from "./custom-commercial-transport";

type Input = z.infer<typeof commercialActionSchema>;
type Claims = ReturnType<typeof verifiedCommercialClaims>;
type Query = (sql: string, values: string[]) => Promise<{ rows: { receipt: unknown }[] }>;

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
  startsAt: epoch,
  expiresAt: epoch,
});

const createSql =
  "select neroxa_promissao_transport.create_draft($1::jsonb,$2::uuid,$3::uuid) as receipt";
const sendSql =
  "select neroxa_promissao_transport.send_proposal($1::jsonb,$2::uuid,$3::uuid) as receipt";

export async function executePrivateProposalAction(
  request: Request,
  input: Input,
  claims: Claims,
  env: Record<string, string | undefined>,
  query: Query,
  now = Math.floor(Date.now() / 1000),
) {
  const scope = scopeSchema.safeParse({
    operatorId: env["NEROXA_PROMISSAO_OPERATOR_ID"],
    sessionId: env["NEROXA_PROMISSAO_SESSION_ID"],
    proposalId: env["NEROXA_PROPOSAL_ONLY_ID"],
    clientId: env["NEROXA_PROPOSAL_ONLY_CLIENT_ID"],
    startsAt: env["NEROXA_PROMISSAO_STARTS_AT"],
    expiresAt: env["NEROXA_PROMISSAO_EXPIRES_AT"],
  });
  if (
    env["NEROXA_PROMISSAO_TRANSPORT_ENABLED"] !== "true" ||
    env["NEROXA_CUSTOM_COMMERCIAL_ENABLED"] !== "true" ||
    env["NEROXA_PROPOSAL_ONLY_ENABLED"] !== "true" ||
    request.method !== "POST" ||
    new URL(request.url).origin !== "https://master.neroxa.ia.br" ||
    request.headers.get("origin") !== "https://master.neroxa.ia.br" ||
    !scope.success ||
    !Number.isSafeInteger(now) ||
    now < scope.data.startsAt ||
    now >= scope.data.expiresAt ||
    claims.exp <= now ||
    claims.aal !== "aal2" ||
    claims.role !== "authenticated" ||
    claims.aud !== "authenticated" ||
    claims.iss !== "https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1" ||
    claims.sub !== scope.data.operatorId ||
    claims.session_id !== scope.data.sessionId ||
    (input.action !== "create_proposal_draft" && input.action !== "send_proposal")
  ) {
    throw new Error("Operação comercial indisponível.");
  }
  const pid = resolveProposalStageId(input, { enabled: true, ...scope.data });
  const safeClaims = {
    sub: claims.sub,
    session_id: claims.session_id,
    role: claims.role,
    aud: claims.aud,
    iss: claims.iss,
    aal: claims.aal,
    exp: claims.exp,
  };
  const result = await query(input.action === "create_proposal_draft" ? createSql : sendSql, [
    JSON.stringify(safeClaims),
    pid,
    scope.data.clientId,
  ]);
  if (result.rows.length !== 1) throw new Error("Operação sem recibo confirmado.");
  const receipt = result.rows[0]?.receipt;
  return input.action === "create_proposal_draft"
    ? verifyProposalStageDraftReceipt(receipt, scope.data.clientId, pid)
    : verifyProposalStageSentReceipt(receipt, pid);
}
