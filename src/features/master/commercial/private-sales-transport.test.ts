import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const { getSession, rpc } = vi.hoisted(() => ({ getSession: vi.fn(), rpc: vi.fn() }));
vi.mock("@/integrations/supabase/client", () => ({
  supabase: { auth: { getSession }, rpc },
}));

import { createContractFromProposal, createProposal, updateContractStatus } from "./services";
import { salesOverview, salesRequest } from "./private-sales-transport";

const clientId = "12345678-1234-4234-8234-123456789001";
const planId = "12345678-1234-4234-8234-123456789002";
const id = "12345678-1234-4234-8234-123456789003";
const auditId = "12345678-1234-4234-8234-123456789004";
const fetchMock = vi.fn();
const receipt = (overrides: Record<string, unknown> = {}) =>
  Response.json({
    id,
    organization_id: clientId,
    audit_id: auditId,
    committed: true,
    ...overrides,
  });

describe("private sales consumer", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    getSession.mockResolvedValue({ data: { session: { access_token: "synthetic" } }, error: null });
    vi.stubGlobal("window", { location: { protocol: "https:" } });
    vi.stubGlobal("fetch", fetchMock);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("sends only the fixed proposal inputs and never browser-authoritative prices", async () => {
    fetchMock.mockResolvedValueOnce(receipt());
    await expect(createProposal({ clientId, planId, title: "  Teste  " })).resolves.toBe(id);
    const [url, options] = fetchMock.mock.calls[0];
    expect(url).toBe("/api/commercial/master/sales/create-proposal");
    expect(options.method).toBe("POST");
    expect(options.headers.Authorization).toBe("Bearer synthetic");
    expect(options.headers["X-Neroxa-Request-Nonce"]).toMatch(/^[a-f0-9]{64}$/);
    expect(JSON.parse(options.body)).toEqual({
      client_id: clientId,
      plan_id: planId,
      title: "Teste",
      notes: null,
      valid_until: null,
    });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("rejects a proposal receipt from another client", async () => {
    fetchMock.mockResolvedValueOnce(receipt({ organization_id: planId }));
    await expect(createProposal({ clientId, planId, title: "Teste" })).rejects.toThrow(
      "Escopo inválido",
    );
  });

  it("rejects a contract receipt tied to a different proposal", async () => {
    fetchMock.mockResolvedValueOnce(receipt({ proposal_id: planId }));
    await expect(createContractFromProposal(id)).rejects.toThrow("Escopo inválido");
  });

  it("requires committed audit before reporting activation", async () => {
    fetchMock.mockResolvedValueOnce(receipt({ committed: false, subscription_id: null }));
    await expect(updateContractStatus(id, "ACTIVE")).rejects.toThrow("Mutação não confirmada");
  });

  it("rejects non-admitted transitions without direct API fallback", async () => {
    await expect(updateContractStatus(id, "SUSPENDED")).rejects.toThrow("ainda não admitida");
    expect(fetchMock).not.toHaveBeenCalled();
    expect(rpc).not.toHaveBeenCalled();
  });

  it("does not retry a failed mutation", async () => {
    fetchMock.mockResolvedValueOnce(new Response(null, { status: 503 }));
    await expect(salesRequest("activate-contract", { id })).rejects.toThrow(
      "Operação não confirmada",
    );
    expect(fetchMock).toHaveBeenCalledTimes(1);
  });

  it("rejects public capabilities in the private overview", async () => {
    fetchMock.mockResolvedValueOnce(
      Response.json({ proposals: [{ id, public_token: id }], contracts: [], clients: [] }),
    );
    await expect(salesOverview()).rejects.toThrow("Projeção comercial inválida");
  });

  it("does not contact the backend without an authenticated session", async () => {
    getSession.mockResolvedValueOnce({ data: { session: null }, error: null });
    await expect(salesOverview()).rejects.toThrow("Sessão administrativa necessária");
    expect(fetchMock).not.toHaveBeenCalled();
  });
});
