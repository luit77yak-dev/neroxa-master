import { describe, expect, it, vi } from "vitest";
import { createContractCheckout } from "./contract-checkout.server";

const invoiceId = "22222222-2222-4222-8222-222222222222";
const reference = "neroxa_contract_v1:11111111-1111-4111-8111-111111111111";
const checkoutUrl = "https://sandbox.mercadopago.com.br/checkout/fixture";
const now = 1796900000000;
const claim = {
  invoiceId,
  organizationId: "org-a",
  reference,
  setupCents: 24990,
  monthlyCents: 14990,
  amountCents: 39980,
  issuedAt: now - 1000,
  expiresAt: now + 7200000,
};
type Dependencies = Parameters<typeof createContractCheckout>[0];

function setup(overrides: Partial<Dependencies> = {}) {
  const authenticate = vi.fn(async () => ({ organizationId: "org-a" }));
  const reserve = vi.fn<Dependencies["reserve"]>(async () => ({ state: "CLAIMED", claim }));
  const fetchPreference = vi.fn<typeof fetch>(async () =>
    Response.json({ id: "pref-a", external_reference: reference, sandbox_init_point: checkoutUrl }),
  );
  const savePreference = vi.fn(async () => {});
  const markUncertain = vi.fn(async () => {});
  const handler = createContractCheckout({
    accessToken: "TEST-fixture",
    notificationUrl: "https://fixture.invalid/webhook",
    returnUrl: "https://fixture.invalid/return",
    allowedCheckoutHosts: ["sandbox.mercadopago.com.br"],
    now: () => now,
    authenticate,
    reserve,
    fetchPreference,
    savePreference,
    markUncertain,
    ...overrides,
  });
  return { handler, authenticate, reserve, fetchPreference, savePreference, markUncertain };
}

function request(body: unknown = { invoiceId }) {
  return new Request("https://fixture.invalid/checkout", {
    method: "POST",
    body: JSON.stringify(body),
  });
}

describe("unmounted contract checkout adapter", () => {
  it("uses the reserved invoice amounts and persists before returning the link", async () => {
    const { handler, reserve, fetchPreference, savePreference } = setup();
    const response = await handler(request());
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ result: "READY", checkoutUrl });
    expect(reserve).toHaveBeenCalledExactlyOnceWith(invoiceId, "org-a");
    const [url, options] = fetchPreference.mock.calls[0];
    expect(url).toBe("https://api.mercadopago.com/checkout/preferences");
    expect(options?.method).toBe("POST");
    expect(JSON.parse(String(options?.body))).toMatchObject({
      external_reference: reference,
      expires: true,
      items: [
        { unit_price: 249.9, currency_id: "BRL", quantity: 1 },
        { unit_price: 149.9, currency_id: "BRL", quantity: 1 },
      ],
    });
    expect(savePreference).toHaveBeenCalledExactlyOnceWith(reference, "pref-a", checkoutUrl);
  });

  it("rejects browser-supplied prices and organization identity", async () => {
    const { handler, reserve } = setup();
    const response = await handler(request({ invoiceId, amount: 1, organizationId: "other" }));
    expect(response.status).toBe(400);
    expect(reserve).not.toHaveBeenCalled();
  });

  it("does not use non-test credentials", async () => {
    const { handler, fetchPreference } = setup({ accessToken: "APP_USR-fixture" });
    expect((await handler(request())).status).toBe(503);
    expect(fetchPreference).not.toHaveBeenCalled();
  });

  it("requires an authenticated principal", async () => {
    const { handler, reserve } = setup({ authenticate: async () => null });
    expect((await handler(request())).status).toBe(401);
    expect(reserve).not.toHaveBeenCalled();
  });

  it("returns an existing valid preference without another provider call", async () => {
    const { handler, fetchPreference } = setup({
      reserve: async () => ({ state: "READY", checkoutUrl, expiresAt: now + 1000 }),
    });
    expect((await handler(request())).status).toBe(200);
    expect(fetchPreference).not.toHaveBeenCalled();
  });

  it("does not create another preference when reservation is blocked", async () => {
    const { handler, fetchPreference } = setup({
      reserve: async () => ({ state: "BLOCKED" }),
    });
    expect((await handler(request())).status).toBe(409);
    expect(fetchPreference).not.toHaveBeenCalled();
  });

  it("rejects an inconsistent reserved amount", async () => {
    const { handler, fetchPreference, markUncertain } = setup({
      reserve: async () => ({ state: "CLAIMED", claim: { ...claim, amountCents: 14990 } }),
    });
    expect((await handler(request())).status).toBe(503);
    expect(fetchPreference).not.toHaveBeenCalled();
    expect(markUncertain).toHaveBeenCalledWith(reference);
  });

  it("marks ambiguous provider failure for review, without retrying", async () => {
    const { handler, fetchPreference, markUncertain, savePreference } = setup();
    fetchPreference.mockRejectedValueOnce(new Error("fixture timeout"));
    expect((await handler(request())).status).toBe(503);
    expect(fetchPreference).toHaveBeenCalledTimes(1);
    expect(savePreference).not.toHaveBeenCalled();
    expect(markUncertain).toHaveBeenCalledWith(reference);
  });

  it("rejects a provider response with an unexpected checkout host", async () => {
    const { handler, fetchPreference, savePreference, markUncertain } = setup();
    fetchPreference.mockResolvedValueOnce(
      Response.json({
        id: "pref-a",
        external_reference: reference,
        sandbox_init_point: "https://fixture.invalid/checkout",
      }),
    );
    expect((await handler(request())).status).toBe(503);
    expect(savePreference).not.toHaveBeenCalled();
    expect(markUncertain).toHaveBeenCalledWith(reference);
  });

  it("does not return a link if persisting the preference fails", async () => {
    const { handler, markUncertain } = setup({
      savePreference: async () => {
        throw new Error("fixture persistence failure");
      },
    });
    expect((await handler(request())).status).toBe(503);
    expect(markUncertain).toHaveBeenCalledWith(reference);
  });
});
