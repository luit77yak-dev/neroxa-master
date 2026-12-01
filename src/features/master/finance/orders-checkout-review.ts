// Review-only browser boundary. No route registration or production configuration.
const TOKEN = /^[a-f0-9]{64}$/;
const ORDER = /^ORD[0-9A-Z]{26}$/;
const PATH = "/orders/checkout";

export function paymentLinkReview(origin: string, token: string) {
  const url = new URL(origin);
  if (url.protocol !== "https:" || url.origin !== origin || !TOKEN.test(token))
    throw new Error("Destino de pagamento inválido.");
  return url.origin + PATH + "#token=" + token;
}

export function paymentTokenReview(hash: string) {
  return /^#token=[a-f0-9]{64}$/.test(hash) ? hash.slice(7) : null;
}

export async function requestCheckoutReview(token: string) {
  if (typeof window === "undefined" || window.location.protocol !== "https:")
    throw new Error("Origem protegida necessária.");
  if (!TOKEN.test(token)) throw new Error("Link inválido.");
  const response = await fetch(PATH, {
    method: "POST",
    credentials: "same-origin",
    redirect: "error",
    cache: "no-store",
    referrerPolicy: "no-referrer",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ token }),
    signal: AbortSignal.timeout(20000),
  });
  if (!response.ok) throw new Error("Checkout não confirmado.");
  const result: unknown = await response.json();
  if (
    !result ||
    typeof result !== "object" ||
    Array.isArray(result) ||
    Object.keys(result).length !== 1 ||
    !("checkoutUrl" in result) ||
    typeof result.checkoutUrl !== "string"
  )
    throw new Error("Resposta inválida.");
  const url = new URL(result.checkoutUrl);
  if (
    url.origin !== "https://www.mercadopago.com.br" ||
    url.pathname !== "/checkout/v1/redirect" ||
    url.username ||
    url.password ||
    url.hash ||
    url.searchParams.getAll("order_id").length !== 1 ||
    !ORDER.test(url.searchParams.get("order_id") ?? "")
  )
    throw new Error("Destino de pagamento inválido.");
  return url.href;
}
