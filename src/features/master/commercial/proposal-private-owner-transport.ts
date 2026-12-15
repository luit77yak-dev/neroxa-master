import { z } from "zod";
import {
  commercialPayload,
  promissaoProposalNotes,
  promissaoProposalScopeSchema,
  resolveProposalStageId,
  type commercialActionSchema,
  type verifiedCommercialClaims,
} from "./custom-commercial-transport";
import { allowOwnerProposalRequest } from "./proposal-owner-surface";
import { completedProposalReview } from "./proposal-review-receipt";

type Input = z.infer<typeof commercialActionSchema>;
type Claims = ReturnType<typeof verifiedCommercialClaims>;
type Query = (sql: string, values: string[]) => Promise<{ rows: { receipt: unknown }[] }>;

const epoch = z
  .string()
  .regex(/^[0-9]{1,12}$/)
  .transform(Number)
  .pipe(z.number().int().positive());
const scopeSchema = z.object({
  owner: z.string().uuid(),
  session: z.string().uuid().optional(),
  sessionPolicy: z.literal("VALID_OWNER_SESSION").optional(),
  proposalId: z.string().uuid(),
  clientId: z.string().uuid(),
  startsAt: epoch,
  expiresAt: epoch,
});
const documentSchema = z
  .object({
    id: z.string().uuid(),
    client_id: z.string().uuid(),
    plan_id: z.string().uuid(),
    system_id: z.string().uuid(),
    version: z.literal(1),
    title: z.literal("Promissão — Food Personalizado"),
    notes: z.literal(promissaoProposalNotes),
    valid_until: z.string().regex(/^\d{4}-\d{2}-\d{2}$/),
    commercial_model: z.literal("SUBSCRIPTION"),
    period: z.literal("MONTHLY"),
    currency: z.literal("BRL"),
    recurring: z.literal(99.9),
    setup: z.literal(149.9),
    maintenance: z.null(),
    scope: promissaoProposalScopeSchema,
    scope_version: z.literal(1),
    recurring_start: z.literal("AFTER_DOCUMENTED_OPERATIONAL_ACCEPTANCE"),
    setup_charge: z.literal("SEPARATE_AS_SIGNED"),
  })
  .strict();
const decisionReceipt = z.object({ ok: z.literal(true) }).strict();

function document(raw: unknown, pid: string, org: string) {
  const doc = documentSchema.parse(raw);
  if (doc.id !== pid || doc.client_id !== org) throw new Error("Proposta não confirmada.");
  return doc;
}

export async function executePrivateOwnerProposalAction(
  request: Request,
  input: Input,
  claims: Claims,
  env: Record<string, string | undefined>,
  query: Query,
  now = Math.floor(Date.now() / 1000),
) {
  const scope = scopeSchema.safeParse({
    owner: env.NEROXA_PROMISSAO_OWNER_ID,
    session: env.NEROXA_PROMISSAO_OWNER_SESSION_ID,
    sessionPolicy: env.NEROXA_PROMISSAO_OWNER_SESSION_POLICY,
    proposalId: env.NEROXA_PROPOSAL_ONLY_ID,
    clientId: env.NEROXA_PROPOSAL_ONLY_CLIENT_ID,
    startsAt: env.NEROXA_PROMISSAO_OWNER_STARTS_AT,
    expiresAt: env.NEROXA_PROMISSAO_OWNER_EXPIRES_AT,
  });
  if (
    env.NEROXA_PROMISSAO_OWNER_TRANSPORT_ENABLED !== "true" ||
    env.NEROXA_CUSTOM_COMMERCIAL_ENABLED !== "true" ||
    env.NEROXA_PROPOSAL_ONLY_ENABLED !== "true" ||
    request.method !== "POST" ||
    !allowOwnerProposalRequest(request, {
      enabled: env.NEROXA_OWNER_PROPOSAL_ENABLED === "true",
      actionPath: env.NEROXA_OWNER_PROPOSAL_ACTION_PATH,
    }) ||
    !scope.success ||
    !Number.isSafeInteger(now) ||
    now < scope.data.startsAt ||
    now >= scope.data.expiresAt ||
    scope.data.expiresAt - scope.data.startsAt > 86400 ||
    claims.exp <= now ||
    !Number.isSafeInteger(claims.exp) ||
    claims.role !== "authenticated" ||
    claims.aud !== "authenticated" ||
    claims.iss !== "https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1" ||
    (claims.aal !== "aal1" && claims.aal !== "aal2") ||
    claims.sub !== scope.data.owner ||
    !z.string().uuid().safeParse(claims.session_id).success ||
    (scope.data.sessionPolicy === "VALID_OWNER_SESSION"
      ? scope.data.session !== undefined
      : !scope.data.session || claims.session_id !== scope.data.session) ||
    (input.action !== "review_proposal" && input.action !== "decide_proposal")
  )
    throw new Error("Canal comercial indisponível.");
  const pid = resolveProposalStageId(input, { enabled: true, ...scope.data });
  const org = scope.data.clientId;
  const safeClaims = {
    sub: claims.sub,
    session_id: claims.session_id,
    role: claims.role,
    aud: claims.aud,
    iss: claims.iss,
    aal: claims.aal,
    exp: claims.exp,
  };
  const args = [JSON.stringify(safeClaims), pid, org];
  let sql =
    "select neroxa_promissao_transport.review_proposal($1::jsonb,$2::uuid,$3::uuid) as receipt";
  if (input.action === "decide_proposal") {
    const payload = commercialPayload(input);
    if (input.confirmed !== true) throw new Error("Confirmação necessária.");
    document(JSON.parse(input.expected), pid, org);
    args.push(JSON.stringify(payload));
    sql =
      "select neroxa_promissao_transport.decide_proposal($1::jsonb,$2::uuid,$3::uuid,$4::jsonb) as receipt";
  }
  const result = await query(sql, args);
  if (result.rows.length !== 1) throw new Error("Operação sem recibo confirmado.");
  if (input.action !== "review_proposal") return decisionReceipt.parse(result.rows[0].receipt);
  const receipt = result.rows[0].receipt;
  const completed = completedProposalReview(receipt);
  return completed
    ? { ...completed, document: document(completed.document, pid, org) }
    : document(receipt, pid, org);
}
