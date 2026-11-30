// Closed, test-only orchestration. Never import a live payment adapter.
import { createOrdersTestAdapter } from "./orders.mjs";

// Admission authority namespace is not the database target.
const project = "iefaoaqzltvpfabyeelj";
const target = "ectpwklbhgxysccjhbhe";
const sandboxBilling = "4bc7c033-9d09-4627-aff7-f7feed2dcc61";
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[a-f0-9]{12}$/i;
const hex = /^[a-f0-9]{64}$/;
const roles = {
  checkout: "neroxa_orders_test_checkout",
  webhook: "neroxa_orders_test_webhook",
};
const reply = (value, status = 200) =>
  Response.json(value, { status, headers: { "Cache-Control": "no-store" } });
const denied = () => reply({ error: "Operação de teste não confirmada." }, 503);

// An HTTP POST may expose a zero-byte stream instead of a null body.
// Never accept user input or buffer an unbounded body. Fail closed on a stalled stream.
async function emptyCheckoutBody(request) {
  const length = request.headers.get("Content-Length");
  if (length !== null && length !== "0") return false;
  if (request.body === null) return true;
  if (request.bodyUsed || request.body.locked) return false;
  const reader = request.body.getReader();
  let timer;
  try {
    const timeout = new Promise((resolve) => {
      timer = setTimeout(() => resolve(null), 2000);
    });
    for (let i = 0; i < 16; i++) {
      const chunk = await Promise.race([reader.read(), timeout]);
      if (!chunk) return false;
      if (chunk.done) return true;
      if (!(chunk.value instanceof Uint8Array) || chunk.value.byteLength !== 0) return false;
    }
    return false;
  } finally {
    clearTimeout(timer);
    void reader.cancel().catch(() => {});
  }
}

export function createOrdersSandboxWorker({
  config,
  authorizeVersion,
  verifyAccess,
  connect,
  fetcher,
  now = Date.now,
  diagnose = () => {},
}) {
  const c = Object.freeze({ ...config });
  return {
    async fetch(request, env) {
      let stage = "BOUNDARY";
      const step = (label) => {
        stage = label;
        diagnose("ORDERS_DIAG_" + label);
      };
      try {
        step("BOUNDARY");
        const u = new URL(request.url);
        const checkout = c.surface === "checkout";
        const role = roles[c.surface];
        const version = env?.WORKER_VERSION?.id;
        const route = checkout ? "/sandbox/checkout" : "/sandbox/webhook";
        if (u.pathname !== route || request.method !== "POST") return reply({}, 404);
        const live = () =>
          c.project === project &&
          c.target === target &&
          c.billingId === sandboxBilling &&
          c.mode === "TEST" &&
          !!role &&
          c.role === role &&
          u.protocol === "https:" &&
          u.host === c.host &&
          /^[a-z0-9.-]+$/.test(c.host ?? "") &&
          uuid.test(c.billingId ?? "") &&
          /^[1-9][0-9]{0,17}$/.test(c.merchantId ?? "") &&
          /^[1-9][0-9]{0,17}$/.test(c.applicationId ?? "") &&
          hex.test(c.credentialSha256 ?? "") &&
          hex.test(c.artifactId ?? "") &&
          uuid.test(version ?? "") &&
          env.WORKER_VERSION.id === version &&
          Number.isSafeInteger(c.deadline) &&
          c.deadline > now() &&
          c.deadline - now() <= 900000;
        const binding = env?.ORDERS_TEST_HYPERDRIVE;
        if (
          !live() ||
          !binding?.connectionString ||
          env.MP_TEST_HYPERDRIVE ||
          env.MASTER_HYPERDRIVE ||
          env.BILLING_HYPERDRIVE ||
          env.ADMIN_HYPERDRIVE ||
          env.COMMERCIAL_HYPERDRIVE
        )
          return denied();
        const admission = async () => {
          if (
            !live() ||
            (await authorizeVersion(
              { project, artifactId: c.artifactId, version, host: c.host, deadline: c.deadline },
              env,
            )) !== true ||
            !live()
          )
            throw Error("GATEWAY_ADMISSION_DENIED");
        };
        step("ADMISSION");
        await admission();
        step("ACCESS");
        if (checkout) {
          // The reviewed artifact pins one synthetic invoice and one Access subject.
          // No browser price, ID, merchant, environment or redirect parameter.
          if (u.search) {
            step("REJECT_QUERY");
            return reply({}, 400);
          }
          if (request.headers.get("Origin") !== u.origin) {
            step("REJECT_ORIGIN");
            return reply({}, 400);
          }
          step("ACCESS_SUBJECT");
          const actor = await verifyAccess(request.headers.get("Cf-Access-Jwt-Assertion"));
          if (
            !c.accessSubject ||
            actor?.subject !== c.accessSubject ||
            !(actor.expiresAtMs > now())
          ) {
            step("REJECT_ACCESS_SUBJECT");
            return reply({}, 403);
          }
          step("CHECKOUT_EMPTY_BODY");
          if (!(await emptyCheckoutBody(request))) {
            step("REJECT_BODY");
            return reply({}, 400);
          }
        }
        // Orders notification URL is configured in the application panel, not in the POST.
        step("CREDENTIAL_CONFIG");
        const gateway = createOrdersTestAdapter({
          accessToken: env.ORDERS_TEST_ACCESS_TOKEN,
          credentialSha256: c.credentialSha256,
          webhookSecret: env.ORDERS_TEST_WEBHOOK_SECRET,
          merchantId: c.merchantId,
          applicationId: c.applicationId,
          fetcher,
          now,
        });

        // One exact SQL call per short transaction. No network I/O while holding DB locks.
        async function dbCall(operation, input, check) {
          step("DB_ADMISSION_" + operation.toUpperCase());
          await admission();
          let db;
          let tx = false;
          try {
            step("DB_CONNECT_" + operation.toUpperCase());
            db = await connect(binding);
            step("DB_TRANSACTION_" + operation.toUpperCase());
            await db.query("BEGIN", []);
            tx = true;
            await db.query("SET LOCAL statement_timeout = '5s'", []);
            await db.query("SET LOCAL lock_timeout = '3s'", []);
            step("DB_IDENTITY_" + operation.toUpperCase());
            const identity = (
              await db.query(
                "SELECT current_user AS actor,session_user AS session_actor,current_database() AS db,(SELECT ssl FROM pg_stat_ssl WHERE pid=pg_backend_pid()) AS ssl",
                [],
              )
            ).rows;
            if (
              identity.length !== 1 ||
              identity[0].actor !== role ||
              identity[0].session_actor !== role ||
              identity[0].db !== "postgres" ||
              identity[0].ssl !== true
            )
              throw Error("GATEWAY_DB_DENIED");
            const marker = (
              await db.query("SELECT private.neroxa_orders_test_identity_v1() AS target", [])
            ).rows;
            if (marker.length !== 1 || marker[0].target !== target)
              throw Error("ORDERS_TARGET_DENIED");
            step("DB_SERVICE_" + operation.toUpperCase());
            const rows = (
              await db.query(
                "SELECT private.neroxa_orders_test_service_v1($1::text,$2::jsonb) AS result",
                [operation, JSON.stringify(input)],
              )
            ).rows;
            const result = rows[0]?.result;
            if (rows.length !== 1 || !check(result)) throw Error("GATEWAY_RECEIPT_DENIED");
            step("DB_COMMIT_" + operation.toUpperCase());
            await admission();
            await db.query("COMMIT", []);
            tx = false;
            return result;
          } finally {
            if (db) {
              if (tx) await db.query("ROLLBACK", []).catch(() => {});
              await db.release().catch(() => {});
            }
          }
        }
        const isIntent = (r, id, state) =>
          uuid.test(r?.id ?? "") &&
          (!id || r.id === id) &&
          r.billingId === c.billingId &&
          r.mode === "TEST" &&
          r.currency === "BRL" &&
          r.merchantId === c.merchantId &&
          r.applicationId === c.applicationId &&
          Number.isSafeInteger(r.amountCents) &&
          r.amountCents > 0 &&
          r.amountCents <= 999999999999 &&
          (!state || r.state === state);

        if (checkout) {
          // Do not reserve/claim a sandbox intent for an unverified credential.
          step("PROVIDER_IDENTITY");
          await gateway.verifyTestAccount();
          if (c.recoveryIntentId || c.recoveryOrderId) {
            // Recovery artifact pins the existing intent and provider order. No reserve,
            // claim, new POST, alternate idempotency key or fallback to creation.
            if (
              !uuid.test(c.recoveryIntentId ?? "") ||
              !/^ORDTST[0-9A-Z]{26}$/.test(c.recoveryOrderId ?? "")
            )
              return denied();
            const intent = await dbCall(
              "read",
              { id: c.recoveryIntentId },
              (r) =>
                isIntent(r, c.recoveryIntentId) &&
                r.amountCents === 9900 &&
                ((r.state === "CREATING" && r.orderId === null) ||
                  (r.state === "READY" && r.orderId === c.recoveryOrderId)),
            );
            await admission();
            step("PROVIDER_RECOVER_GET");
            const order = await gateway.recoverOrder(intent, c.recoveryOrderId);
            await dbCall(
              "attach",
              { id: intent.id, order_id: order.orderId },
              (r) =>
                isIntent(r, intent.id, "READY") &&
                r.amountCents === intent.amountCents &&
                r.orderId === c.recoveryOrderId,
            );
            step("CHECKOUT_RECOVERED");
            return reply({ mode: "TEST", checkoutUrl: order.checkoutUrl });
          }
          const intent = await dbCall(
            "reserve",
            { billing_id: c.billingId, merchant_id: c.merchantId, application_id: c.applicationId },
            (r) => isIntent(r, null, "RESERVED"),
          );
          const claimed = await dbCall("claim", { id: intent.id }, (r) =>
            isIntent(r, intent.id, "CREATING"),
          );
          if (claimed.amountCents !== intent.amountCents) return denied();
          await admission();
          // Exactly one POST after the durable claim. Ambiguous outcome is never retried.
          step("PROVIDER_CREATE");
          const order = await gateway.createOrder(claimed);
          await dbCall(
            "attach",
            { id: intent.id, order_id: order.orderId },
            (r) =>
              isIntent(r, intent.id, "READY") &&
              r.amountCents === intent.amountCents &&
              r.orderId === order.orderId,
          );
          step("CHECKOUT_COMPLETE");
          return reply({ mode: "TEST", checkoutUrl: order.checkoutUrl });
        }

        // No request-body claims are consumed. Signature and provider GET are authoritative.
        step("WEBHOOK_VERIFY_AND_READ");
        const proof = await gateway.observeOrder(request.url, request.headers, (id) =>
          dbCall("read", { id }, (r) => isIntent(r, id)),
        );
        if (proof.state === "NOT_CONFIRMED") return reply({ accepted: true });
        if (proof.state !== "OBSERVED_TEST_ORDER" || proof.billingId !== c.billingId)
          return denied();
        await dbCall(
          "observe",
          {
            id: proof.intentId,
            order_id: proof.orderId,
            payment_id: proof.paymentId,
            merchant_id: c.merchantId,
            application_id: c.applicationId,
            amount_cents: proof.amountCents,
          },
          (r) =>
            r?.id === proof.intentId &&
            r.billingId === c.billingId &&
            r.mode === "TEST" &&
            r.state === "OBSERVED" &&
            r.orderId === proof.orderId &&
            r.paymentId === proof.paymentId &&
            typeof r.changed === "boolean",
        );
        return reply({ accepted: true });
      } catch {
        diagnose("ORDERS_DIAG_FAILED_" + stage);
        // Never expose tokens, customer data, payment references or raw provider/SQL errors.
        return denied();
      }
    },
  };
}
