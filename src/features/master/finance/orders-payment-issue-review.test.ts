import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const { getSession } = vi.hoisted(() => ({ getSession: vi.fn() }));
vi.mock("@/integrations/supabase/client", () => ({
  supabase: { auth: { getSession } },
}));

import { issueOrdersPaymentReview } from "./orders-payment-issue-review";
import type { Invoice } from "./types";

const id = "12345678-1234-4234-8234-123456789001";
const org = "12345678-1234-4234-8234-123456789002";
const sub = "12345678-1234-4234-8234-123456789003";
const audit = "12345678-1234-4234-8234-123456789004";
const origin = "https://checkout.example.invalid";
const token = "a".repeat(64);
const invoice = {
  id,
  client_id: org,
  subscription_id: sub,
  status: "PENDING",
  total_amount: 99,
  contract: { status: "ACTIVE" },
  gateway_provider: null,
  gateway_payment_id: null,
  gateway_event_id: null,
} as Invoice;
const fetchMock = vi.fn();
const receipt = (overrides: Record<string, unknown> = {}) =>
  Response.json({
    id,
    organization_id: org,
    subscription_id: sub,
    audit_id: audit,
    committed: true,
    token,
    expires_at: new Date(Date.now() + 60000).toISOString(),
    ...overrides,
  });

describe("closed Master payment issue", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    getSession.mockResolvedValue({ data: { session: { access_token: "synthetic" } }, error: null });
    vi.stubGlobal("window", { location: { protocol: "https:" } });
    vi.stubGlobal("fetch", fetchMock);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("does not issue without an admitted destination", async () => {
    await expect(issueOrdersPaymentReview("FINANCE", invoice, null)).rejects.toThrow();
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("does not issue to an invalid origin", async () => {
    await expect(issueOrdersPaymentReview("FINANCE", invoice, "http://invalid")).rejects.toThrow();
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it.each(["ADMIN", "SUPPORT"] as const)("denies %s in the browser", async (role) => {
    await expect(issueOrdersPaymentReview(role, invoice, origin)).rejects.toThrow();
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("denies a paid invoice", async () => {
    await expect(
      issueOrdersPaymentReview("FINANCE", { ...invoice, status: "PAID" }, origin),
    ).rejects.toThrow();
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("issues only the invoice id and constructs a fragment link after a scoped receipt", async () => {
    fetchMock.mockResolvedValueOnce(receipt());
    const result = await issueOrdersPaymentReview("FINANCE", invoice, origin);
    expect(result.url).toBe(origin + "/orders/checkout#token=" + token);
    const [path, options] = fetchMock.mock.calls[0];
    expect(path).toBe("/api/commercial/master/finance/issue-orders-payment-link");
    expect(JSON.parse(options.body)).toEqual({ id });
    expect(options.cache).toBe("no-store");
  });

  it.each([
    { organization_id: sub },
    { subscription_id: org },
    { committed: false },
    { expires_at: "2000-01-01T00:00:00Z" },
    { token: "invalid" },
  ])("rejects a mismatched or expired receipt", async (overrides) => {
    fetchMock.mockResolvedValueOnce(receipt(overrides));
    await expect(issueOrdersPaymentReview("SUPER_ADMIN", invoice, origin)).rejects.toThrow();
    expect(fetchMock).toHaveBeenCalledTimes(1);
  });

  it("does not retry a failed mutation", async () => {
    fetchMock.mockResolvedValueOnce(new Response(null, { status: 503 }));
    await expect(issueOrdersPaymentReview("FINANCE", invoice, origin)).rejects.toThrow();
    expect(fetchMock).toHaveBeenCalledTimes(1);
  });
});
