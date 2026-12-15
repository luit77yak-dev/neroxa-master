import { z } from "zod";

const base = { id: z.string().uuid() };
const expected = z.string().min(2).max(60000);
const name = z.string().trim().min(3).max(300);

export const commercialActionSchema = z.discriminatedUnion("action", [
  z.object({ clientId: z.string().uuid(), action: z.literal("create_proposal_draft") }).strict(),
  z.object({ ...base, action: z.literal("send_proposal") }).strict(),
  z.object({ ...base, action: z.literal("review_proposal") }).strict(),
  z.object({ ...base, action: z.literal("issue_contract") }).strict(),
  z.object({ ...base, action: z.literal("review_contract") }).strict(),
  z.object({ ...base, action: z.literal("review_provider_contract") }).strict(),
  z.object({ ...base, action: z.literal("review_operational") }).strict(),
  z.object({ ...base, action: z.literal("training_snapshot") }).strict(),
  z.object({ ...base, action: z.literal("training_tv") }).strict(),
  z
    .object({
      ...base,
      action: z.literal("training_quote"),
      product: z.enum(["calabresa", "frango", "meio-a-meio"]),
      quantity: z.number().int().min(1).max(10),
    })
    .strict(),
  z
    .object({
      ...base,
      action: z.literal("training_create"),
      requestId: z.string().uuid(),
      items: z
        .array(
          z
            .object({
              product: z.enum(["calabresa", "frango", "meio-a-meio"]),
              quantity: z.number().int().min(1).max(10),
            })
            .strict(),
        )
        .min(1)
        .max(20),
    })
    .strict(),
  z
    .object({
      ...base,
      action: z.literal("training_advance"),
      orderId: z.string().uuid(),
      expectedStatus: z.enum(["RECEIVED", "CONFIRMED", "PREPARING"]),
      nextStatus: z.enum(["CONFIRMED", "PREPARING", "READY", "CANCELLED"]),
    })
    .strict(),
  z
    .object({
      ...base,
      action: z.literal("accept_operational"),
      expected,
      confirmed: z.literal(true),
    })
    .strict(),
  z
    .object({
      ...base,
      action: z.literal("decide_proposal"),
      expected,
      decision: z.enum(["ACCEPTED", "REJECTED"]),
      confirmed: z.literal(true),
    })
    .strict(),
  z
    .object({
      ...base,
      action: z.literal("customer_sign"),
      expected,
      name,
      confirmed: z.literal(true),
    })
    .strict(),
  z
    .object({
      ...base,
      action: z.literal("provider_sign"),
      expected,
      name,
      signerRole: z.string().trim().min(2).max(100),
      confirmed: z.literal(true),
    })
    .strict(),
]);

const claimSchema = z.object({
  sub: z.string().uuid(),
  session_id: z.string().uuid(),
  role: z.literal("authenticated"),
  aud: z.literal("authenticated"),
  iss: z.literal("https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1"),
  aal: z.enum(["aal1", "aal2"]),
  exp: z.number().int(),
});

export function verifiedCommercialClaims(
  raw: unknown,
  userId: string,
  verifiedUserId: string | null,
  nowSeconds = Math.floor(Date.now() / 1000),
) {
  const claims = claimSchema.parse(raw);
  if (claims.sub !== userId || claims.sub !== verifiedUserId || claims.exp <= nowSeconds) {
    throw new Error("Sessão comercial inválida.");
  }
  return claims;
}

export function commercialPayload(input: z.infer<typeof commercialActionSchema>) {
  if (input.action === "training_quote") {
    return { items: [{ product: input.product, quantity: input.quantity }] };
  }
  if (input.action === "training_create") {
    return { request_id: input.requestId, items: input.items };
  }
  if (input.action === "training_advance") {
    return {
      order_id: input.orderId,
      expected_status: input.expectedStatus,
      next_status: input.nextStatus,
    };
  }
  if (!("expected" in input)) return {};
  const document: unknown = JSON.parse(input.expected);
  if (typeof document !== "object" || document === null || Array.isArray(document)) {
    throw new Error("Documento comercial inválido.");
  }
  if (input.action === "decide_proposal") {
    return { expected: document, decision: input.decision, confirmed: input.confirmed };
  }
  if (input.action === "accept_operational") {
    return { expected: document, confirmed: input.confirmed };
  }
  if (input.action === "provider_sign") {
    return {
      expected: document,
      name: input.name,
      signerRole: input.signerRole,
      confirmed: input.confirmed,
    };
  }
  return { expected: document, name: input.name, confirmed: input.confirmed };
}

export async function verifyContractInstrument(
  instrument: { body: string; sha256: string; version: number },
  contractVersion: number,
) {
  if (instrument.version !== contractVersion) {
    throw new Error("Versão do instrumento contratual inválida.");
  }
  if (!globalThis.crypto?.subtle) {
    throw new Error("Não foi possível verificar a integridade do documento.");
  }
  const digest = await globalThis.crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(instrument.body),
  );
  const actual = Array.from(new Uint8Array(digest), (byte) =>
    byte.toString(16).padStart(2, "0"),
  ).join("");
  if (actual !== instrument.sha256) {
    throw new Error("Integridade do instrumento contratual inválida.");
  }
}

export const instrumentRegistrationSchema = z
  .object({
    id: z.string().uuid(),
    version: z.number().int().positive().max(2147483647),
    body: z.string().min(100).max(24000),
    sha256: z.string().regex(/^[a-f0-9]{64}$/),
    confirmed: z.literal(true),
  })
  .strict();

export async function validateInstrumentRegistration(
  input: z.infer<typeof instrumentRegistrationSchema>,
) {
  const data = instrumentRegistrationSchema.parse(input);
  const length = [...data.body.trim()].length;
  if (
    length < 100 ||
    length > 12000 ||
    new TextEncoder().encode(data.body).length > 48000 ||
    data.body.startsWith("\uFEFF") ||
    data.body.includes("\0") ||
    /\[[^\]\n]*(?:a pactuar|a confirmar|preencher|pendente|●)[^\]\n]*\]/iu.test(data.body) ||
    /minuta confidencial|minuta não assinável|não assinar sem revisão|\bHOLD\b/iu.test(data.body)
  ) {
    throw new Error("Instrumento incompleto ou inválido.");
  }
  await verifyContractInstrument(data, data.version);
  return data;
}

const registrationReceiptSchema = z
  .object({
    contract_id: z.string().uuid(),
    version: z.number().int().positive(),
    sha256: z.string().regex(/^[a-f0-9]{64}$/),
    registered: z.literal(true),
    issued: z.literal(false),
    signed: z.literal(false),
    billing: z.literal(false),
  })
  .strict();

export function verifiedRegistrationReceipt(
  raw: unknown,
  input: Pick<z.infer<typeof instrumentRegistrationSchema>, "id" | "version" | "sha256">,
) {
  const receipt = registrationReceiptSchema.parse(raw);
  if (
    receipt.contract_id !== input.id ||
    receipt.version !== input.version ||
    receipt.sha256 !== input.sha256
  ) {
    throw new Error("Registro não confirmado.");
  }
  return receipt;
}

export const signatureReviewSchema = z
  .object({
    document: z.record(z.string(), z.unknown()),
    signingAvailable: z.boolean(),
  })
  .strict();

export function prepareSignatureAction(input: {
  id: string;
  expected: string;
  provider: boolean;
  signingAvailable: boolean;
  confirmed: boolean;
  name: string;
  signerRole: string;
}) {
  if (!input.signingAvailable || !input.confirmed) {
    throw new Error("Assinatura indisponível ou não confirmada.");
  }
  const base = {
    id: input.id,
    expected: input.expected,
    name: input.name,
    confirmed: true,
  };
  if (input.provider) {
    const action = { ...base, action: "provider_sign", signerRole: input.signerRole };
    return commercialActionSchema.parse(action);
  }
  return commercialActionSchema.parse({ ...base, action: "customer_sign" });
}

const signatureReceiptSchema = z.object({ ok: z.literal(true) }).strict();

export function verifySignatureReceipt(raw: unknown) {
  return signatureReceiptSchema.parse(raw);
}

export const promissaoProposalNotes =
  "Implantação na entrega; mensalidade somente após aceite operacional expresso. Escopo sujeito ao aceite operacional. Não inclui integração automática iFood nem atendimento por voz.";

const agreedPromissaoScope = [
  "assist_textual",
  "catalogo",
  "central",
  "clientes",
  "cozinha",
  "historico",
  "loja",
  "pdv",
  "registro_externo",
  "suporte",
  "tv",
] as const;

export const promissaoProposalScopeSchema = z
  .array(z.enum(agreedPromissaoScope))
  .refine(
    (items) =>
      items.length === agreedPromissaoScope.length &&
      items.every((item, index) => item === agreedPromissaoScope[index]),
    "Escopo da proposta diverge da autorização.",
  );

const proposalStageDraftReceiptSchema = z
  .object({
    id: z.string().uuid(),
    client_id: z.string().uuid(),
    plan_id: z.string().uuid(),
    status: z.literal("DRAFT"),
    recurring_value: z.literal(99.9),
    setup_value: z.literal(149.9),
    currency: z.literal("BRL"),
    scope: promissaoProposalScopeSchema,
    proposal_sent: z.literal(false),
    billing_started: z.literal(false),
  })
  .strict();

const proposalStageSentReceiptSchema = z
  .object({ id: z.string().uuid(), status: z.literal("SENT"), billing_started: z.literal(false) })
  .strict();

export function resolveProposalStageId(
  input: z.infer<typeof commercialActionSchema>,
  config: { enabled: boolean; proposalId?: string; clientId?: string },
) {
  const proposalId = z.string().uuid().safeParse(config.proposalId);
  const clientId = z.string().uuid().safeParse(config.clientId);
  if (!config.enabled || !proposalId.success || !clientId.success) {
    throw new Error("Etapa comercial personalizada indisponível.");
  }
  switch (input.action) {
    case "create_proposal_draft":
      if (input.clientId !== clientId.data) throw new Error("Cliente não autorizado.");
      return proposalId.data;
    case "send_proposal":
    case "review_proposal":
    case "decide_proposal":
      if (input.id !== proposalId.data) throw new Error("Proposta não autorizada.");
      return proposalId.data;
    default:
      throw new Error("Operação indisponível nesta etapa comercial.");
  }
}

export function verifyProposalStageDraftReceipt(
  raw: unknown,
  clientId: string,
  proposalId?: string,
) {
  const receipt = proposalStageDraftReceiptSchema.parse(raw);
  if (receipt.client_id !== clientId || (proposalId && receipt.id !== proposalId)) {
    throw new Error("Rascunho não confirmado.");
  }
  return receipt;
}

export function verifyProposalStageSentReceipt(raw: unknown, id: string) {
  const receipt = proposalStageSentReceiptSchema.parse(raw);
  if (receipt.id !== id) throw new Error("Envio não confirmado.");
  return receipt;
}
