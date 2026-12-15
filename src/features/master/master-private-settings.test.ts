import { describe, expect, it, vi } from "vitest";
import { createPrivateMasterReads } from "./master-private-reads";

const profile = {
  entity_type: "INDIVIDUAL",
  trade_name: "Fixture",
  legal_name: "Fixture",
  tax_id: "",
  signer_name: "Fixture",
  signer_role: "Responsável",
};

const settings = {
  revision: "a".repeat(32),
  platform: {
    name: "Neroxa",
    timezone: "America/Sao_Paulo",
    currency: "BRL",
    maintenance_mode: false,
  },
  security: {
    session_timeout_minutes: 480,
    require_reauthentication_for_sensitive_actions: true,
  },
  legal_profile: profile,
};

function fixture(
  response: unknown,
  options: { origin?: string; token?: string; status?: number } = {},
) {
  const fetcher = vi
    .fn<typeof fetch>()
    .mockImplementation(async () => Response.json(response, { status: options.status ?? 200 }));
  const client = createPrivateMasterReads({
    getSession: async () => ({
      data: {
        session: options.token === "" ? null : { access_token: options.token ?? "fixture-token" },
      },
      error: null,
    }),
    origin: () => options.origin ?? "https://master.neroxa.ia.br",
    fetcher,
    nonce: () => "a".repeat(64),
  });
  return { client, fetcher };
}

describe("private settings reads after PR115 hosted regression", () => {
  it("reads legal profile through the existing authenticated private operations endpoint", async () => {
    const { client, fetcher } = fixture(profile);
    expect(await client.legalProfile()).toEqual(profile);
    expect(fetcher).toHaveBeenCalledTimes(1);
    expect(fetcher).toHaveBeenCalledWith(
      "/api/commercial/master/operations/legal-profile",
      expect.objectContaining({
        method: "POST",
        credentials: "same-origin",
        redirect: "error",
        cache: "no-store",
        headers: expect.objectContaining({
          Authorization: "Bearer fixture-token",
          "X-Neroxa-Request-Nonce": "a".repeat(64),
        }),
        body: "{}",
      }),
    );
  });

  it("reads the validated settings snapshot without a Data API fallback", async () => {
    const { client, fetcher } = fixture(settings);
    expect(await client.settings()).toEqual(settings);
    expect(fetcher).toHaveBeenCalledTimes(1);
    expect(fetcher.mock.calls[0][0]).toBe("/api/commercial/master/operations/settings-snapshot");
  });

  it("does not invent a missing legal identity", async () => {
    const { client } = fixture({ ...profile, legal_name: null });
    await expect(client.legalProfile()).rejects.toThrow("Perfil jurídico não confirmado.");
  });

  it("rejects malformed settings rather than substituting defaults", async () => {
    const { client } = fixture({ ...settings, revision: "invalid" });
    await expect(client.settings()).rejects.toThrow("Configurações inválidas.");
  });

  it("does not use a public fallback after HTTP 503", async () => {
    const { client, fetcher } = fixture({ message: "unavailable" }, { status: 503 });
    await expect(client.legalProfile()).rejects.toThrow("HTTP 503");
    expect(fetcher).toHaveBeenCalledTimes(1);
  });

  it("rejects missing sessions before network access", async () => {
    const { client, fetcher } = fixture(profile, { token: "" });
    await expect(client.legalProfile()).rejects.toThrow("Sessão administrativa necessária.");
    expect(fetcher).not.toHaveBeenCalled();
  });

  it("rejects other origins before network access", async () => {
    const { client, fetcher } = fixture(profile, { origin: "https://example.invalid" });
    await expect(client.settings()).rejects.toThrow("Origem comercial privada necessária.");
    expect(fetcher).not.toHaveBeenCalled();
  });
});
