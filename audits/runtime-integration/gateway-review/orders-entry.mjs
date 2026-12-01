// The staging script generates the reviewed config and verifies the archived source digests.
import { Client } from "pg";
import { createOrdersSandboxWorker } from "./orders-worker.mjs";
import { createVersionAuthorizer, d1PermitReader } from "./version-admission.mjs";
import { createAccessVerifier } from "./access.mjs";
import config from "./orders-config.json";

const verifyAccess = createAccessVerifier(config.access);
const denied = () => new Response(null, { status: 503, headers: { "Cache-Control": "no-store" } });
const pageScript = `document.querySelector("button").onclick=async()=>{const b=document.querySelector("button");b.disabled=true;document.querySelector("p").textContent="Processando pedido de teste. Aguarde até 45 segundos.";try{const r=await fetch("/sandbox/checkout",{method:"POST",mode:"same-origin",credentials:"same-origin",referrerPolicy:"same-origin",redirect:"error",signal:AbortSignal.timeout(45000)});if(!r.ok){document.querySelector("p").textContent="Pedido não confirmado (HTTP "+r.status+"). Não tente novamente antes de consultar o recibo.";return;}const j=await r.json();const u=new URL(j.checkoutUrl);if(j.mode!=="TEST"||u.origin!=="https://www.mercadopago.com.br"||u.pathname!=="/checkout/v1/redirect"||!/^ORDTST[0-9A-Z]{26}$/.test(u.searchParams.get("order_id")))throw Error();location.assign(u.href)}catch{document.querySelector("p").textContent="Pedido não confirmado ou tempo limite atingido. Não tente novamente antes de consultar o recibo."}};`;

async function connect(binding) {
  const client = new Client({
    connectionString: binding.connectionString,
    connectionTimeoutMillis: 5000,
    query_timeout: 7000,
    application_name: "neroxa-orders-test",
  });
  try {
    await client.connect();
  } catch (e) {
    await client.end().catch(() => {});
    throw e;
  }
  return { query: (sql, args) => client.query(sql, args), release: () => client.end() };
}

export default {
  async fetch(request, env) {
    let stage = "ENTRY";
    try {
      const u = new URL(request.url);
      const checkout = config.surface === "checkout";
      const route = checkout ? "/sandbox/checkout" : "/sandbox/webhook";
      const landing = checkout && request.method === "GET" && u.pathname === "/" && !u.search;
      if (u.protocol !== "https:" || u.host !== config.host)
        return new Response(null, { status: 404 });
      if (!landing && (request.method !== "POST" || u.pathname !== route))
        return new Response(null, { status: 404 });
      stage = "ACCESS";
      if (checkout) {
        const actor = await verifyAccess(request.headers.get("Cf-Access-Jwt-Assertion"));
        if (actor?.subject !== config.accessSubject || !(actor.expiresAtMs > Date.now()))
          return denied();
      }
      stage = "ADMISSION";
      const version = env?.WORKER_VERSION?.id;
      const readPermit = d1PermitReader(env.RUNTIME_ADMISSIONS);
      const raw = await readPermit(version);
      if (!raw || raw.length > 4096) return denied();
      const deadline = JSON.parse(raw)?.payload?.deadline;
      const authorize = createVersionAuthorizer({
        publicKey: config.admission.publicKey,
        keyId: config.admission.keyId,
        readPermit,
      });
      const input = {
        project: config.project,
        artifactId: config.artifactId,
        version,
        host: config.host,
        deadline,
      };
      if (!(await authorize(input))) return denied();
      if (landing) {
        const nonce = crypto.randomUUID().replaceAll("-", "");
        return new Response(
          `<!doctype html><html lang="pt-BR"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>NEROXA sandbox</title><h1>NEROXA — teste</h1><p>Fatura sintética. Utilize somente cartão de teste.</p><button type="button">${config.recoveryOrderId ? "Recuperar pedido de teste" : "Criar pedido de teste"}</button><script nonce="${nonce}">${pageScript}</script></html>`,
          {
            headers: {
              "Content-Type": "text/html; charset=utf-8",
              "Cache-Control": "no-store",
              "Content-Security-Policy": `default-src 'none'; script-src 'nonce-${nonce}'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'`,
              "Referrer-Policy": "same-origin",
            },
          },
        );
      }
      stage = "ORCHESTRATION";
      console.info("ORDERS_DIAG_ORCHESTRATION");
      return await createOrdersSandboxWorker({
        config: { ...config, deadline },
        authorizeVersion: (value) => authorize(value),
        verifyAccess,
        fetcher: (url, options) => globalThis.fetch(url, options),
        connect,
        diagnose: (label) => console.info(label),
      }).fetch(request, env);
    } catch {
      console.info("ORDERS_DIAG_ENTRY_FAILED_" + stage);
      return denied();
    }
  },
};
