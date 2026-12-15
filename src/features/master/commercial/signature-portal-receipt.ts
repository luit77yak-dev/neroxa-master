import { z } from "zod";
import {
  privateSignatureReviewReceipt,
  privateSignatureSignReceipt,
} from "./contract-private-signature";
import { verifyContractInstrument } from "./custom-commercial-transport";

const packetSchema = z.object({
  contract_id: z.string().uuid(),
  version: z.literal(1),
  instrument: z.object({
    body: z.string().min(100).max(12000),
    version: z.literal(1),
    sha256: z.string().regex(/^[a-f0-9]{64}$/),
  }),
});

export async function readPrivateSignatureReview(
  raw: unknown,
  id: string,
  stage: "ISSUE" | "CUSTOMER" | "PROVIDER",
) {
  const review = privateSignatureReviewReceipt.parse(raw);
  const packet = packetSchema.parse(review.document);
  if (
    packet.contract_id !== id ||
    (stage === "ISSUE" &&
      (review.signingAvailable || review.signature_status !== "PENDING_CUSTOMER")) ||
    (review.signingAvailable &&
      review.signature_status !== (stage === "CUSTOMER" ? "PENDING_CUSTOMER" : "PENDING_NEROXA"))
  ) {
    throw new Error("Recibo contratual não confirmado.");
  }
  await verifyContractInstrument(packet.instrument, packet.version);
  return review;
}

export function readPrivateSignatureCompletion(
  raw: unknown,
  expected: { id: string; sha256: string; provider: boolean },
) {
  const receipt = privateSignatureSignReceipt.parse(raw);
  if (
    receipt.contract_id !== expected.id ||
    receipt.sha256 !== expected.sha256 ||
    receipt.party !== (expected.provider ? "NEROXA" : "CUSTOMER") ||
    (expected.provider && receipt.signature_status !== "SIGNED")
  ) {
    throw new Error("Assinatura não confirmada.");
  }
  return receipt;
}
