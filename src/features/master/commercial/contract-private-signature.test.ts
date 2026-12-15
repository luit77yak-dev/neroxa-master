import { describe, expect, it, vi } from "vitest";
import { verifiedCommercialClaims } from "./custom-commercial-transport";
import { executePrivateSignatureStage } from "./contract-private-signature";

const cid = "70000000-0000-4000-8000-000000000099";
const pid = "60000000-0000-4000-8000-000000000001";
const org = "30000000-0000-4000-8000-000000000001";
const staff = "10000000-0000-4000-8000-000000000001";
const owner = "10000000-0000-4000-8000-000000000002";
const staffSession = "20000000-0000-4000-8000-000000000001";
const ownerSession = "20000000-0000-4000-8000-000000000002";
const now = 1000;
const master = "https://master.neroxa.ia.br";
const portal = "https://propostas.neroxa.ia.br";

function request(origin: string) {
  return new Request(origin + "/_serverFn/test", {
    method: "POST",
    headers: { origin },
  });
}

function claims(actor: string, session: string) {
  return verifiedCommercialClaims(
    {
      sub: actor,
      session_id: session,
      role: "authenticated",
      aud: "authenticated",
      iss: "https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1",
      aal: "aal2",
      exp: 1100,
    },
    actor,
    actor,
    now,
  );
}

async function fixture() {
  const body = "Synthetic contract document. ".repeat(6);
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(body));
  const hash = Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
  const document = {
    contract_id: cid,
    version: 1,
    title: "Synthetic contract",
    number: "NRX-SYNTHETIC",
    issued_at: "2026-12-15T19:00:00Z",
    provider_legal_name: "Synthetic provider",
    provider_tax_id: "SYNTHETIC",
    operational_acceptance_is_separate: true,
    no_monthly_charge_before_acceptance: true,
    proposal: {
      id: pid,
      client_id: org,
      version: 1,
      commercial_model: "SUBSCRIPTION",
      period: "MONTHLY",
      currency: "BRL",
      recurring: 99.9,
      setup: 149.9,
      maintenance: null,
      scope_version: 1,
      scope: [
        "assist_textual",
        "catalogo",
        "central",
        "clientes",
        "cozinha",
        "historico",
        "loja",
        "pdv",
        "registro_externo",
        "suporte",
        "tv",
      ],
      recurring_start: "AFTER_DOCUMENTED_OPERATIONAL_ACCEPTANCE",
      setup_charge: "SEPARATE_AS_SIGNED",
    },
    instrument: { body, version: 1, sha256: hash },
  };
  const env = {
    NEROXA_CUSTOM_COMMERCIAL_ENABLED: "true",
    NEROXA_PROPOSAL_ONLY_ENABLED: "true",
    NEROXA_PROMISSAO_TRANSPORT_ENABLED: "true",
    NEROXA_CONTRACT_DRAFT_ID: cid,
    NEROXA_PROPOSAL_ONLY_ID: pid,
    NEROXA_PROPOSAL_ONLY_CLIENT_ID: org,
    NEROXA_INSTRUMENT_SHA256: hash,
    NEROXA_SIGNATURE_ISSUE_ENABLED: "true",
    NEROXA_SIGNATURE_ISSUE_ACTOR_ID: staff,
    NEROXA_SIGNATURE_ISSUE_SESSION_ID: staffSession,
    NEROXA_SIGNATURE_ISSUE_STARTS_AT: "900",
    NEROXA_SIGNATURE_ISSUE_EXPIRES_AT: "1050",
    NEROXA_SIGNATURE_CUSTOMER_ENABLED: "true",
    NEROXA_SIGNATURE_CUSTOMER_ACTOR_ID: owner,
    NEROXA_SIGNATURE_CUSTOMER_SESSION_ID: ownerSession,
    NEROXA_SIGNATURE_CUSTOMER_STARTS_AT: "900",
    NEROXA_SIGNATURE_CUSTOMER_EXPIRES_AT: "1050",
    NEROXA_SIGNATURE_PROVIDER_ENABLED: "true",
    NEROXA_SIGNATURE_PROVIDER_ACTOR_ID: staff,
    NEROXA_SIGNATURE_PROVIDER_SESSION_ID: staffSession,
    NEROXA_SIGNATURE_PROVIDER_STARTS_AT: "900",
    NEROXA_SIGNATURE_PROVIDER_EXPIRES_AT: "1050",
  };
  const review = {
    document,
    signingAvailable: true,
    signature_status: "PENDING_CUSTOMER",
    contract_status: "DRAFT",
    billing_started: false,
  };
  const signed = {
    ok: true,
    contract_id: cid,
    version: 1,
    sha256: hash,
    party: "CUSTOMER",
    signature_status: "PENDING_NEROXA",
    contract_status: "DRAFT",
    billing_started: false,
  };
  return { document, env, review, signed };
}

describe("private signature transport candidate", () => {
  it("routes the owner only to the fixed private review operation", async () => {
    const { env, review } = await fixture();
    const who = claims(owner, ownerSession);
    const query = vi.fn().mockResolvedValue({ rows: [{ receipt: review }] });
    const input = { action: "review_contract", id: cid };
    const result = executePrivateSignatureStage(request(portal), input, who, env, query, now);
    await expect(result).resolves.toEqual(review);
    expect(query).toHaveBeenCalledExactlyOnceWith(
      "select neroxa_promissao_transport.review_customer_signature($1::jsonb,$2::uuid,$3::uuid,$4::jsonb) as receipt",
      [JSON.stringify(who), cid, org, "{}"],
    );
  });

  it("rejects cross-party, wrong origin, wrong lease, billing and unsupported actions", async () => {
    const { env } = await fixture();
    const who = claims(owner, ownerSession);
    const query = vi.fn();
    const input = { action: "review_contract", id: cid };
    const rejected = [
      executePrivateSignatureStage(request(master), input, who, env, query, now),
      executePrivateSignatureStage(request(portal), input, who, env, query, 1050),
      executePrivateSignatureStage(
        request(portal),
        input,
        claims(staff, staffSession),
        env,
        query,
        now,
      ),
      executePrivateSignatureStage(request(portal), { ...input, id: pid }, who, env, query, now),
      executePrivateSignatureStage(
        request(portal),
        { action: "training_snapshot", id: cid },
        who,
        env,
        query,
        now,
      ),
      executePrivateSignatureStage(
        request(portal),
        input,
        who,
        { ...env, NEROXA_SIGNATURE_CUSTOMER_ENABLED: "false" },
        query,
        now,
      ),
    ];
    const settled = await Promise.allSettled(rejected);
    expect(settled.every((item) => item.status === "rejected")).toBe(true);
    expect(query).not.toHaveBeenCalled();
  });

  it("checks the exact instrument before signing and never retries", async () => {
    const { document, env, signed } = await fixture();
    const who = claims(owner, ownerSession);
    const input = {
      action: "customer_sign",
      id: cid,
      expected: JSON.stringify(document),
      name: "Synthetic Owner",
      confirmed: true,
    };
    const query = vi.fn().mockResolvedValue({ rows: [{ receipt: signed }] });
    const result = executePrivateSignatureStage(request(portal), input, who, env, query, now);
    await expect(result).resolves.toEqual(signed);
    expect(query).toHaveBeenCalledTimes(1);
    query.mockClear();
    const changed = { ...document, instrument: { ...document.instrument, body: "changed" } };
    const bad = { ...input, expected: JSON.stringify(changed) };
    const denied = executePrivateSignatureStage(request(portal), bad, who, env, query, now);
    await expect(denied).rejects.toThrow();
    expect(query).not.toHaveBeenCalled();
    query.mockRejectedValueOnce(new Error("ambiguous"));
    const lost = executePrivateSignatureStage(request(portal), input, who, env, query, now);
    await expect(lost).rejects.toThrow();
    expect(query).toHaveBeenCalledTimes(1);
  });

  it("keeps issuance, both signatures and billing as separate stages", async () => {
    const { document, env, review, signed } = await fixture();
    const who = claims(staff, staffSession);
    const query = vi.fn().mockResolvedValue({
      rows: [{ receipt: { ...review, signingAvailable: false } }],
    });
    const issue = { action: "issue_contract", id: cid };
    const result = executePrivateSignatureStage(request(master), issue, who, env, query, now);
    await expect(result).resolves.toMatchObject({ signature_status: "PENDING_CUSTOMER" });
    const provider = {
      action: "provider_sign",
      id: cid,
      expected: JSON.stringify(document),
      name: "Synthetic Provider",
      signerRole: "Responsible",
      confirmed: true,
    };
    query.mockResolvedValue({ rows: [{ receipt: { ...signed, party: "NEROXA" } }] });
    const wrong = executePrivateSignatureStage(request(master), provider, who, env, query, now);
    await expect(wrong).rejects.toThrow();
    query.mockResolvedValue({
      rows: [{ receipt: { ...signed, party: "NEROXA", signature_status: "SIGNED" } }],
    });
    const approved = executePrivateSignatureStage(request(master), provider, who, env, query, now);
    await expect(approved).resolves.toMatchObject({ signature_status: "SIGNED" });
    query.mockResolvedValue({
      rows: [
        {
          receipt: { ...signed, party: "NEROXA", signature_status: "SIGNED", billing_started: true },
        },
      ],
    });
    const billing = executePrivateSignatureStage(request(master), provider, who, env, query, now);
    await expect(billing).rejects.toThrow();
  });
});
