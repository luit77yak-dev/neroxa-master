import { describe, expect, it, vi } from "vitest";
import { SCOPE_MODULES } from "./proposal-scope";
import { loadPromissaoContractReview } from "./promissao-contract-review";

const proposalId = "10000000-0000-4000-8000-000000000001";
const clientId = "10000000-0000-4000-8000-000000000002";
const request = (host = "master.neroxa.ia.br", origin = "https://master.neroxa.ia.br") =>
  new Request(`https://${host}/_serverFn/test`, { method: "POST", headers: { origin } });
const claims = {
  sub: proposalId,
  session_id: clientId,
  role: "authenticated" as const,
  aud: "authenticated" as const,
  iss: "https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1" as const,
  aal: "aal2" as const,
  exp: 1_900_000_000,
};
const env = {
  NEROXA_PROMISSAO_CONTRACT_REVIEW_ENABLED: "true",
  NEROXA_PROMISSAO_CONTRACT_REVIEW_PROPOSAL_ID: proposalId,
  NEROXA_PROMISSAO_CONTRACT_REVIEW_CLIENT_ID: clientId,
};
const receipt = {
  proposal_id: proposalId,
  client_id: clientId,
  proposal_version: 1,
  accepted_document_sha256: "1".repeat(64),
  setup_cents: 14990,
  setup_due: "ON_DOCUMENTED_DELIVERY",
  monthly_cents: 9990,
  monthly_due: "AFTER_EXPRESS_OPERATIONAL_ACCEPTANCE",
  currency: "BRL",
  scope: SCOPE_MODULES.map(({ key }) => key).sort(),
};

describe("Promissão contract review", () => {
  it("returns the accepted terms through one fixed and parameterized call", async () => {
    const query = vi.fn().mockResolvedValue({ rows: [{ receipt }] });
    const result = await loadPromissaoContractReview(
      request(),
      { proposalId, clientId },
      claims,
      env,
      query,
    );
    expect(result.accepted_document_sha256).toBe(receipt.accepted_document_sha256);
    expect(query).toHaveBeenCalledExactlyOnceWith(
      "select neroxa_promissao_contract_review.prepare($1::jsonb,$2::uuid,$3::uuid) as receipt",
      [JSON.stringify(claims), proposalId, clientId],
    );
  });

  it("denies a disabled release, other host, cross-origin, scope mismatch and AAL1 before SQL", async () => {
    const query = vi.fn();
    const input = { proposalId, clientId };
    for (const attempt of [
      () => loadPromissaoContractReview(request(), input, claims, {}, query),
      () =>
        loadPromissaoContractReview(request("propostas.neroxa.ia.br"), input, claims, env, query),
      () =>
        loadPromissaoContractReview(
          request(undefined, "https://propostas.neroxa.ia.br"),
          input,
          claims,
          env,
          query,
        ),
      () =>
        loadPromissaoContractReview(
          request(),
          { proposalId, clientId: proposalId },
          claims,
          env,
          query,
        ),
      () => loadPromissaoContractReview(request(), input, { ...claims, aal: "aal1" }, env, query),
    ]) {
      await expect(attempt()).rejects.toThrow();
    }
    expect(query).not.toHaveBeenCalled();
  });

  it.each([
    { ...receipt, client_id: proposalId },
    { ...receipt, monthly_due: "AT_SIGNATURE" },
    { ...receipt, setup_cents: 14991 },
    { ...receipt, scope: receipt.scope.slice(1) },
    { ...receipt, contract_id: proposalId },
  ])("rejects a divergent or widened receipt", async (badReceipt) => {
    const query = vi.fn().mockResolvedValue({ rows: [{ receipt: badReceipt }] });
    await expect(
      loadPromissaoContractReview(request(), { proposalId, clientId }, claims, env, query),
    ).rejects.toThrow();
    expect(query).toHaveBeenCalledTimes(1);
  });
});
