import { z } from "zod";
import {
  commercialActionSchema,
  commercialPayload,
  promissaoProposalScopeSchema,
  verifyContractInstrument,
  type verifiedCommercialClaims,
} from "./custom-commercial-transport";

const actions = {
  issue_contract: ["ISSUE", "issue_reviewed_contract"],
  review_contract: ["CUSTOMER", "review_customer_signature"],
  customer_sign: ["CUSTOMER", "sign_customer_contract"],
  review_provider_contract: ["PROVIDER", "review_provider_signature"],
  provider_sign: ["PROVIDER", "sign_provider_contract"],
} as const;

type Action = keyof typeof actions;
type Claims = ReturnType<typeof verifiedCommercialClaims>;
type Query = (sql: string, values: string[]) => Promise<{ rows: { receipt: unknown }[] }>;
const uuid = z.string().uuid();
const sha256 = z.string().regex(/^[a-f0-9]{64}$/);
const epoch = z
  .string()
  .regex(/^[0-9]{1,12}$/)
  .transform(Number)
  .pipe(z.number().int().positive());

const scopeSchema = z.object({
  contractId: uuid,
  proposalId: uuid,
  clientId: uuid,
  actorId: uuid,
  sessionId: uuid,
  customerId: uuid,
  providerId: uuid,
  hash: sha256,
  startsAt: epoch,
  expiresAt: epoch,
});
type Scope = z.infer<typeof scopeSchema>;

const packetSchema = z.object({
  contract_id: uuid,
  version: z.literal(1),
  title: z.string().min(1),
  number: z.string().min(1),
  issued_at: z.string().min(1),
  provider_legal_name: z.string().min(1),
  provider_tax_id: z.string().min(1),
  operational_acceptance_is_separate: z.literal(true),
  no_monthly_charge_before_acceptance: z.literal(true),
  proposal: z.object({
    id: uuid,
    client_id: uuid,
    version: z.literal(1),
    commercial_model: z.literal("SUBSCRIPTION"),
    currency: z.literal("BRL"),
    period: z.literal("MONTHLY"),
    recurring: z.literal(99.9),
    setup: z.literal(149.9),
    maintenance: z.null(),
    scope_version: z.literal(1),
    scope: promissaoProposalScopeSchema,
    recurring_start: z.literal("AFTER_DOCUMENTED_OPERATIONAL_ACCEPTANCE"),
    setup_charge: z.literal("SEPARATE_AS_SIGNED"),
  }),
  instrument: z.object({
    body: z.string().min(100).max(24000),
    version: z.literal(1),
    sha256,
  }),
});

const reviewReceipt = z
  .object({
    document: z.record(z.string(), z.unknown()),
    signingAvailable: z.boolean(),
    signature_status: z.enum(["PENDING_CUSTOMER", "PENDING_NEROXA", "SIGNED"]),
    contract_status: z.literal("DRAFT"),
    billing_started: z.literal(false),
  })
  .strict();

const signReceipt = z
  .object({
    ok: z.literal(true),
    contract_id: uuid,
    version: z.literal(1),
    sha256,
    party: z.enum(["CUSTOMER", "NEROXA"]),
    signature_status: z.enum(["PENDING_NEROXA", "SIGNED"]),
    contract_status: z.literal("DRAFT"),
    billing_started: z.literal(false),
  })
  .strict();

async function checkPacket(raw: unknown, scope: Scope) {
  const packet = packetSchema.parse(raw);
  if (
    packet.contract_id !== scope.contractId ||
    packet.proposal.id !== scope.proposalId ||
    packet.proposal.client_id !== scope.clientId ||
    packet.instrument.sha256 !== scope.hash
  ) {
    throw new Error("Instrumento contratual não autorizado.");
  }
  await verifyContractInstrument(packet.instrument, packet.version);
}

// Review candidate only. No handler, SQL grant or runtime binding calls this module yet.
// The proposed private wrappers must independently validate the same authorization.
export async function executePrivateSignatureStage(
  request: Request,
  raw: unknown,
  claims: Claims,
  env: Record<string, string | undefined>,
  query: Query,
  now = Math.floor(Date.now() / 1000),
) {
  const input = commercialActionSchema.parse(raw);
  const action = input.action;
  if (!Object.prototype.hasOwnProperty.call(actions, action) || !("id" in input)) {
    throw new Error("Etapa de assinatura indisponível.");
  }
  const [stage, rpc] = actions[action as Action];
  const prefix = "NEROXA_SIGNATURE_" + stage + "_";
  const scope = scopeSchema.safeParse({
    contractId: env["NEROXA_CONTRACT_DRAFT_ID"],
    proposalId: env["NEROXA_PROPOSAL_ONLY_ID"],
    clientId: env["NEROXA_PROPOSAL_ONLY_CLIENT_ID"],
    actorId: env[prefix + "ACTOR_ID"],
    sessionId: env[prefix + "SESSION_ID"],
    customerId: env["NEROXA_SIGNATURE_CUSTOMER_ACTOR_ID"],
    providerId: env["NEROXA_SIGNATURE_PROVIDER_ACTOR_ID"],
    hash: env["NEROXA_INSTRUMENT_SHA256"],
    startsAt: env[prefix + "STARTS_AT"],
    expiresAt: env[prefix + "EXPIRES_AT"],
  });
  const origin =
    stage === "CUSTOMER" ? "https://propostas.neroxa.ia.br" : "https://master.neroxa.ia.br";
  if (
    env["NEROXA_CUSTOM_COMMERCIAL_ENABLED"] !== "true" ||
    env["NEROXA_PROPOSAL_ONLY_ENABLED"] !== "true" ||
    env["NEROXA_PROMISSAO_TRANSPORT_ENABLED"] !== "true" ||
    env[prefix + "ENABLED"] !== "true" ||
    request.method !== "POST" ||
    new URL(request.url).origin !== origin ||
    request.headers.get("origin") !== origin ||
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
    claims.sub !== scope.data.actorId ||
    claims.session_id !== scope.data.sessionId ||
    scope.data.customerId === scope.data.providerId ||
    scope.data.actorId !== (stage === "CUSTOMER" ? scope.data.customerId : scope.data.providerId) ||
    input.id !== scope.data.contractId
  ) {
    throw new Error("Etapa de assinatura indisponível.");
  }
  const auth = scope.data;
  const payload = commercialPayload(input);
  if (action === "customer_sign" || action === "provider_sign") {
    await checkPacket(JSON.parse(input.expected), auth);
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
  const sql =
    "select neroxa_promissao_transport." +
    rpc +
    "($1::jsonb,$2::uuid,$3::uuid,$4::jsonb) as receipt";
  const result = await query(sql, [
    JSON.stringify(safeClaims),
    auth.contractId,
    auth.clientId,
    JSON.stringify(payload),
  ]);
  if (result.rows.length !== 1) throw new Error("Operação sem recibo confirmado.");
  const receipt = result.rows[0]?.receipt;
  if (action === "customer_sign" || action === "provider_sign") {
    const signed = signReceipt.parse(receipt);
    if (
      signed.contract_id !== auth.contractId ||
      signed.sha256 !== auth.hash ||
      signed.party !== (stage === "CUSTOMER" ? "CUSTOMER" : "NEROXA") ||
      (stage === "PROVIDER" && signed.signature_status !== "SIGNED")
    ) {
      throw new Error("Assinatura não confirmada.");
    }
    return signed;
  }
  const review = reviewReceipt.parse(receipt);
  await checkPacket(review.document, auth);
  if (
    (stage === "ISSUE" &&
      (review.signingAvailable || review.signature_status !== "PENDING_CUSTOMER")) ||
    (review.signingAvailable &&
      review.signature_status !== (stage === "CUSTOMER" ? "PENDING_CUSTOMER" : "PENDING_NEROXA"))
  ) {
    throw new Error("Estado de assinatura não confirmado.");
  }
  return review;
}
