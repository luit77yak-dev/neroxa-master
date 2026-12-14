import { z } from "zod";
import {
  promissaoProposalScopeSchema,
  type verifiedCommercialClaims,
} from "./custom-commercial-transport";

export const contractReviewInput = z
  .object({
    proposalId: z.string().uuid(),
    clientId: z.string().uuid(),
  })
  .strict();

const receiptSchema = z
  .object({
    proposal_id: z.string().uuid(),
    client_id: z.string().uuid(),
    proposal_version: z.literal(1),
    accepted_document_sha256: z.string().regex(/^[0-9a-f]{64}$/),
    setup_cents: z.literal(14990),
    setup_due: z.literal("ON_DOCUMENTED_DELIVERY"),
    monthly_cents: z.literal(9990),
    monthly_due: z.literal("AFTER_EXPRESS_OPERATIONAL_ACCEPTANCE"),
    currency: z.literal("BRL"),
    scope: promissaoProposalScopeSchema,
  })
  .strict();

export type PromissaoContractReview = z.infer<typeof receiptSchema>;
type Claims = ReturnType<typeof verifiedCommercialClaims>;
type Query = (sql: string, values: string[]) => Promise<{ rows: { receipt: unknown }[] }>;

export async function loadPromissaoContractReview(
  request: Request,
  input: z.infer<typeof contractReviewInput>,
  claims: Claims,
  env: Record<string, string | undefined>,
  query: Query,
): Promise<PromissaoContractReview> {
  const origin = "https://master.neroxa.ia.br";
  if (
    request.method !== "POST" ||
    new URL(request.url).origin !== origin ||
    request.headers.get("origin") !== origin ||
    env["NEROXA_PROMISSAO_CONTRACT_REVIEW_ENABLED"] !== "true" ||
    input.proposalId !== env["NEROXA_PROMISSAO_CONTRACT_REVIEW_PROPOSAL_ID"] ||
    input.clientId !== env["NEROXA_PROMISSAO_CONTRACT_REVIEW_CLIENT_ID"] ||
    claims.aal !== "aal2"
  ) {
    throw new Error("Revisão contratual indisponível.");
  }
  const result = await query(
    "select neroxa_promissao_contract_review.prepare($1::jsonb,$2::uuid,$3::uuid) as receipt",
    [JSON.stringify(claims), input.proposalId, input.clientId],
  );
  if (result.rows.length !== 1) throw new Error("Revisão contratual indisponível.");
  const receipt = receiptSchema.parse(result.rows[0]?.receipt);
  if (receipt.proposal_id !== input.proposalId || receipt.client_id !== input.clientId) {
    throw new Error("Revisão contratual indisponível.");
  }
  return receipt;
}
