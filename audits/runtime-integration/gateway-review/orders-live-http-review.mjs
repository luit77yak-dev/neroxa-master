// Closed, private homologation composition. No configured entrypoint or deployment.
// Dependencies must be independently verified at the actual runtime boundary.
import { createOrdersLiveReviewAdapter } from "./orders-live-review.mjs";
import { createOrdersLiveCheckoutReview } from "./orders-live-checkout-review.mjs";
import { createOrdersLiveWebhookReview } from "./orders-live-webhook-review.mjs";
import { createOrdersLiveTransactionReview } from "./orders-live-transaction-review.mjs";
import { checkoutPage } from "./orders-live-page.mjs";

const project = "iefaoaqzltvpfabyeelj";
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const hex = /^[a-f0-9]{64}$/;
const reply = (status, value = {}) =>
  Response.json(value, {
    status,
    headers: {
      "Cache-Control": "no-store",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
    },
  });

async function paymentToken(request) {
  const reader = request.body?.getReader();
  if (!reader) throw Error("BODY");
  let timer;
  let length = 0;
  const chunks = [];
  try {
    const timeout = new Promise((resolve) => {
      timer = setTimeout(() => resolve(null), 2000);
    });
    for (;;) {
      const part = await Promise.race([reader.read(), timeout]);
      if (!part) throw Error("BODY");
      if (part.done) break;
      length += part.value.byteLength;
      if (length > 256 || chunks.length >= 32) throw Error("BODY");
      chunks.push(part.value);
    }
    const bytes = new Uint8Array(length);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.byteLength;
    }
    const p = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
    if (!p || Object.keys(p).length !== 1 || typeof p.token !== "string" || !hex.test(p.token))
      throw Error("BODY");
    return p.token;
  } finally {
    clearTimeout(timer);
    void reader.cancel().catch(() => {});
  }
}

export function createOrdersLiveHttpReview({
  config,
  authorizeVersion,
  verifyAccess,
  verifyBinding,
  connect,
  fetcher,
  now = Date.now,
}) {
  const c = Object.freeze({ ...config });
  return {
    async fetch(request, env) {
      try {
        const u = new URL(request.url);
        const checkout = c.surface === "checkout";
        const route = checkout ? "/orders/checkout" : "/orders/webhook";
        const page = checkout && request.method === "GET";
        if ((!page && request.method !== "POST") || u.pathname !== route) return reply(404);
        const version = env?.WORKER_VERSION?.id;
        const live = () =>
          c.project === project &&
          c.mode === "PRODUCTION" &&
          ["checkout", "webhook"].includes(c.surface) &&
          u.protocol === "https:" &&
          u.host === c.host &&
          /^[a-z0-9.-]+$/.test(c.host ?? "") &&
          hex.test(c.artifactId ?? "") &&
          uuid.test(version ?? "") &&
          env.WORKER_VERSION.id === version &&
          Number.isSafeInteger(c.deadline) &&
          c.deadline > now() &&
          c.deadline - now() <= 900000;
        const binding = checkout ? env?.ORDERS_CHECKOUT_HYPERDRIVE : env?.ORDERS_WEBHOOK_HYPERDRIVE;
        if (
          !live() ||
          !binding?.connectionString ||
          (checkout ? env.ORDERS_WEBHOOK_HYPERDRIVE : env.ORDERS_CHECKOUT_HYPERDRIVE) ||
          env.ORDERS_TEST_HYPERDRIVE ||
          env.MASTER_HYPERDRIVE ||
          env.COMMERCIAL_HYPERDRIVE ||
          env.ADMIN_HYPERDRIVE ||
          env.BILLING_HYPERDRIVE
        )
          return reply(503);
        let accessExpiry = Infinity;
        const authorize = async () =>
          live() &&
          accessExpiry > now() &&
          (await authorizeVersion(
            { project, artifactId: c.artifactId, version, host: c.host, deadline: c.deadline },
            env,
          )) === true &&
          live() &&
          accessExpiry > now();
        const admission = async () => {
          if (!(await authorize())) throw Error("ADMISSION");
        };
        await admission();
        let token;
        if (checkout) {
          if (
            u.search ||
            (!page &&
              (request.headers.get("origin") !== u.origin ||
                request.headers.get("content-type")?.split(";")[0].trim() !== "application/json"))
          )
            return reply(403);
          const actor = await verifyAccess(request.headers.get("cf-access-jwt-assertion"));
          if (
            !c.accessSubject ||
            actor?.subject !== c.accessSubject ||
            !Number.isFinite(actor.expiresAtMs) ||
            actor.expiresAtMs <= now()
          )
            return reply(403);
          accessExpiry = actor.expiresAtMs;
          if (page) {
            await admission();
            return await checkoutPage();
          }
          token = await paymentToken(request);
        }
        const gateway = createOrdersLiveReviewAdapter({
          accessToken: env.ORDERS_LIVE_ACCESS_TOKEN,
          credentialSha256: c.credentialSha256,
          webhookSecret: env.ORDERS_LIVE_WEBHOOK_SECRET,
          merchantId: c.merchantId,
          applicationId: c.applicationId,
          fetcher,
          now,
        });
        const transaction = createOrdersLiveTransactionReview({
          binding,
          verifyBinding,
          connect,
          surface: c.surface,
          paymentToken: token,
        });
        const shared = {
          merchantId: c.merchantId,
          applicationId: c.applicationId,
          gateway,
          authorize,
          transaction,
        };
        if (!checkout) return createOrdersLiveWebhookReview({ ...shared, host: c.host })(request);
        const authorizeInvoice = async () => {
          const receipt = await transaction(
            "resolve",
            {},
            (r) => typeof r?.billingId === "string" && uuid.test(r.billingId),
            admission,
          );
          return receipt.billingId;
        };
        const receipt = await createOrdersLiveCheckoutReview({ ...shared, authorizeInvoice })();
        return reply(200, receipt);
      } catch {
        return reply(503);
      }
    },
  };
}
