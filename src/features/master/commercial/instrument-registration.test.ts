import { describe, expect, it } from "vitest";
import {
  instrumentRegistrationSchema,
  validateInstrumentRegistration,
  verifiedRegistrationReceipt,
} from "./custom-commercial-transport";

const body = "Documento sintético de teste. ".repeat(6);
const id = "10000000-0000-4000-8000-000000000002";

async function input() {
  const bytes = new TextEncoder().encode(body);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  const hashBytes = new Uint8Array(digest);
  const hex = Array.from(hashBytes, (b) => b.toString(16).padStart(2, "0"));
  const sha256 = hex.join("");
  return { id, version: 1, body, sha256, confirmed: true as const };
}

describe("instrument registration transport", () => {
  it("accepts the exact document and rejects changed bytes", async () => {
    const data = await input();
    await expect(validateInstrumentRegistration(data)).resolves.toEqual(data);
    await expect(validateInstrumentRegistration({ ...data, body: body + "\n" })).rejects.toThrow();
  });

  it("rejects injected identity, missing confirmation and draft text", async () => {
    const data = await input();
    expect(instrumentRegistrationSchema.safeParse({ ...data, operator: id }).success).toBe(false);
    const unconfirmed = instrumentRegistrationSchema.safeParse({ ...data, confirmed: false });
    expect(unconfirmed.success).toBe(false);
    await expect(
      validateInstrumentRegistration({ ...data, body: body + " [a pactuar]" }),
    ).rejects.toThrow("Instrumento incompleto");
  });

  it("accepts only a bound receipt without issuance, signature or billing", async () => {
    const data = await input();
    const receipt = {
      contract_id: id,
      version: 1,
      sha256: data.sha256,
      registered: true,
      issued: false,
      signed: false,
      billing: false,
    };
    expect(verifiedRegistrationReceipt(receipt, data)).toEqual(receipt);
    expect(() => verifiedRegistrationReceipt({ ...receipt, version: 2 }, data)).toThrow();
    expect(() => verifiedRegistrationReceipt({ ...receipt, billing: true }, data)).toThrow();
    expect(() => verifiedRegistrationReceipt({ ...receipt, signed: true }, data)).toThrow();
    expect(() => verifiedRegistrationReceipt({ ...receipt, extra: true }, data)).toThrow();
  });
});
