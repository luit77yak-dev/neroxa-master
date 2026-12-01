// Private homologation only. Static page; no server-side token or invoice data.
const script = `(() => {
  "use strict";
  const button = document.getElementById("continue");
  const status = document.getElementById("status");
  let token = null;
  let used = false;
  try {
    const match = /^#token=([a-f0-9]{64})$/.exec(location.hash);
    history.replaceState(null, "", location.pathname);
    if (match && !location.search && location.protocol === "https:") token = match[1];
  } catch {
    token = null;
  }
  if (!token) {
    status.textContent = "Link indisponível. Solicite um novo link autorizado.";
    return;
  }
  status.textContent = "Continue para consultar sua cobrança no Mercado Pago.";
  button.disabled = false;
  addEventListener("pagehide", () => {
    token = null;
    used = true;
    button.disabled = true;
  }, { once: true });
  button.addEventListener("click", async () => {
    if (used || !token) return;
    used = true;
    button.disabled = true;
    const body = JSON.stringify({ token });
    token = null;
    status.textContent = "Consultando checkout...";
    try {
      const response = await fetch("/orders/checkout", {
        method: "POST",
        credentials: "same-origin",
        redirect: "error",
        cache: "no-store",
        referrerPolicy: "no-referrer",
        headers: { "Content-Type": "application/json" },
        body,
        signal: AbortSignal.timeout(20000)
      });
      if (!response.ok) throw Error("checkout");
      const value = await response.json();
      if (!value || typeof value !== "object" || Array.isArray(value) ||
          Object.keys(value).length !== 1 || typeof value.checkoutUrl !== "string")
        throw Error("receipt");
      const url = new URL(value.checkoutUrl);
      if (url.origin !== "https://www.mercadopago.com.br" ||
          url.pathname !== "/checkout/v1/redirect" || url.username || url.password ||
          url.hash || url.searchParams.getAll("order_id").length !== 1 ||
          !/^ORD[0-9A-Z]{26}$/.test(url.searchParams.get("order_id") || ""))
        throw Error("destination");
      location.assign(url.href);
    } catch {
      status.textContent = "Checkout não confirmado. Não repita a operação; contate a NEROXA.";
    }
  }, { once: true });
})();`;

const style = `body{font-family:system-ui,sans-serif;background:#f5f6f8;color:#172334;margin:0;padding:24px}
main{max-width:480px;margin:10vh auto;background:white;padding:32px;border:1px solid #dce1e8;border-radius:16px}
h1{font-size:28px;margin:12px 0}p{line-height:1.6}small{color:#536174}
button{font:inherit;font-weight:600;background:#172334;color:white;border:0;border-radius:8px;padding:14px 20px;width:100%}
button:disabled{opacity:.5}`;

export async function checkoutPage() {
  const hash = async (text) =>
    btoa(
      String.fromCharCode(
        ...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text))),
      ),
    );
  const [scriptHash, styleHash] = await Promise.all([hash(script), hash(style)]);
  return new Response(
    `<!doctype html>
<html lang="pt-BR"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>NEROXA | Checkout privado</title><style>${style}</style></head>
<body><main><small>NEROXA · HOMOLOGAÇÃO PRIVADA</small>
<h1>Pagamento de assinatura</h1>
<p>Confira os dados da cobrança antes de autorizar o pagamento no Mercado Pago.</p>
<p id="status" role="status">Validando link...</p>
<button id="continue" type="button" disabled>Continuar para pagamento</button>
<noscript>JavaScript é necessário para utilizar o link com segurança.</noscript>
</main><script>${script}</script></body></html>`,
    {
      status: 200,
      headers: {
        "Content-Type": "text/html; charset=utf-8",
        "Cache-Control": "no-store",
        "Referrer-Policy": "no-referrer",
        "X-Content-Type-Options": "nosniff",
        "X-Frame-Options": "DENY",
        "Content-Security-Policy":
          "default-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'; connect-src 'self'; script-src 'sha256-" +
          scriptHash +
          "'; style-src 'sha256-" +
          styleHash +
          "'",
      },
    },
  );
}
