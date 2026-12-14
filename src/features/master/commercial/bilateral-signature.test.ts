import { describe, expect, it } from "vitest";
import {
  commercialPayload,
  prepareSignatureAction,
  signatureReviewSchema,
  verifySignatureReceipt,
} from "./custom-commercial-transport";

const id = "10000000-0000-4000-8000-000000000002";
const document = { contract_id: id, version: 1, instrument: { body: "Synthetic" } };
const input = {
  id,
  expected: JSON.stringify(document),
  provider: false,
  signingAvailable: true,
  confirmed: true,
  name: "Synthetic Owner",
  signerRole: "Responsible",
};

describe("bilateral signature presentation", () => {
  it("keeps availability outside the exact document", () => {
    const review = signatureReviewSchema.parse({ document, signingAvailable: false });
    expect(review.document).toEqual(document);
    expect(review.signingAvailable).toBe(false);
    expect(signatureReviewSchema.safeParse(document).success).toBe(false);
  });

  it("blocks signing during HOLD or without explicit confirmation", () => {
    const held = { ...input, signingAvailable: false };
    const unconfirmed = { ...input, confirmed: false };
    expect(() => prepareSignatureAction(held)).toThrow();
    expect(() => prepareSignatureAction(unconfirmed)).toThrow();
  });

  it("uses the exact packet for each party and preserves the separate role", () => {
    const customer = prepareSignatureAction(input);
    const provider = prepareSignatureAction({ ...input, provider: true });
    expect(customer.action).toBe("customer_sign");
    expect(provider.action).toBe("provider_sign");
    expect(commercialPayload(customer)).toEqual({
      expected: document,
      name: input.name,
      confirmed: true,
    });
    expect(commercialPayload(provider)).toEqual({
      expected: document,
      name: input.name,
      signerRole: input.signerRole,
      confirmed: true,
    });
  });

  it("does not display success without the exact affirmative response", () => {
    expect(verifySignatureReceipt({ ok: true })).toEqual({ ok: true });
    expect(() => verifySignatureReceipt({ ok: false })).toThrow();
    expect(() => verifySignatureReceipt({ ok: true, billing: true })).toThrow();
  });
});
