import { describe, expect, it, vi } from "vitest";
import { executePromissaoDelivery, type DeliveryInput } from "./promissao-delivery";
import { allowOwnerDeliveryRequest, proposalOwnerOrigin } from "./proposal-owner-surface";

const id = "90000000-0000-4000-8000-000000000001";
const staff = "https://master.neroxa.ia.br";
const actionPath = "/_serverFn/delivery-fixture";
const claims = {
  sub: "90000000-0000-4000-8000-000000000002",
  session_id: "90000000-0000-4000-8000-000000000003",
  role: "authenticated",
  aud: "authenticated",
  aal: "aal2",
  iss: "https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1",
  exp: 1_900_000_000,
} as const;
const env = {
  NEROXA_PROMISSAO_DELIVERY_ENABLED: "true",
  NEROXA_PROMISSAO_DELIVERY_OWNER_ENABLED: "true",
  NEROXA_PROMISSAO_DELIVERY_CONTRACT_ID: id,
};
const post = (host: string, origin = host) =>
  new Request(host + actionPath, { method: "POST", headers: { Origin: origin } });

describe("Promissão delivery transport", () => {
  it("uses only the dedicated owner login for customer signature and preserves the exact packet", async () => {
    const query = vi.fn().mockResolvedValue({ rows: [{ receipt: { ok: true } }] });
    const write = {
      id,
      action: "customer_sign",
      expected: '{"instrument":{"sha256":"fixture"}}',
      name: "Cliente",
      confirmed: true,
    } as const;
    await expect(
      executePromissaoDelivery(post(proposalOwnerOrigin), write, claims, env, {
        owner: query,
        staff: vi.fn(),
      }),
    ).resolves.toEqual({ ok: true });
    expect(query).toHaveBeenCalledExactlyOnceWith(
      "select neroxa_promissao_delivery.owner($1::text,$2::jsonb,$3::uuid,$4::jsonb) as receipt",
      [
        "customer_sign",
        JSON.stringify(claims),
        id,
        JSON.stringify({
          expected: { instrument: { sha256: "fixture" } },
          name: "Cliente",
          confirmed: true,
        }),
      ],
    );
  });

  it("binds the approved packet to the requested proposal and forwards only its text", async () => {
    const body =
      "Instrumento sintético aprovado para conferir o vínculo da proposta exata. ".repeat(3);
    const hash = new Uint8Array(
      await crypto.subtle.digest("SHA-256", new TextEncoder().encode(body)),
    );
    const sha256 = [...hash].map((b) => b.toString(16).padStart(2, "0")).join("");
    const query = vi.fn().mockResolvedValue({ rows: [{ receipt: { issued: true } }] });
    await executePromissaoDelivery(
      post(staff),
      { action: "issue_instrument", id, proposalId: claims.sub, body, sha256, confirmed: true },
      claims,
      env,
      {
        owner: vi.fn(),
        staff: query,
      },
    );
    expect(query).toHaveBeenCalledExactlyOnceWith(
      "select neroxa_promissao_delivery.staff($1::text,$2::jsonb,$3::uuid,$4::jsonb) as receipt",
      [
        "issue_contract",
        JSON.stringify(claims),
        id,
        JSON.stringify({ body, proposal_id: claims.sub }),
      ],
    );
  });

  it("rejects closed, cross-channel, cross-origin, mismatched contract and AAL1 before SQL", async () => {
    const query = vi.fn();
    const calls = { owner: query, staff: query };
    const input = { action: "review_contract", id } as const;
    for (const fn of [
      () => executePromissaoDelivery(post(proposalOwnerOrigin), input, claims, {}, calls),
      () =>
        executePromissaoDelivery(
          post(proposalOwnerOrigin),
          input,
          claims,
          { ...env, NEROXA_PROPOSAL_ONLY_ENABLED: "true" },
          calls,
        ),
      () => executePromissaoDelivery(post(staff), input, claims, env, calls),
      () => executePromissaoDelivery(post(proposalOwnerOrigin, staff), input, claims, env, calls),
      () =>
        executePromissaoDelivery(
          post(proposalOwnerOrigin),
          { ...input, id: claims.sub },
          claims,
          env,
          calls,
        ),
      () =>
        executePromissaoDelivery(
          post(proposalOwnerOrigin),
          input,
          { ...claims, aal: "aal1" },
          env,
          calls,
        ),
      () =>
        executePromissaoDelivery(post(staff), { action: "issue_contract", id }, claims, env, calls),
    ]) {
      await expect(fn()).rejects.toThrow();
    }
    expect(query).not.toHaveBeenCalled();
  });

  it("makes a single parameterized conversion request and never retries an ambiguous reply", async () => {
    const db = vi.fn().mockRejectedValue(new Error("connection lost"));
    const command: DeliveryInput = {
      id,
      action: "convert",
      instanceId: claims.session_id,
      confirmed: true,
    };
    await expect(
      executePromissaoDelivery(post(staff), command, claims, env, { staff: db, owner: vi.fn() }),
    ).rejects.toThrow();
    expect(db).toHaveBeenCalledTimes(1);
  });

  it("exposes only the bound owner pages and exact compiled action route", () => {
    const options = { enabled: true, actionPath, contractId: id };
    const allowed = (path: string) =>
      allowOwnerDeliveryRequest(new Request(proposalOwnerOrigin + path), options);
    expect(allowed("/assinar-contrato?customId=" + id)).toBe(true);
    expect(allowed("/assinar-contrato?customId=" + id + "&review=training")).toBe(true);
    expect(allowed("/master-recovery?customId=" + id + "&flow=contract")).toBe(true);
    expect(allowed("/assinar-contrato?customId=" + claims.sub)).toBe(false);
    expect(allowed("/assinar-contrato?customId=" + id + "&review=provider")).toBe(false);
    expect(allowed("/assinar-contrato?customId=" + id + "&token=legacy")).toBe(false);
    expect(allowed("/master-comercial?customId=" + id)).toBe(false);
    expect(allowOwnerDeliveryRequest(post(proposalOwnerOrigin), options)).toBe(true);
    expect(
      allowOwnerDeliveryRequest(post(proposalOwnerOrigin), {
        ...options,
        actionPath: "/_serverFn/other",
      }),
    ).toBe(false);
  });
});
