import test from "node:test";
import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { createSandboxWorker } from "./worker.mjs";

const now = () => 1780000000000;
const billingId = "00000000-0000-4000-8000-000000000001";
const intentId = "00000000-0000-4000-8000-000000000002";
const host = "sandbox.example.invalid";
const secret = "synthetic-webhook-secret-not-real-123";
const base = {
  project: "iefaoaqzltvpfabyeelj",
  mode: "TEST",
  billingId,
  collectorId: "456",
  host,
  artifactId: "a".repeat(64),
  deadline: now() + 60000,
  accessSubject: "synthetic-operator",
  notificationUrl: "https://" + host + "/sandbox/webhook",
};
const env = {
  WORKER_VERSION: { id: "00000000-0000-4000-8000-000000000003" },
  MP_TEST_HYPERDRIVE: { connectionString: "synthetic" },
  MP_TEST_ACCESS_TOKEN: "TEST-synthetic",
  MP_TEST_WEBHOOK_SECRET: secret,
};

function fixture(surface, overrides = {}) {
  const calls = [];
  const role = "neroxa_mp_test_" + surface;
  let state = surface === "checkout" ? "RESERVED" : "READY";
  const worker = createSandboxWorker({
    config: { ...base, surface, role },
    now,
    authorizeVersion: async () => true,
    verifyAccess: async () => ({ subject: base.accessSubject, expiresAtMs: now() + 30000 }),
    fetcher: async (url, opts) => {
      calls.push(opts.method);
      if (opts.method === "POST") {
        assert.equal(JSON.parse(opts.body).notification_url, base.notificationUrl);
        return Response.json({
          id: "synthetic-pref",
          external_reference: intentId,
          collector_id: 456,
          sandbox_init_point: "https://sandbox.mercadopago.com.br/checkout/v1/redirect",
        });
      }
      return Response.json({
        id: 123,
        live_mode: false,
        collector_id: 456,
        external_reference: intentId,
        currency_id: "BRL",
        transaction_amount: 99,
        transaction_amount_refunded: 0,
        status: "approved",
        status_detail: "accredited",
        date_approved: new Date(now()).toISOString(),
      });
    },
    connect: async () => {
      calls.push("CONNECT");
      return {
        async query(sql, args) {
          if (sql.startsWith("SELECT current_user"))
            return { rows: [{ actor: role, session_actor: role, db: "postgres", ssl: true }] };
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
            assert.equal(input.preference_id, "synthetic-pref");
            state = "READY";
          }
          if (operation === "confirm") {
            assert.equal(input.payment_id, "123");
            assert.equal(input.amount_cents, 9900);
            const changed = state !== "CONFIRMED";
            state = "CONFIRMED";
            return {
              rows: [
                {
                  result: {
                    id: intentId,
                    billing_id: billingId,
                    state,
                    mode: "TEST",
                    changed,
                    audit_id: null,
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
    .update("id:123;request-id:synthetic;ts:" + ts + ";")
    .digest("hex");
  return new Request("https://" + host + "/sandbox/webhook?data.id=123&type=payment", {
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
    calls.filter((x) => ["reserve", "claim", "POST", "attach"].includes(x)),
    ["reserve", "claim", "POST", "attach"],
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
    calls.filter((x) => ["GET", "read", "confirm"].includes(x)),
    ["GET", "read", "confirm", "GET", "read", "confirm"],
  );
});

test("revocation before commit rolls back without provider POST", async () => {
  let checks = 0;
  const { worker, calls } = fixture("checkout", { authorizeVersion: async () => ++checks < 3 });
  assert.equal((await worker.fetch(checkoutRequest(), env)).status, 503);
  assert.ok(calls.includes("ROLLBACK"));
  assert.ok(!calls.includes("POST"));
});
