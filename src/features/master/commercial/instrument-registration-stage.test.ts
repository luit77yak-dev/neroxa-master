import { describe, expect, it } from "vitest";
import { verifiedCommercialClaims } from "./custom-commercial-transport";
import {
  assertInstrumentRegistrationStage,
  mayPreparePromissaoInstrument,
} from "./instrument-registration-stage";

const id = "70000000-0000-4000-8000-000000000099";
const operator = "10000000-0000-4000-8000-000000000001";
const session = "20000000-0000-4000-8000-000000000001";
const proposalId = "60000000-0000-4000-8000-000000000001";
const clientId = "30000000-0000-4000-8000-000000000001";
const now = 1000;
const input = {
  id,
  version: 1,
  body: "Synthetic document only. ".repeat(8),
  sha256: "a".repeat(64),
  confirmed: true as const,
};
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
  NEROXA_CUSTOM_COMMERCIAL_ENABLED: "true",
  NEROXA_PROPOSAL_ONLY_ENABLED: "true",
  NEROXA_INSTRUMENT_REGISTRATION_ENABLED: "true",
  NEROXA_CONTRACT_DRAFT_ID: id,
  NEROXA_INSTRUMENT_OPERATOR_ID: operator,
  NEROXA_INSTRUMENT_SESSION_ID: session,
  NEROXA_INSTRUMENT_SHA256: input.sha256,
  NEROXA_INSTRUMENT_STARTS_AT: "900",
  NEROXA_INSTRUMENT_EXPIRES_AT: "1050",
};
const request = new Request("https://master.neroxa.ia.br/_serverFn/test", {
  method: "POST",
  headers: { origin: "https://master.neroxa.ia.br" },
});

describe("independent instrument registration stage", () => {
  it("requires the narrow grant while retaining the proposal-only fence", () => {
    expect(() => {
      assertInstrumentRegistrationStage(request, input, claims, env, now);
    }).not.toThrow();
    for (const key of [
      "NEROXA_CUSTOM_COMMERCIAL_ENABLED",
      "NEROXA_PROPOSAL_ONLY_ENABLED",
      "NEROXA_INSTRUMENT_REGISTRATION_ENABLED",
    ]) {
      expect(() => {
        assertInstrumentRegistrationStage(request, input, claims, { ...env, [key]: "false" }, now);
      }).toThrow();
    }
  });

  it("rejects cross-origin requests, changed documents, identities and expired grants", () => {
    const owner = new Request("https://propostas.neroxa.ia.br/_serverFn/test", {
      method: "POST",
      headers: { origin: "https://propostas.neroxa.ia.br" },
    });
    expect(() => {
      assertInstrumentRegistrationStage(owner, input, claims, env, now);
    }).toThrow();
    for (const changed of [
      { ...input, id: proposalId },
      { ...input, version: 2 },
      { ...input, sha256: "b".repeat(64) },
    ]) {
      expect(() => {
        assertInstrumentRegistrationStage(request, changed, claims, env, now);
      }).toThrow();
    }
    for (const changed of [
      { ...claims, sub: clientId },
      { ...claims, session_id: proposalId },
      { ...claims, aal: "aal1" as const },
      { ...claims, exp: now },
    ]) {
      expect(() => {
        assertInstrumentRegistrationStage(request, input, changed, env, now);
      }).toThrow();
    }
    expect(() => {
      assertInstrumentRegistrationStage(request, input, claims, env, 1050);
    }).toThrow();
  });
});

const terms = {
  client_id: clientId,
  plan_id: "50000000-0000-4000-8000-000000000001",
  system_id: "40000000-0000-4000-8000-000000000001",
  commercial_model: "SUBSCRIPTION",
  billing_period: "MONTHLY",
  currency: "BRL",
  recurring_value: 99.9,
  setup_value: 149.9,
  maintenance_value: null,
  custom_scope_version: 1,
  custom_scope: [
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
} as const;

const proposal = { ...terms, id: proposalId, status: "ACCEPTED" as const };
const contract = {
  ...terms,
  proposal_id: proposalId,
  status: "DRAFT" as const,
  signature_status: "NOT_SENT" as const,
  version: 1,
};

describe("instrument preparation display", () => {
  it("shows preparation only for matching accepted commercial terms", () => {
    expect(mayPreparePromissaoInstrument(contract, proposal)).toBe(true);
    expect(mayPreparePromissaoInstrument(contract, undefined)).toBe(false);
    expect(mayPreparePromissaoInstrument(contract, { ...proposal, status: "SENT" })).toBe(false);
    expect(mayPreparePromissaoInstrument({ ...contract, status: "ACTIVE" }, proposal)).toBe(false);
    expect(mayPreparePromissaoInstrument({ ...contract, setup_value: 0 }, proposal)).toBe(false);
    expect(mayPreparePromissaoInstrument({ ...contract, client_id: id }, proposal)).toBe(false);
    const wrongScope = { ...contract, custom_scope: ["central"] };
    expect(mayPreparePromissaoInstrument(wrongScope, proposal)).toBe(false);
  });
});
