import { describe, expect, it } from "vitest";
import {
  commercialActionSchema,
  commercialPayload,
  verifiedCommercialClaims,
  verifyContractInstrument,
} from "./custom-commercial-transport";

const id = "10000000-0000-4000-8000-000000000002";
const claims = {
  sub: id,
  session_id: "20000000-0000-4000-8000-000000000002",
  role: "authenticated",
  aud: "authenticated",
  iss: "https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1",
  aal: "aal2",
  exp: 2000,
};

describe("custom commercial transport", () => {
  it("rejects identity injection and unavailable actions", () => {
    expect(
      commercialActionSchema.safeParse({ id, action: "review_contract", claims }).success,
    ).toBe(false);
    expect(commercialActionSchema.safeParse({ id, action: "start_billing" }).success).toBe(false);
  });

  it("requires explicit confirmation and a document for signatures", () => {
    expect(
      commercialActionSchema.safeParse({
        id,
        action: "customer_sign",
        expected: "{}",
        name: "Synthetic Owner",
        confirmed: false,
      }).success,
    ).toBe(false);
    const input = commercialActionSchema.parse({
      id,
      action: "customer_sign",
      expected: '{"version":1}',
      name: "Synthetic Owner",
      confirmed: true,
    });
    expect(commercialPayload(input)).toEqual({
      expected: { version: 1 },
      name: "Synthetic Owner",
      confirmed: true,
    });
  });

  it("accepts only explicit operational confirmation, never evidence issuance or billing", () => {
    expect(
      commercialActionSchema.safeParse({
        id,
        action: "accept_operational",
        expected: "{}",
        confirmed: false,
      }).success,
    ).toBe(false);
    expect(
      commercialActionSchema.safeParse({ id, action: "record_qualification_report" }).success,
    ).toBe(false);
    const action = commercialActionSchema.parse({
      id,
      action: "accept_operational",
      expected: '{"contract_version":1}',
      confirmed: true,
    });
    expect(commercialPayload(action)).toEqual({
      expected: { contract_version: 1 },
      confirmed: true,
    });
  });

  it("binds verified claims to the authenticated user and strips extra metadata", () => {
    expect(
      verifiedCommercialClaims({ ...claims, user_metadata: { role: "ADMIN" } }, id, id, 1000),
    ).toEqual(claims);
    expect(() => verifiedCommercialClaims(claims, id, null, 1000)).toThrow();
    expect(() => verifiedCommercialClaims(claims, id, id, 2000)).toThrow();
  });
});

describe("contract instrument integrity", () => {
  const instrument = {
    body: "abc",
    sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
    version: 1,
  };

  it("accepts the exact UTF-8 body and version", async () => {
    await expect(verifyContractInstrument(instrument, 1)).resolves.toBeUndefined();
  });

  it("rejects a changed document or mismatched version", async () => {
    await expect(verifyContractInstrument({ ...instrument, body: "abc\n" }, 1)).rejects.toThrow(
      "Integridade",
    );
    await expect(verifyContractInstrument(instrument, 2)).rejects.toThrow("Versão");
  });
});
