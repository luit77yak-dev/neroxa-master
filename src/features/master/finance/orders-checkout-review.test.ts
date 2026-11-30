import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  paymentLinkReview,
  paymentTokenReview,
  requestCheckoutReview,
} from "./orders-checkout-review";

const token = "a".repeat(64);
const order = "ORD" + "A".repeat(26);
const destination = "https://www.mercadopago.com.br/checkout/v1/redirect?order_id=" + order;
const fetchMock = vi.fn();

describe("closed Orders browser contract", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    vi.stubGlobal("window", { location: { protocol: "https:" } });
    vi.stubGlobal("fetch", fetchMock);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("keeps the capability exclusively in the fragment", () => {
    const link = new URL(paymentLinkReview("https://checkout.example.invalid", token));
    expect(link.search).toBe("");
    expect(link.pathname).toBe("/orders/checkout");
    expect(paymentTokenReview(link.hash)).toBe(token);
    expect(paymentTokenReview(link.hash + "&token=" + token)).toBeNull();
    expect(() => paymentLinkReview("http://checkout.example.invalid", token)).toThrow();
  });

  it("sends only the token to the fixed same-origin endpoint", async () => {
    fetchMock.mockResolvedValueOnce(Response.json({ checkoutUrl: destination }));
    await expect(requestCheckoutReview(token)).resolves.toBe(destination);
    const [path, options] = fetchMock.mock.calls[0];
    expect(path).toBe("/orders/checkout");
    expect(options.method).toBe("POST");
    expect(options.credentials).toBe("same-origin");
    expect(options.redirect).toBe("error");
    expect(options.cache).toBe("no-store");
    expect(options.referrerPolicy).toBe("no-referrer");
    expect(JSON.parse(options.body)).toEqual({ token });
  });

  it("never retries an ambiguous checkout", async () => {
    fetchMock.mockResolvedValueOnce(new Response(null, { status: 503 }));
    await expect(requestCheckoutReview(token)).rejects.toThrow();
    expect(fetchMock).toHaveBeenCalledTimes(1);
  });

  it("rejects malformed capabilities before network access", async () => {
    await expect(requestCheckoutReview("invalid")).rejects.toThrow();
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it.each([
    destination.replace("www.mercadopago.com.br", "evil.invalid"),
    destination.replace("https:", "http:"),
    destination + "&order_id=" + order,
    destination.replace(order, "ORDTST" + "A".repeat(26)),
    destination + "#token=" + token,
    destination.replace("/checkout/v1/redirect", "/other"),
  ])("rejects an untrusted redirect: %s", async (checkoutUrl) => {
    fetchMock.mockResolvedValueOnce(Response.json({ checkoutUrl }));
    await expect(requestCheckoutReview(token)).rejects.toThrow();
  });

  it("rejects unexpected receipt fields", async () => {
    fetchMock.mockResolvedValueOnce(Response.json({ checkoutUrl: destination, token }));
    await expect(requestCheckoutReview(token)).rejects.toThrow();
  });
});
