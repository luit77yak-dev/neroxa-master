import test from "node:test";
import assert from "node:assert/strict";
import { createHash, createHmac } from "node:crypto";
import { createOrdersSandboxWorker } from "./orders-worker.mjs";

const now = () => 1780000000000;
const billingId = "4bc7c033-9d09-4627-aff7-f7feed2dcc61";
const intentId = "00000000-0000-4000-8000-000000000002";
const host = "sandbox.example.invalid";
const orderId = "ORDTST01KS5AJ6HTK2HRQ3XJ3C2JCKP9";
const paymentId = "PAY01J67CQQH5904WDBVZEM4JMEP3";
const secret = "synthetic-webhook-secret-not-real-123";
const base = {
  project: "iefaoaqzltvpfabyeelj",
  target: "ectpwklbhgxysccjhbhe",
  mode: "TEST",
  billingId,
  merchantId: "456",
  applicationId: "789",
  credentialSha256: createHash("sha256").update("APP_USR-synthetic").digest("hex"),
  host,
  artifactId: "a".repeat(64),
  deadline: now() + 60000,
  accessSubject: "synthetic-operator",
};
const env = {
  WORKER_VERSION: { id: "00000000-0000-4000-8000-000000000003" },
  ORDERS_TEST_HYPERDRIVE: { connectionString: "synthetic" },
  ORDERS_TEST_ACCESS_TOKEN: "APP_USR-synthetic",
  ORDERS_TEST_WEBHOOK_SECRET: secret,
};

function fixture(surface, overrides = {}) {
  const calls = [];
  const role = "neroxa_orders_test_" + surface;
  let state =
    surface === "checkout"
      ? overrides.config?.recoveryOrderId
        ? "CREATING"
        : "RESERVED"
      : "READY";
  const worker = createOrdersSandboxWorker({
    config: { ...base, surface, role },
    now,
    authorizeVersion: async () => true,
    verifyAccess: async () => ({ subject: base.accessSubject, expiresAtMs: now() + 30000 }),
    fetcher: async (url, opts) => {
      if (url === "https://api.mercadolibre.com/users/me") {
        calls.push("IDENTITY");
        return Response.json({ id: 456, site_id: "MLB", tags: ["test_user"] });
      }
      calls.push(opts.method);
      const order = {
        id: orderId,
        type: "online",
        processing_mode: "manual",
        country_code: "BRA",
        currency: "BRL",
        user_id: "456",
        integration_data: { application_id: "789" },
        external_reference: intentId,
        total_amount: "99.00",
      };
      if (opts.method === "POST") {
        assert.equal(opts.headers["X-Idempotency-Key"], intentId);
        return Response.json({
          ...order,
          status: "created",
          status_detail: "created",
          total_paid_amount: "0.00",
          checkout_url: "https://www.mercadopago.com.br/checkout/v1/redirect?order_id=" + orderId,
        });
      }
      return Response.json({
        ...order,
        status: "processed",
        status_detail: "accredited",
        total_paid_amount: "99.00",
        transactions: {
          payments: [
            {
              id: paymentId,
              status: "processed",
              status_detail: "accredited",
              amount: "99.00",
              paid_amount: "99.00",
            },
          ],
        },
      });
    },
    connect: async () => {
      calls.push("CONNECT");
      return {
        async query(sql, args) {
          if (sql.startsWith("SELECT current_user"))
            return { rows: [{ actor: role, session_actor: role, db: "postgres", ssl: true }] };
          if (sql === "SELECT private.neroxa_orders_test_identity_v1() AS target")
            return { rows: [{ target: "ectpwklbhgxysccjhbhe" }] };
          if (!sql.startsWith("SELECT private.")) {
            calls.push(sql);
            return { rows: [] };
          }
          const [operation, raw] = args;
          const input = JSON.parse(raw);
          calls.push(operation);
          if (operation === "claim") {
            assert.equal(state, "RESERVED");
            state = "CREATING";
          }
          if (operation === "attach") {
            assert.equal(input.order_id, orderId);
            state = "READY";
          }
          if (operation === "observe") {
            assert.equal(input.payment_id, paymentId);
            assert.equal(input.amount_cents, 9900);
            const changed = state !== "OBSERVED";
            state = "OBSERVED";
            return {
              rows: [
                {
                  result: {
                    id: intentId,
                    billingId,
                    state,
                    mode: "TEST",
                    changed,
                    orderId,
                    paymentId,
                  },
                },
              ],
            };
          }
          return {
            rows: [
              {
                result: {
                  id: intentId,
                  billingId,
                  state,
                  mode: "TEST",
                  amountCents: 9900,
                  currency: "BRL",
                  merchantId: "456",
                  applicationId: "789",
                  orderId: state === "READY" || state === "OBSERVED" ? orderId : null,
                },
              },
            ],
          };
        },
        async release() {},
      };
    },
    ...overrides,
  });
  return { worker, calls };
}

const checkoutRequest = () =>
  new Request("https://" + host + "/sandbox/checkout", {
    method: "POST",
    headers: { Origin: "https://" + host },
  });

function webhookRequest(signature) {
  const ts = String(now());
  const hash = createHmac("sha256", secret)
    .update("id:" + orderId.toLowerCase() + ";request-id:synthetic;ts:" + ts + ";")
    .digest("hex");
  return new Request("https://" + host + "/sandbox/webhook?data.id=" + orderId + "&type=order", {
    method: "POST",
    headers: {
      "x-request-id": "synthetic",
      "x-signature": "ts=" + ts + ",v1=" + (signature ?? hash),
    },
  });
}

test("checkout durably claims before provider POST and attaches before returning URL", async () => {
  const { worker, calls } = fixture("checkout");
  const result = await worker.fetch(checkoutRequest(), env);
  assert.equal(result.status, 200);
  assert.equal((await result.json()).mode, "TEST");
  assert.deepEqual(
    calls.filter((x) => ["IDENTITY", "reserve", "claim", "POST", "attach"].includes(x)),
    ["IDENTITY", "reserve", "claim", "POST", "attach"],
  );
  assert.equal((await worker.fetch(checkoutRequest(), env)).status, 503);
  assert.equal(calls.filter((x) => x === "POST").length, 1);
});

test("unadmitted or unauthorized checkout never connects", async () => {
  const a = fixture("checkout", { authorizeVersion: async () => false });
  assert.equal((await a.worker.fetch(checkoutRequest(), env)).status, 503);
  assert.deepEqual(a.calls, []);
  const b = fixture("checkout", { verifyAccess: async () => ({ subject: "other" }) });
  assert.equal((await b.worker.fetch(checkoutRequest(), env)).status, 403);
  assert.deepEqual(b.calls, []);
});

test("rejects supplied billing ID and mixed bindings", async () => {
  const { worker, calls } = fixture("checkout");
  const input = new Request("https://" + host + "/sandbox/checkout", {
    method: "POST",
    headers: { Origin: "https://" + host },
    body: JSON.stringify({ billingId: "other" }),
  });
  assert.equal((await worker.fetch(input, env)).status, 400);
  assert.equal(
    (await worker.fetch(checkoutRequest(), { ...env, MASTER_HYPERDRIVE: {} })).status,
    503,
  );
  assert.deepEqual(calls, []);
});

test("invalid webhook signature reaches neither provider nor database", async () => {
  const { worker, calls } = fixture("webhook");
  assert.equal((await worker.fetch(webhookRequest("a".repeat(64)), env)).status, 503);
  assert.deepEqual(calls, []);
});

test("webhook reads provider, checks reserved intent and commits test confirmation", async () => {
  const { worker, calls } = fixture("webhook");
  assert.equal((await worker.fetch(webhookRequest(), env)).status, 200);
  assert.equal((await worker.fetch(webhookRequest(), env)).status, 200);
  assert.deepEqual(
    calls.filter((x) => ["GET", "read", "observe"].includes(x)),
    ["GET", "read", "observe", "GET", "read", "observe"],
  );
});

test("revocation before commit rolls back without provider POST", async () => {
  let checks = 0;
  const { worker, calls } = fixture("checkout", { authorizeVersion: async () => ++checks < 3 });
  assert.equal((await worker.fetch(checkoutRequest(), env)).status, 503);
  assert.ok(calls.includes("ROLLBACK"));
  assert.ok(!calls.includes("POST"));
});

test("unverified test identity cannot reserve or claim an invoice", async () => {
  const { worker, calls } = fixture("checkout", {
    fetcher: async () => Response.json({ id: 456, site_id: "MLB", tags: [] }),
  });
  assert.equal((await worker.fetch(checkoutRequest(), env)).status, 503);
  assert.deepEqual(calls, []);
});

test("diagnostics identify failed provider identity without leaking exception content", async () => {
  const labels = [];
  const { worker, calls } = fixture("checkout", {
    diagnose: (label) => labels.push(label),
    fetcher: async () => {
      throw Error("synthetic-private-marker");
    },
  });
  assert.equal((await worker.fetch(checkoutRequest(), env)).status, 503);
  assert.equal(labels.at(-1), "ORDERS_DIAG_FAILED_PROVIDER_IDENTITY");
  assert.ok(labels.every((label) => /^ORDERS_DIAG_[A-Z_]+$/.test(label)));
  assert.deepEqual(calls, []);
});

test("accepts actual empty byte stream with pinned origin and authorized subject", async () => {
  const { worker, calls } = fixture("checkout");
  const request = new Request("https://" + host + "/sandbox/checkout", {
    method: "POST",
    headers: { Origin: "https://" + host, "Content-Length": "0" },
    body: "",
  });
  assert.notEqual(request.body, null);
  assert.equal((await worker.fetch(request, env)).status, 200);
  assert.equal(calls.filter((x) => x === "POST").length, 1);
});

test("rejects missing, null and foreign origins before provider or DB access", async () => {
  for (const origin of [undefined, "null", "https://foreign.invalid"]) {
    const labels = [];
    const { worker, calls } = fixture("checkout", { diagnose: (label) => labels.push(label) });
    const request = new Request("https://" + host + "/sandbox/checkout", {
      method: "POST",
      headers: origin === undefined ? {} : { Origin: origin },
    });
    assert.equal((await worker.fetch(request, env)).status, 400);
    assert.equal(labels.at(-1), "ORDERS_DIAG_REJECT_ORIGIN");
    assert.deepEqual(calls, []);
  }
});

test("rejects nonempty body even when Content-Length claims zero", async () => {
  const labels = [];
  const { worker, calls } = fixture("checkout", { diagnose: (label) => labels.push(label) });
  const request = new Request("https://" + host + "/sandbox/checkout", {
    method: "POST",
    headers: { Origin: "https://" + host, "Content-Length": "0" },
    body: "x",
  });
  assert.equal((await worker.fetch(request, env)).status, 400);
  assert.equal(labels.at(-1), "ORDERS_DIAG_REJECT_BODY");
  assert.deepEqual(calls, []);
});

test("rejects checkout query parameters with distinct diagnostic", async () => {
  const labels = [];
  const { worker, calls } = fixture("checkout", { diagnose: (label) => labels.push(label) });
  const request = new Request("https://" + host + "/sandbox/checkout?amount=1", {
    method: "POST",
    headers: { Origin: "https://" + host },
  });
  assert.equal((await worker.fetch(request, env)).status, 400);
  assert.equal(labels.at(-1), "ORDERS_DIAG_REJECT_QUERY");
  assert.deepEqual(calls, []);
});

test("rejects stalled body without indefinite read or provider access", async () => {
  const labels = [];
  const { worker, calls } = fixture("checkout", { diagnose: (label) => labels.push(label) });
  const request = new Request("https://" + host + "/sandbox/checkout", {
    method: "POST",
    headers: { Origin: "https://" + host },
    body: new ReadableStream({ pull() {} }),
    duplex: "half",
  });
  assert.equal((await worker.fetch(request, env)).status, 400);
  assert.equal(labels.at(-1), "ORDERS_DIAG_REJECT_BODY");
  assert.deepEqual(calls, []);
});

test("pinned recovery reads existing intent and GETs order without reserve, claim or POST", async () => {
  const methods = [];
  const { worker, calls } = fixture("checkout", {
    config: {
      ...base,
      surface: "checkout",
      role: "neroxa_orders_test_checkout",
      recoveryIntentId: intentId,
      recoveryOrderId: orderId,
    },
    fetcher: async (url, opts) => {
      methods.push(opts.method);
      if (url === "https://api.mercadolibre.com/users/me")
        return Response.json({ id: 456, site_id: "MLB", tags: ["test_user"] });
      assert.equal(url, "https://api.mercadopago.com/v1/orders/" + orderId);
      return Response.json({
        id: orderId,
        type: "online",
        processing_mode: "manual",
        capture_mode: "automatic_async",
        country_code: "BRA",
        currency: "BRL",
        user_id: "456",
        integration_data: { application_id: "789" },
        external_reference: intentId,
        total_amount: "99.00",
        status: "created",
        checkout_url: "https://www.mercadopago.com.br/checkout/v1/redirect?order_id=" + orderId,
      });
    },
  });
  assert.equal((await worker.fetch(checkoutRequest(), env)).status, 200);
  assert.deepEqual(methods, ["GET", "GET"]);
  assert.deepEqual(
    calls.filter((x) => ["read", "attach", "reserve", "claim"].includes(x)),
    ["read", "attach"],
  );
});
