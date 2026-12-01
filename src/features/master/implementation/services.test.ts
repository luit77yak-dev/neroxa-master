import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const { rpc, getSession } = vi.hoisted(() => ({
  rpc: vi.fn(),
  getSession: vi.fn(),
}));

vi.mock("@/integrations/supabase/client", () => ({
  supabase: { rpc, auth: { getSession } },
}));

import { prepareImplementationFromSubscription } from "./services";

describe("prepareImplementationFromSubscription", () => {
  const subscriptionId = "12345678-1234-4234-8234-123456789001";
  const instanceId = "12345678-1234-4234-8234-123456789002";
  const organizationId = "12345678-1234-4234-8234-123456789003";
  const auditId = "12345678-1234-4234-8234-123456789004";
  const input = { subscriptionId, name: "  Minha Loja  ", slug: " Minha-Loja " };
  const fetchMock = vi.fn();

  function receipt(overrides: Record<string, unknown> = {}) {
    return Response.json({
      id: instanceId,
      organization_id: organizationId,
      subscription_id: subscriptionId,
      audit_id: auditId,
      committed: true,
      ...overrides,
    });
  }

  beforeEach(() => {
    vi.clearAllMocks();
    getSession.mockResolvedValue({ data: { session: { access_token: "synthetic" } }, error: null });
    vi.stubGlobal("window", { location: { protocol: "https:" } });
    vi.stubGlobal("fetch", fetchMock);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("normalizes the name and slug and sends a fixed authenticated private request", async () => {
    fetchMock.mockResolvedValueOnce(receipt());
    await expect(prepareImplementationFromSubscription(input)).resolves.toBe(instanceId);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    const [url, options] = fetchMock.mock.calls[0];
    expect(url).toBe("/api/commercial/master/onboarding/prepare-implementation");
    expect(options.method).toBe("POST");
    expect(options.credentials).toBe("same-origin");
    expect(options.redirect).toBe("error");
    expect(options.headers.Authorization).toBe("Bearer synthetic");
    expect(options.headers["X-Neroxa-Request-Nonce"]).toMatch(/^[a-f0-9]{64}$/);
    expect(JSON.parse(options.body)).toEqual({
      subscription_id: subscriptionId,
      name: "Minha Loja",
      slug: "minha-loja",
    });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("rejects failed operations without retry or RPC fallback", async () => {
    fetchMock.mockResolvedValueOnce(new Response(null, { status: 403 }));
    await expect(prepareImplementationFromSubscription(input)).rejects.toThrow(
      "Operação não confirmada",
    );
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(rpc).not.toHaveBeenCalled();
  });

  it("rejects a receipt for another subscription", async () => {
    fetchMock.mockResolvedValueOnce(receipt({ subscription_id: instanceId }));
    await expect(prepareImplementationFromSubscription(input)).rejects.toThrow("Escopo inválido");
  });

  it("rejects a receipt without a committed audit", async () => {
    fetchMock.mockResolvedValueOnce(receipt({ audit_id: null, committed: false }));
    await expect(prepareImplementationFromSubscription(input)).rejects.toThrow(
      "Mutação não confirmada",
    );
  });

  it("does not send a request without a session", async () => {
    getSession.mockResolvedValueOnce({ data: { session: null }, error: null });
    await expect(prepareImplementationFromSubscription(input)).rejects.toThrow(
      "Sessão administrativa necessária",
    );
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("rejects insecure origins before contacting the server", async () => {
    vi.stubGlobal("window", { location: { protocol: "http:" } });
    await expect(prepareImplementationFromSubscription(input)).rejects.toThrow(
      "Origem privada necessária",
    );
    expect(fetchMock).not.toHaveBeenCalled();
  });
});

describe("private implementation operations", () => {
  const instanceId = "12345678-1234-4234-8234-123456789002";
  const organizationId = "12345678-1234-4234-8234-123456789003";
  const auditId = "12345678-1234-4234-8234-123456789004";
  const jobId = "12345678-1234-4234-8234-123456789005";
  const retryId = "12345678-1234-4234-8234-123456789006";
  const fetchMock = vi.fn();
  const job = {
    id: jobId,
    organization_id: organizationId,
    system_instance_id: instanceId,
    action: "PROVISION_INSTANCE",
    status: "FAILED" as const,
    payload: { instance_id: instanceId },
    error_message: "timeout",
    started_at: null,
    completed_at: null,
    created_at: "2026-10-07T00:00:00Z",
  };

  function receipt(id: string, overrides: Record<string, unknown> = {}) {
    return Response.json({
      id,
      organization_id: organizationId,
      audit_id: auditId,
      committed: true,
      ...overrides,
    });
  }

  function expectRequest(operation: string, body: Record<string, unknown>) {
    expect(fetchMock).toHaveBeenCalledTimes(1);
    const [url, options] = fetchMock.mock.calls[0];
    expect(url).toBe("/api/commercial/master/operations/" + operation);
    expect(options.method).toBe("POST");
    expect(options.credentials).toBe("same-origin");
    expect(options.redirect).toBe("error");
    expect(options.cache).toBe("no-store");
    expect(options.headers.Authorization).toBe("Bearer synthetic");
    expect(options.headers["X-Neroxa-Request-Nonce"]).toMatch(/^[a-f0-9]{64}$/);
    expect(JSON.parse(options.body)).toEqual(body);
    expect(rpc).not.toHaveBeenCalled();
  }

  beforeEach(() => {
    vi.resetAllMocks();
    getSession.mockResolvedValue({ data: { session: { access_token: "synthetic" } }, error: null });
    vi.stubGlobal("window", { location: { protocol: "https:" } });
    vi.stubGlobal("fetch", fetchMock);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("calls the fixed private instance transition and validates its receipt", async () => {
    const { updateImplementationInstanceStatus } = await import("./services");
    fetchMock.mockResolvedValueOnce(receipt(instanceId));
    await expect(
      updateImplementationInstanceStatus({ id: instanceId, status: "SUSPENDED" }),
    ).resolves.toBeUndefined();
    expectRequest("instance-status", { id: instanceId, status: "SUSPENDED" });
  });

  it("rejects denied instance transitions without retries or RPC fallback", async () => {
    const { updateImplementationInstanceStatus } = await import("./services");
    fetchMock.mockResolvedValueOnce(new Response(null, { status: 422 }));
    await expect(
      updateImplementationInstanceStatus({ id: instanceId, status: "ACTIVE" }),
    ).rejects.toThrow("Operação não confirmada");
    expectRequest("instance-status", { id: instanceId, status: "ACTIVE" });
  });

  it("uses the fixed private retry operation and returns the confirmed related job", async () => {
    const { retryProvisioningJob } = await import("./services");
    fetchMock.mockResolvedValueOnce(receipt(jobId, { related_id: retryId }));
    await expect(retryProvisioningJob(job)).resolves.toBe(retryId);
    expectRequest("retry-job", { id: jobId });
  });

  it("rejects a denied retry without repeating it or falling back to RPC", async () => {
    const { retryProvisioningJob } = await import("./services");
    fetchMock.mockResolvedValueOnce(new Response(null, { status: 422 }));
    await expect(retryProvisioningJob(job)).rejects.toThrow("Operação não confirmada");
    expectRequest("retry-job", { id: jobId });
  });

  it("rejects an instance transition receipt for a different instance", async () => {
    const { updateImplementationInstanceStatus } = await import("./services");
    fetchMock.mockResolvedValueOnce(receipt(jobId));
    await expect(
      updateImplementationInstanceStatus({ id: instanceId, status: "SUSPENDED" }),
    ).rejects.toThrow("Mutação não confirmada");
    expectRequest("instance-status", { id: instanceId, status: "SUSPENDED" });
  });

  it("rejects a retry without a committed audit", async () => {
    const { retryProvisioningJob } = await import("./services");
    fetchMock.mockResolvedValueOnce(receipt(jobId, { audit_id: null, related_id: retryId }));
    await expect(retryProvisioningJob(job)).rejects.toThrow("Mutação não confirmada");
    expectRequest("retry-job", { id: jobId });
  });
});
