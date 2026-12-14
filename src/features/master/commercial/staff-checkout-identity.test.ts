import { describe, expect, it, vi } from "vitest";
import { createStaffCheckoutIdentity } from "./staff-checkout-identity.server";

const invoiceId = "11111111-1111-4111-8111-111111111111";
const organizationId = "22222222-2222-4222-8222-222222222222";
const userId = "33333333-3333-4333-8333-333333333333";
const token = "fixture-caller-token";

function setup(options: { anonymous?: boolean; allowed?: boolean; authError?: boolean } = {}) {
  const calls: string[] = [];
  const http = vi.fn<typeof fetch>(async (input, init) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    calls.push(url.pathname);
    expect(new Headers(init?.headers).get("authorization")).toBe(`Bearer ${token}`);
    if (url.pathname === "/auth/v1/user") {
      if (options.authError) return Response.json({ message: "invalid token" }, { status: 401 });
      return Response.json({
        id: userId,
        aud: "authenticated",
        role: "authenticated",
        is_anonymous: options.anonymous ?? false,
        user_metadata: { role: "SUPER_ADMIN", organization_id: "untrusted" },
        app_metadata: {},
        created_at: "2026-12-10T00:00:00Z",
      });
    }
    if (url.pathname === "/rest/v1/rpc/neroxa_has_platform_role") {
      expect(JSON.parse(String(init?.body))).toEqual({
        p_roles: ["SUPER_ADMIN", "ADMIN", "FINANCE"],
      });
      return Response.json(options.allowed ?? true);
    }
    if (url.pathname === "/rest/v1/neroxa_billing_records") {
      expect(url.searchParams.get("id")).toBe(`eq.${invoiceId}`);
      expect(url.searchParams.get("select")).toBe("id,organization_id");
      return Response.json([{ id: invoiceId, organization_id: organizationId }]);
    }
    throw new Error("Unexpected network request");
  });
  const authenticate = createStaffCheckoutIdentity({
    supabaseUrl: "https://fixture.supabase.co",
    publishableKey: "fixture-public-key",
    fetch: http,
  });
  return { authenticate, http, calls };
}

function request(authorization = `Bearer ${token}`) {
  return new Request("https://fixture.invalid/checkout", { headers: { authorization } });
}

describe("staff checkout identity using Supabase client", () => {
  it("verifies identity and role before resolving invoice organization", async () => {
    const { authenticate, calls } = setup();
    expect(await authenticate(request(), invoiceId)).toEqual({ userId, organizationId });
    expect(calls).toEqual([
      "/auth/v1/user",
      "/rest/v1/rpc/neroxa_has_platform_role",
      "/rest/v1/neroxa_billing_records",
    ]);
  });

  it("rejects invalid bearer syntax before network access", async () => {
    const { authenticate, http } = setup();
    expect(await authenticate(request("Basic fixture"), invoiceId)).toBeNull();
    expect(http).not.toHaveBeenCalled();
  });

  it("rejects an invalid invoice identifier before network access", async () => {
    const { authenticate, http } = setup();
    expect(await authenticate(request(), "invalid")).toBeNull();
    expect(http).not.toHaveBeenCalled();
  });

  it("rejects an invalid session", async () => {
    const { authenticate, calls } = setup({ authError: true });
    expect(await authenticate(request(), invoiceId)).toBeNull();
    expect(calls).toEqual(["/auth/v1/user"]);
  });

  it("rejects anonymous users", async () => {
    const { authenticate, calls } = setup({ anonymous: true });
    expect(await authenticate(request(), invoiceId)).toBeNull();
    expect(calls).toEqual(["/auth/v1/user"]);
  });

  it("rejects a denied role even with forged user metadata", async () => {
    const { authenticate, calls } = setup({ allowed: false });
    expect(await authenticate(request(), invoiceId)).toBeNull();
    expect(calls).toEqual(["/auth/v1/user", "/rest/v1/rpc/neroxa_has_platform_role"]);
  });
});
