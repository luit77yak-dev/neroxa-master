import { describe, expect, it, vi } from "vitest";
import { verifiedCommercialClaims } from "./custom-commercial-transport";
import { executePrivateProposalAction } from "./proposal-private-transport";
import {
  proposalConnectionString,
  withProposalBinding,
  withProposalRequestBinding,
} from "./proposal-private-binding.server";

const pid = "75000000-0000-4000-8000-000000000001";
const org = "30000000-0000-4000-8000-000000000001";
const operator = "10000000-0000-4000-8000-000000000001";
const session = "20000000-0000-4000-8000-000000000001";
const now = 1000;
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
  NEROXA_PROMISSAO_TRANSPORT_ENABLED: "true",
  NEROXA_CUSTOM_COMMERCIAL_ENABLED: "true",
  NEROXA_PROPOSAL_ONLY_ENABLED: "true",
  NEROXA_PROMISSAO_OPERATOR_ID: operator,
  NEROXA_PROMISSAO_SESSION_ID: session,
  NEROXA_PROPOSAL_ONLY_ID: pid,
  NEROXA_PROPOSAL_ONLY_CLIENT_ID: org,
  NEROXA_PROMISSAO_STARTS_AT: "900",
  NEROXA_PROMISSAO_EXPIRES_AT: "1050",
};
const req = new Request("https://master.neroxa.ia.br/_serverFn/test", {
  method: "POST",
  headers: { origin: "https://master.neroxa.ia.br" },
});
const sent = { id: pid, status: "SENT", billing_started: false };

describe("Promissao private staff transport", () => {
  it("calls only the approved send function and checks the strict receipt", async () => {
    const query = vi.fn().mockResolvedValue({ rows: [{ receipt: sent }] });
    await expect(
      executePrivateProposalAction(
        req,
        { action: "send_proposal", id: pid },
        claims,
        env,
        query,
        now,
      ),
    ).resolves.toEqual(sent);
    expect(query).toHaveBeenCalledExactlyOnceWith(
      "select neroxa_promissao_transport.send_proposal($1::jsonb,$2::uuid,$3::uuid) as receipt",
      [JSON.stringify(claims), pid, org],
    );
  });

  it("rejects disabled, expired, cross-origin, wrong session and non-proposal operations", async () => {
    const query = vi.fn();
    const action = { action: "send_proposal", id: pid } as const;
    await expect(
      executePrivateProposalAction(req, action, claims, {}, query, now),
    ).rejects.toThrow();
    await expect(
      executePrivateProposalAction(req, action, claims, env, query, 1050),
    ).rejects.toThrow();
    await expect(
      executePrivateProposalAction(
        new Request(req.url, { method: "POST" }),
        action,
        claims,
        env,
        query,
        now,
      ),
    ).rejects.toThrow();
    await expect(
      executePrivateProposalAction(req, action, { ...claims, session_id: org }, env, query, now),
    ).rejects.toThrow();
    await expect(
      executePrivateProposalAction(
        req,
        { action: "issue_contract", id: pid },
        claims,
        env,
        query,
        now,
      ),
    ).rejects.toThrow();
    expect(query).not.toHaveBeenCalled();
  });

  it("validates draft terms and never retries an ambiguous response", async () => {
    const draft = {
      id: pid,
      client_id: org,
      plan_id: operator,
      status: "DRAFT",
      recurring_value: 99.9,
      setup_value: 149.9,
      currency: "BRL",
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
      proposal_sent: false,
      billing_started: false,
    };
    const query = vi.fn().mockResolvedValueOnce({ rows: [{ receipt: draft }] });
    const action = { action: "create_proposal_draft", clientId: org } as const;
    await expect(
      executePrivateProposalAction(req, action, claims, env, query, now),
    ).resolves.toEqual(draft);
    expect(query).toHaveBeenCalledExactlyOnceWith(
      "select neroxa_promissao_transport.create_draft($1::jsonb,$2::uuid,$3::uuid) as receipt",
      [JSON.stringify(claims), pid, org],
    );
    query.mockReset().mockRejectedValueOnce(new Error("ambiguous"));
    await expect(
      executePrivateProposalAction(req, action, claims, env, query, now),
    ).rejects.toThrow("ambiguous");
    expect(query).toHaveBeenCalledTimes(1);
    query.mockResolvedValueOnce({ rows: [{ receipt: { ...draft, setup_value: 0 } }] });
    await expect(
      executePrivateProposalAction(req, action, claims, env, query, now),
    ).rejects.toThrow();
  });

  it("keeps binding values isolated across interleaved request contexts", async () => {
    expect(() => proposalConnectionString()).toThrow();
    const read = (value: string) =>
      withProposalBinding({ NEROXA_PROMISSAO_DB: { connectionString: value } }, async () => {
        await Promise.resolve();
        return proposalConnectionString();
      });
    await expect(Promise.all([read("fixture-A"), read("fixture-B")])).resolves.toEqual([
      "fixture-A",
      "fixture-B",
    ]);
    expect(() => proposalConnectionString()).toThrow();
    expect(() => withProposalBinding({}, proposalConnectionString)).toThrow();
  });
});

describe("Nitro request runtime binding", () => {
  it("uses only request-local Cloudflare metadata and fails closed without it", async () => {
    const request = new Request("https://master.neroxa.ia.br/");
    const first = Object.assign(request, {
      runtime: { cloudflare: { env: { NEROXA_PROMISSAO_DB: { connectionString: "fixture-a" } } } },
    });
    const second = Object.assign(new Request(request.url), {
      runtime: { cloudflare: { env: { NEROXA_PROMISSAO_DB: { connectionString: "fixture-b" } } } },
    });
    const read = (req: Request) =>
      withProposalRequestBinding(req, async () => {
        await Promise.resolve();
        return proposalConnectionString();
      });
    await expect(Promise.all([read(first), read(second)])).resolves.toEqual([
      "fixture-a",
      "fixture-b",
    ]);
    expect(() =>
      withProposalRequestBinding(new Request(request.url), proposalConnectionString),
    ).toThrow();
    expect(() => proposalConnectionString()).toThrow();
  });
});
