import { describe, expect, it, vi } from "vitest";
import { verifiedCommercialClaims } from "./custom-commercial-transport";
import { executePrivateContractDraft, verifyContractDraftReceipt } from "./contract-private-draft";

const id = "60000000-0000-4000-8000-000000000001";
const clientId = "30000000-0000-4000-8000-000000000001";
const contractId = "70000000-0000-4000-8000-000000000099";
const operator = "10000000-0000-4000-8000-000000000001";
const session = "20000000-0000-4000-8000-000000000001";
const now = 1000;
const input = { id, clientId };
const claims = verifiedCommercialClaims(
  {
    sub: operator,
    session_id: session,
    role: "authenticated",
    aud: "authenticated",
    iss: "https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1",
    aal: "aal2",
    exp: 1100,
  },
  operator,
  operator,
  now,
);
const env = {
  NEROXA_CONTRACT_DRAFT_ENABLED: "true",
  NEROXA_PROMISSAO_TRANSPORT_ENABLED: "true",
  NEROXA_CUSTOM_COMMERCIAL_ENABLED: "true",
  NEROXA_PROPOSAL_ONLY_ENABLED: "true",
  NEROXA_PROPOSAL_ONLY_ID: id,
  NEROXA_PROPOSAL_ONLY_CLIENT_ID: clientId,
  NEROXA_CONTRACT_DRAFT_OPERATOR_ID: operator,
  NEROXA_CONTRACT_DRAFT_SESSION_ID: session,
  NEROXA_CONTRACT_DRAFT_PROPOSAL_ID: id,
  NEROXA_CONTRACT_DRAFT_CLIENT_ID: clientId,
  NEROXA_CONTRACT_DRAFT_ID: contractId,
  NEROXA_CONTRACT_DRAFT_STARTS_AT: "900",
  NEROXA_CONTRACT_DRAFT_EXPIRES_AT: "1050",
};
const req = new Request("https://master.neroxa.ia.br/_serverFn/test", {
  method: "POST",
  headers: { origin: "https://master.neroxa.ia.br" },
});
const receipt = {
  id: contractId,
  proposal_id: id,
  client_id: clientId,
  status: "DRAFT",
  signature_status: "NOT_SENT",
  version: 1,
  billing_started: false,
};

describe("private contract draft stage", () => {
  it("uses exactly the rehearsed SQL function and validates the authorized receipt", async () => {
    const query = vi.fn().mockResolvedValue({ rows: [{ receipt }] });
    const result = executePrivateContractDraft(req, input, claims, env, query, now);
    await expect(result).resolves.toEqual(receipt);
    expect(query).toHaveBeenCalledExactlyOnceWith(
      "select neroxa_preacceptance.create_contract_draft_v1($1::jsonb,$2::uuid,$3::uuid) as receipt",
      [JSON.stringify(claims), id, clientId],
    );
  });

  it("denies disabled stage, wrong proposal, organization, session, AAL1 and expiry", async () => {
    const query = vi.fn();
    for (const key of [
      "NEROXA_CONTRACT_DRAFT_ENABLED",
      "NEROXA_PROMISSAO_TRANSPORT_ENABLED",
      "NEROXA_CUSTOM_COMMERCIAL_ENABLED",
      "NEROXA_PROPOSAL_ONLY_ENABLED",
    ]) {
      await expect(
        executePrivateContractDraft(req, input, claims, { ...env, [key]: "false" }, query, now),
      ).rejects.toThrow();
    }
    await expect(
      executePrivateContractDraft(req, { ...input, id: contractId }, claims, env, query, now),
    ).rejects.toThrow();
    await expect(
      executePrivateContractDraft(req, { ...input, clientId: operator }, claims, env, query, now),
    ).rejects.toThrow();
    await expect(
      executePrivateContractDraft(req, input, { ...claims, session_id: id }, env, query, now),
    ).rejects.toThrow();
    await expect(
      executePrivateContractDraft(req, input, { ...claims, aal: "aal1" }, env, query, now),
    ).rejects.toThrow();
    await expect(
      executePrivateContractDraft(req, input, claims, env, query, 1050),
    ).rejects.toThrow();
    await expect(
      executePrivateContractDraft(
        new Request(req.url, { method: "POST" }),
        input,
        claims,
        env,
        query,
        now,
      ),
    ).rejects.toThrow();
    await expect(
      executePrivateContractDraft(
        new Request("https://propostas.neroxa.ia.br/_serverFn/test", {
          method: "POST",
          headers: { origin: "https://propostas.neroxa.ia.br" },
        }),
        input,
        claims,
        env,
        query,
        now,
      ),
    ).rejects.toThrow();
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects issuance, signing, billing, wrong identity and unexpected receipt fields", () => {
    for (const invalid of [
      { ...receipt, status: "ACTIVE" },
      { ...receipt, signature_status: "PENDING_CUSTOMER" },
      { ...receipt, billing_started: true },
      { ...receipt, id },
      { ...receipt, client_id: operator },
      { ...receipt, proposal_id: operator },
      { ...receipt, version: 2 },
      { ...receipt, issued: false },
    ]) {
      expect(() => verifyContractDraftReceipt(invalid, input, contractId)).toThrow();
    }
  });

  it("never retries an ambiguous write or accepts multiple rows", async () => {
    const query = vi.fn().mockRejectedValueOnce(new Error("lost response"));
    const first = executePrivateContractDraft(req, input, claims, env, query, now);
    await expect(first).rejects.toThrow();
    expect(query).toHaveBeenCalledTimes(1);
    query.mockReset().mockResolvedValueOnce({ rows: [{ receipt }, { receipt }] });
    const second = executePrivateContractDraft(req, input, claims, env, query, now);
    await expect(second).rejects.toThrow();
    expect(query).toHaveBeenCalledTimes(1);
  });
});
