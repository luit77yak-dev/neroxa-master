import { describe, expect, it, vi } from "vitest";
import { executePrivateOwnerProposalAction } from "./proposal-private-owner-transport";
import { verifiedCommercialClaims } from "./custom-commercial-transport";
import {
  ownerProposalConnectionString,
  proposalConnectionString,
  withProposalRequestBinding,
} from "./proposal-private-binding.server";

const pid = "75000000-0000-4000-8000-000000000001";
const org = "30000000-0000-4000-8000-000000000001";
const owner = "10000000-0000-4000-8000-000000000002";
const session = "20000000-0000-4000-8000-000000000002";
const now = 1000;
const origin = "https://propostas.neroxa.ia.br";
const path = "/_serverFn/fixture";
const claims = verifiedCommercialClaims(
  {
    sub: owner,
    session_id: session,
    role: "authenticated",
    aud: "authenticated",
    iss: "https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1",
    aal: "aal1",
    exp: 1100,
  },
  owner,
  owner,
  now,
);
const env = {
  NEROXA_OWNER_PROPOSAL_ENABLED: "true",
  NEROXA_OWNER_PROPOSAL_ACTION_PATH: path,
  NEROXA_PROMISSAO_OWNER_TRANSPORT_ENABLED: "true",
  NEROXA_CUSTOM_COMMERCIAL_ENABLED: "true",
  NEROXA_PROPOSAL_ONLY_ENABLED: "true",
  NEROXA_PROMISSAO_OWNER_ID: owner,
  NEROXA_PROMISSAO_OWNER_SESSION_ID: session,
  NEROXA_PROPOSAL_ONLY_ID: pid,
  NEROXA_PROPOSAL_ONLY_CLIENT_ID: org,
  NEROXA_PROMISSAO_OWNER_STARTS_AT: "900",
  NEROXA_PROMISSAO_OWNER_EXPIRES_AT: "1050",
};
const request = new Request(origin + path, { method: "POST", headers: { origin } });
const doc = {
  id: pid,
  client_id: org,
  plan_id: owner,
  system_id: session,
  version: 1,
  title: "Promissão — Food Personalizado",
  notes:
    "Implantação na entrega; mensalidade somente após aceite operacional expresso. Escopo sujeito ao aceite operacional. Não inclui integração automática iFood nem atendimento por voz.",
  valid_until: "2026-12-31",
  commercial_model: "SUBSCRIPTION",
  period: "MONTHLY",
  currency: "BRL",
  recurring: 99.9,
  setup: 149.9,
  maintenance: null,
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
  scope_version: 1,
  recurring_start: "AFTER_DOCUMENTED_OPERATIONAL_ACCEPTANCE",
  setup_charge: "SEPARATE_AS_SIGNED",
};
describe("Private owner proposal transport", () => {
  it("reads only the exact document and sends a confirmed decision to the fixed wrapper", async () => {
    const query = vi
      .fn()
      .mockResolvedValueOnce({ rows: [{ receipt: doc }] })
      .mockResolvedValueOnce({ rows: [{ receipt: { ok: true } }] });
    await expect(
      executePrivateOwnerProposalAction(
        request,
        { action: "review_proposal", id: pid },
        claims,
        env,
        query,
        now,
      ),
    ).resolves.toEqual(doc);
    expect(query).toHaveBeenNthCalledWith(
      1,
      "select neroxa_promissao_transport.review_proposal($1::jsonb,$2::uuid,$3::uuid) as receipt",
      [JSON.stringify(claims), pid, org],
    );
    await expect(
      executePrivateOwnerProposalAction(
        request,
        {
          action: "decide_proposal",
          id: pid,
          expected: JSON.stringify(doc),
          decision: "ACCEPTED",
          confirmed: true,
        },
        claims,
        env,
        query,
        now,
      ),
    ).resolves.toEqual({ ok: true });
    expect(query).toHaveBeenNthCalledWith(
      2,
      "select neroxa_promissao_transport.decide_proposal($1::jsonb,$2::uuid,$3::uuid,$4::jsonb) as receipt",
      [
        JSON.stringify(claims),
        pid,
        org,
        JSON.stringify({ expected: doc, decision: "ACCEPTED", confirmed: true }),
      ],
    );
  });
  it("rejects disabled, wrong owner/session/host, expired and non-owner actions before SQL", async () => {
    const query = vi.fn();
    const action = { action: "review_proposal", id: pid } as const;
    for (const [r, c, e, t] of [
      [request, claims, {}, now],
      [request, { ...claims, sub: org }, env, now],
      [request, { ...claims, session_id: org }, env, now],
      [request, claims, env, 1050],
      [
        new Request("https://master.neroxa.ia.br" + path, { method: "POST", headers: { origin } }),
        claims,
        env,
        now,
      ],
      [
        new Request(origin + "/_serverFn/other", { method: "POST", headers: { origin } }),
        claims,
        env,
        now,
      ],
    ] as const) {
      await expect(executePrivateOwnerProposalAction(r, action, c, e, query, t)).rejects.toThrow();
    }
    await expect(
      executePrivateOwnerProposalAction(
        request,
        { action: "send_proposal", id: pid },
        claims,
        env,
        query,
        now,
      ),
    ).rejects.toThrow();
    expect(query).not.toHaveBeenCalled();
  });
  it("rejects altered terms or invalid receipts and never retries", async () => {
    const query = vi.fn().mockResolvedValueOnce({ rows: [{ receipt: { ...doc, recurring: 1 } }] });
    await expect(
      executePrivateOwnerProposalAction(
        request,
        { action: "review_proposal", id: pid },
        claims,
        env,
        query,
        now,
      ),
    ).rejects.toThrow();
    query.mockReset();
    const decide = {
      action: "decide_proposal",
      id: pid,
      expected: JSON.stringify({ ...doc, setup: 0 }),
      decision: "ACCEPTED",
      confirmed: true,
    } as const;
    await expect(
      executePrivateOwnerProposalAction(request, decide, claims, env, query, now),
    ).rejects.toThrow();
    expect(query).not.toHaveBeenCalled();
    query.mockRejectedValueOnce(new Error("ambiguous"));
    await expect(
      executePrivateOwnerProposalAction(
        request,
        { ...decide, expected: JSON.stringify(doc) },
        claims,
        env,
        query,
        now,
      ),
    ).rejects.toThrow();
    expect(query).toHaveBeenCalledTimes(1);
  });
  it("isolates both bindings by host and request, with no fallback", async () => {
    const bindings = {
      NEROXA_PROMISSAO_DB: { connectionString: "staff" },
      NEROXA_PROMISSAO_OWNER_DB: { connectionString: "owner" },
    };
    const req = (url: string, env: unknown) =>
      Object.assign(new Request(url), { runtime: { cloudflare: { env } } });
    await Promise.all([
      withProposalRequestBinding(req("https://master.neroxa.ia.br", bindings), async () => {
        await Promise.resolve();
        expect(proposalConnectionString()).toBe("staff");
        expect(() => ownerProposalConnectionString()).toThrow();
      }),
      withProposalRequestBinding(req(origin, bindings), async () => {
        await Promise.resolve();
        expect(ownerProposalConnectionString()).toBe("owner");
        expect(() => proposalConnectionString()).toThrow();
      }),
    ]);
    expect(() =>
      withProposalRequestBinding(
        req(origin, { NEROXA_PROMISSAO_DB: bindings.NEROXA_PROMISSAO_DB }),
        ownerProposalConnectionString,
      ),
    ).toThrow();
    expect(() => ownerProposalConnectionString()).toThrow();
  });
});
