import { describe, expect, it } from "vitest";
import { reviewSignatureDisplay } from "./signature-display";

const time = "2026-12-12T20:00:00Z";
const signed = {
  signature_status: "SIGNED",
  customer_signer_name: "Cliente fictício",
  customer_signed_at: time,
  neroxa_signer_name: "Prestador fictício",
  neroxa_signed_at: time,
} as const;

describe("signature display consistency", () => {
  it("distinguishes two recorded signatures from incomplete records", () => {
    expect(reviewSignatureDisplay(signed).inconsistent).toBe(false);
    const missing = reviewSignatureDisplay({ ...signed, customer_signer_name: null });
    expect(missing.customer.complete).toBe(false);
    expect(missing.inconsistent).toBe(true);
  });

  it("flags invalid timestamps and contradictory signature states", () => {
    expect(reviewSignatureDisplay({ ...signed, neroxa_signed_at: "invalid" }).inconsistent).toBe(
      true,
    );
    expect(
      reviewSignatureDisplay({ ...signed, signature_status: "PENDING_CUSTOMER" }).inconsistent,
    ).toBe(true);
  });

  it("allows a consistent customer-only record awaiting the provider", () => {
    const waiting = reviewSignatureDisplay({
      ...signed,
      signature_status: "PENDING_NEROXA",
      neroxa_signer_name: null,
      neroxa_signed_at: null,
    });
    expect(waiting.inconsistent).toBe(false);
    expect(waiting.customer.complete).toBe(true);
    expect(waiting.provider.complete).toBe(false);
  });
});
