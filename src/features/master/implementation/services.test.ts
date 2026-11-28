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

describe("updateImplementationInstanceStatus", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it("calls the controlled instance status transition RPC", async () => {
    rpc.mockResolvedValue({ data: "SUSPENDED", error: null });

    await expect(
      (await import("./services")).updateImplementationInstanceStatus({
        id: "instance-123",
        status: "SUSPENDED",
      }),
    ).resolves.toBeUndefined();

    expect(rpc).toHaveBeenCalledWith("transition_neroxa_instance_status", {
      p_instance_id: "instance-123",
      p_status: "SUSPENDED",
    });
  });

  it("propagates instance status transition errors", async () => {
    rpc.mockResolvedValue({
      data: null,
      error: { message: "Uma instância arquivada não pode ter o status alterado" },
    });

    await expect(
      (await import("./services")).updateImplementationInstanceStatus({
        id: "instance-123",
        status: "ACTIVE",
      }),
    ).rejects.toThrow("Uma instância arquivada não pode ter o status alterado");
  });
});

describe("retryProvisioningJob", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it("uses the controlled retry RPC", async () => {
    rpc.mockResolvedValue({ data: "job-456", error: null });

    const { retryProvisioningJob } = await import("./services");

    await expect(
      retryProvisioningJob({
        id: "job-123",
        organization_id: "org-123",
        system_instance_id: "instance-123",
        action: "PROVISION_INSTANCE",
        status: "FAILED",
        payload: { instance_id: "instance-123" },
        error_message: "timeout",
        started_at: null,
        completed_at: null,
        created_at: "2026-10-07T00:00:00Z",
      }),
    ).resolves.toBe("job-456");

    expect(rpc).toHaveBeenCalledWith("retry_neroxa_provisioning_job", {
      p_job_id: "job-123",
    });
  });

  it("propagates retry RPC errors", async () => {
    rpc.mockResolvedValue({
      data: null,
      error: { message: "Somente jobs falhos ou cancelados podem ser tentados novamente" },
    });

    const { retryProvisioningJob } = await import("./services");

    await expect(
      retryProvisioningJob({
        id: "job-123",
        organization_id: "org-123",
        system_instance_id: "instance-123",
        action: "PROVISION_INSTANCE",
        status: "FAILED",
        payload: {},
        error_message: "erro",
        started_at: null,
        completed_at: null,
        created_at: "2026-10-07T00:00:00Z",
      }),
    ).rejects.toThrow("Somente jobs falhos ou cancelados podem ser tentados novamente");
  });
});
