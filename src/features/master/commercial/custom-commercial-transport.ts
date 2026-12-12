import { z } from "zod";

const base = { id: z.string().uuid() };
const expected = z.string().min(2).max(60000);
const name = z.string().trim().min(3).max(300);

export const commercialActionSchema = z.discriminatedUnion("action", [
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
