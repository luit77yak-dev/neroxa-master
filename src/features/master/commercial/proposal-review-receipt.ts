import { z } from "zod";

export const completedProposalReviewSchema = z
  .object({
    document: z.unknown(),
    decision: z.enum(["ACCEPTED", "REJECTED"]),
    decided_at: z.string().datetime({ offset: true }),
  })
  .strict();

export function completedProposalReview(raw: unknown) {
  if (
    typeof raw !== "object" ||
    raw === null ||
    !("document" in raw || "decision" in raw || "decided_at" in raw)
  ) {
    return null;
  }
  const result = completedProposalReviewSchema.parse(raw);
  if (!Number.isFinite(Date.parse(result.decided_at))) {
    throw new Error("Registro de decisão inválido.");
  }
  return result;
}
