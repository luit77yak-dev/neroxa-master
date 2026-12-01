import test from "node:test";
import assert from "node:assert/strict";
import { createHash, createHmac } from "node:crypto";
import { runInNewContext } from "node:vm";
import {
  createOrdersLiveReviewAdapter,
  reviewAccountMoneyApproval,
} from "./orders-live-review.mjs";
import { createOrdersLiveWebhookReview } from "./orders-live-webhook-review.mjs";
import { createOrdersLiveTransactionReview } from "./orders-live-transaction-review.mjs";
import { createOrdersLiveCheckoutReview } from "./orders-live-checkout-review.mjs";
import { createOrdersLiveHttpReview } from "./orders-live-http-review.mjs";

const id = "ORD01KS5AJ6HTK2HRQ3XJ3C2JCKP9";
const paymentId = "PAY01J67CQQH5904WDBVZEM4JMEP3";
const intent = {
  id: "00000000-0000-4000-8000-000000000001",
  billingId: "00000000-0000-4000-8000-000000000002",
  mode: "PRODUCTION",
  currency: "BRL",
  amountCents: 9900,
  orderId: id,
  merchantId: "456",
  applicationId: "789",
  paymentId,
  state: "CONFIRMED",
};
const token = "APP_USR-synthetic-only";
const secret = "synthetic-webhook-secret-not-real-123";
const now = () => 1780000000000;
const order = {
  id,
  type: "online",
  processing_mode: "manual",
  capture_mode: "automatic_async",
  country_code: "BRA",
  currency: "BRL",
  user_id: "456",
  integration_data: { application_id: "789" },
  external_reference: intent.id,
  total_amount: "99.00",
  total_paid_amount: "99.00",
  status: "processed",
  status_detail: "accredited",
  last_updated_date: "2026-05-28T12:00:00Z",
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
};
function fixture(patch = {}, overrides = {}) {
  const calls = [];
  const adapter = createOrdersLiveReviewAdapter({
    accessToken: token,
    credentialSha256: createHash("sha256").update(token).digest("hex"),
    webhookSecret: secret,
    merchantId: "456",
    applicationId: "789",
    now,
    fetcher: async (url, opts) => {
      calls.push({ url, opts });
      if (url === "https://api.mercadolibre.com/users/me")
        return Response.json({ id: 456, site_id: "MLB", tags: ["normal"] });
      const created = {
        ...order,
        status: "created",
        status_detail: undefined,
        total_paid_amount: undefined,
        transactions: undefined,
        checkout_url: "https://www.mercadopago.com.br/checkout/v1/redirect?order_id=" + id,
      };
      return Response.json({ ...(opts.method === "POST" ? created : order), ...patch });
    },
    ...overrides,
  });
  return { adapter, calls };
}
const url = "https://example.invalid/webhook?data.id=" + id + "&type=order";
function headers(ts = String(now()), signature) {
  const hash = createHmac("sha256", secret)
    .update("id:" + id.toLowerCase() + ";request-id:synthetic;ts:" + ts + ";")
    .digest("hex");
  return new Headers({
    "x-request-id": "synthetic",
    "x-signature": "ts=" + ts + ",v1=" + (signature ?? hash),
  });
}
const load = async () => intent;
test("commercial review checkout uses durable idempotency and exact amount", async () => {
  const { adapter, calls } = fixture();
  assert.equal((await adapter.createOrder(intent)).orderId, id);
  assert.equal(calls[1].opts.headers["X-Idempotency-Key"], intent.id);
  assert.equal(JSON.parse(calls[1].opts.body).total_amount, "99.00");
  assert.ok(calls.every((x) => x.opts.redirect === "manual"));
});
test("sandbox identities and malformed credential pin are rejected", async () => {
  assert.throws(() => fixture({}, { merchantId: "3889434290" }));
  assert.throws(() => fixture({}, { applicationId: "768717810156371" }));
  const pinned = fixture({}, { credentialSha256: "a".repeat(64) });
  await assert.rejects(pinned.adapter.createOrder(intent));
  assert.equal(pinned.calls.length, 0);
  const account = fixture(
    {},
    {
      fetcher: async () => Response.json({ id: 456, site_id: "MLB", tags: ["test_user"] }),
    },
  );
  await assert.rejects(account.adapter.createOrder(intent));
  await assert.rejects(fixture().adapter.createOrder({ ...intent, mode: "TEST" }));
});
test("signature and identity binding precede financial evidence", async () => {
  const { adapter, calls } = fixture();
  await assert.rejects(adapter.observeOrder(url, headers(undefined, "a".repeat(64)), load));
  await assert.rejects(adapter.observeOrder(url, headers(String(now() - 301000)), load));
  assert.equal(calls.length, 0);
  for (const patch of [
    { id: id.replace("ORD", "ORDTST") },
    { user_id: "999" },
    { integration_data: { application_id: "999" } },
    { total_amount: "98.00" },
    { capture_mode: "manual" },
  ]) {
    await assert.rejects(fixture(patch).adapter.observeOrder(url, headers(), load));
  }
  await assert.rejects(
    adapter.observeOrder(url, headers(), async () => ({ ...intent, merchantId: "999" })),
  );
});
test("accredited order cannot manufacture approval time", async () => {
  const proof = await fixture().adapter.observeOrder(url, headers(), load);
  assert.equal(proof.state, "ACCREDITED_TIMESTAMP_UNVERIFIED");
  assert.equal(proof.paymentId, paymentId);
  assert.equal("approved_at" in proof, false);
  assert.equal("approvedAt" in proof, false);
  for (const patch of [
    { total_paid_amount: "98.00" },
    { transactions: { ...order.transactions, chargebacks: [{}] } },
    { transactions: { ...order.transactions, refunds: [{}] } },
  ]) {
    await assert.rejects(fixture(patch).adapter.observeOrder(url, headers(), load));
  }
  assert.deepEqual(
    await fixture({ status: "processing" }).adapter.observeOrder(url, headers(), load),
    { state: "NOT_CONFIRMED" },
  );
});
function refund(full) {
  return {
    status: full ? "refunded" : "processed",
    status_detail: full ? "refunded" : "partially_refunded",
    transactions: {
      payments: [
        {
          ...order.transactions.payments[0],
          status: full ? "refunded" : "processed",
          status_detail: full ? "refunded" : "partially_refunded",
        },
      ],
      refunds: [
        {
          id: "REF01KRH48XPG7HJSJ565BDTVPH2F",
          transaction_id: paymentId,
          status: "processed",
          amount: full ? "99.00" : "1.00",
        },
      ],
    },
  };
}
test("full and partial refund proof requires exact committed payment", async () => {
  for (const full of [true, false]) {
    const { adapter } = fixture(refund(full));
    const proof = await adapter.observeOrder(url, headers(), load);
    assert.equal(proof.state, "REVERSAL_REVIEW");
    assert.equal(proof.reason, full ? "FULL_REFUND" : "PARTIAL_REFUND");
    await assert.rejects(
      adapter.observeOrder(url, headers(), async () => ({ ...intent, state: "READY" })),
    );
    await assert.rejects(
      adapter.observeOrder(url, headers(), async () => ({ ...intent, paymentId: "other" })),
    );
  }
});
test("chargeback evidence is review only and cannot reactivate", async () => {
  const patch = {
    status: "charged_back",
    status_detail: "in_process",
    transactions: {
      payments: [
        {
          ...order.transactions.payments[0],
          status: "charged_back",
          status_detail: "in_process",
        },
      ],
      chargebacks: [
        {
          id: "CBK01J67CQQH5904WDBVZEM4JMEP3",
          transaction_id: paymentId,
          status: "in_process",
        },
      ],
    },
  };
  const proof = await fixture(patch).adapter.observeOrder(url, headers(), load);
  assert.equal(proof.reason, "CHARGEBACK");
  assert.equal(proof.state, "REVERSAL_REVIEW");
});

test("account money settlement matches only the exact accredited payment", async () => {
  const proof = await fixture().adapter.observeOrder(url, headers(), load);
  const row = {
    TRANSACTION_TYPE: "SETTLEMENT",
    SOURCE_ID: paymentId,
    ORDER_MP: id,
    EXTERNAL_REFERENCE: intent.id,
    USER_ID: "456",
    APPLICATION_ID: "789",
    TRANSACTION_CURRENCY: "BRL",
    TRANSACTION_AMOUNT: "99.00",
    SETTLEMENT_DATE: "2026-05-28T09:00:00-0300",
  };
  const evidence = reviewAccountMoneyApproval(proof, row);
  assert.equal(evidence.state, "REPORT_APPROVAL_MATCH_REVIEW");
  assert.equal(evidence.approvedAt, "2026-05-28T12:00:00.000Z");
  assert.equal(evidence.approvalSource, "ACCOUNT_MONEY_SETTLEMENT_DATE");
  assert.equal(evidence.paymentId, paymentId);
  for (const patch of [
    { TRANSACTION_TYPE: "CHARGEBACK" },
    { SOURCE_ID: "12345" },
    { ORDER_MP: "another" },
    { EXTERNAL_REFERENCE: "another" },
    { USER_ID: "999" },
    { APPLICATION_ID: "999" },
    { TRANSACTION_CURRENCY: "USD" },
    { TRANSACTION_AMOUNT: "98.00" },
    { SETTLEMENT_DATE: undefined },
    { SETTLEMENT_DATE: "2026-02-30T09:00:00Z" },
    { SETTLEMENT_DATE: "2026-05-28T24:00:00Z" },
    { SETTLEMENT_DATE: "2026-05-28T09:00:00" },
  ]) {
    assert.throws(() => reviewAccountMoneyApproval(proof, { ...row, ...patch }));
  }
  assert.throws(() => reviewAccountMoneyApproval({ ...proof, state: "REVERSAL_REVIEW" }, row));
});

function webhookReview(patch = {}, options = {}) {
  const { adapter, calls } = fixture(patch);
  const operations = [];
  const audit = "00000000-0000-4000-8000-000000000003";
  const handle = createOrdersLiveWebhookReview({
    host: "example.invalid",
    merchantId: intent.merchantId,
    applicationId: intent.applicationId,
    gateway: adapter,
    authorize: async () => true,
    transaction: async (operation, input, check, admission) => {
      operations.push({ operation, input });
      const receipt =
        operation === "read"
          ? intent
          : operation === "reverse"
            ? { id: intent.id, state: "REVIEW_REQUIRED", changed: true, audit_id: audit }
            : {
                id: intent.id,
                billingId: intent.billingId,
                mode: "PRODUCTION",
                state: "CONFIRMED",
                changed: true,
                orderId: id,
                paymentId,
                audit_id: audit,
              };
      const result = { ...receipt, ...options.receiptPatch?.[operation] };
      if (!check(result)) throw Error("invalid receipt");
      await admission();
      return result;
    },
    ...options.overrides,
  });
  return { handle, calls, operations };
}

function liveNotification(signature) {
  return new Request(url, {
    method: "POST",
    headers: headers(undefined, signature),
    body: '{"approved_at":"invented","amount":1}',
  });
}

test("live webhook passes only authenticated accredited proof to observed confirmation", async () => {
  const { handle, operations } = webhookReview();
  // Only the reviewed path is accepted, not the adapter fixture's generic route.
  const request = new Request(url.replace("/webhook?", "/orders/webhook?"), {
    method: "POST",
    headers: headers(),
    body: '{"approved_at":"invented","amount":1}',
  });
  assert.equal((await handle(request)).status, 200);
  assert.deepEqual(
    operations.map((x) => x.operation),
    ["read", "confirm-observed"],
  );
  assert.equal(operations[1].input.evidence, "ORDERS_PROCESSED_ACCREDITED");
  assert.equal(operations[1].input.amount_cents, 9900);
  assert.equal("approved_at" in operations[1].input, false);
});

test("live webhook rejects wrong path, admission, signature, state and receipt", async () => {
  const notification = (signature) =>
    new Request(url.replace("/webhook?", "/orders/webhook?"), {
      method: "POST",
      headers: headers(undefined, signature),
    });
  const wrongPath = webhookReview();
  assert.equal((await wrongPath.handle(liveNotification())).status, 404);
  const unadmitted = webhookReview({}, { overrides: { authorize: async () => false } });
  assert.equal((await unadmitted.handle(notification())).status, 503);
  assert.equal(unadmitted.calls.length, 0);
  const invalid = webhookReview();
  assert.equal((await invalid.handle(notification("a".repeat(64)))).status, 503);
  assert.equal(invalid.operations.length, 0);
  assert.equal(invalid.calls.length, 0);
  const pending = webhookReview({ status: "processing" });
  assert.equal((await pending.handle(notification())).status, 503);
  assert.deepEqual(
    pending.operations.map((x) => x.operation),
    ["read"],
  );
  const badReceipt = webhookReview(
    {},
    { receiptPatch: { "confirm-observed": { paymentId: "bad" } } },
  );
  assert.equal((await badReceipt.handle(notification())).status, 503);
  const badIdentity = webhookReview({}, { receiptPatch: { read: { merchantId: "999" } } });
  assert.equal((await badIdentity.handle(notification())).status, 503);
  assert.deepEqual(
    badIdentity.operations.map((x) => x.operation),
    ["read"],
  );
});

test("live webhook routes verified reversal to hold, never to confirmation", async () => {
  const { handle, operations } = webhookReview(refund(true));
  const request = new Request(url.replace("/webhook?", "/orders/webhook?"), {
    method: "POST",
    headers: headers(),
  });
  assert.equal((await handle(request)).status, 200);
  assert.deepEqual(
    operations.map((x) => x.operation),
    ["read", "reverse"],
  );
  assert.equal(operations[1].input.reason, "FULL_REFUND");
});

function transactionReview(overrides = {}) {
  const calls = [];
  const role = "neroxa_commercial_orders_webhook";
  const binding = { connectionString: "synthetic-only" };
  const transaction = createOrdersLiveTransactionReview({
    binding,
    verifyBinding: async (value, expected) => {
      assert.equal(value, binding);
      assert.equal(expected.role, role);
      assert.equal(expected.cache, false);
      calls.push("BINDING");
      return true;
    },
    connect: async () => {
      calls.push("CONNECT");
      return {
        async query(sql, args) {
          if (sql.startsWith("SELECT current_user")) {
            return {
              rows: [
                {
                  actor: role,
                  session_actor: role,
                  db: "postgres",
                  ssl: true,
                  ...overrides.identity,
                },
              ],
            };
          }
          if (sql.startsWith("SELECT private.")) {
            assert.equal(
              sql,
              "SELECT private.neroxa_orders_live_webhook_v1($1::text,$2::jsonb) AS result",
            );
            calls.push(args[0]);
            assert.deepEqual(JSON.parse(args[1]), { id: intent.id });
            return { rows: [{ result: { id: intent.id } }] };
          }
          calls.push(sql);
          return { rows: [] };
        },
        async release() {
          calls.push("RELEASE");
        },
      };
    },
    ...overrides.config,
  });
  return { transaction, calls };
}

test("live transaction commits only a verified fixed service receipt", async () => {
  const { transaction, calls } = transactionReview();
  const receipt = await transaction(
    "read",
    { id: intent.id },
    (r) => r.id === intent.id,
    async () => {},
  );
  assert.equal(receipt.id, intent.id);
  assert.deepEqual(calls.slice(-3), ["read", "COMMIT", "RELEASE"]);
});

test("live transaction denies other operations, target, TLS and receipt before commit", async () => {
  const a = transactionReview();
  const allowed = async () => {};
  await assert.rejects(a.transaction("reserve", {}, () => true, allowed));
  assert.deepEqual(a.calls, []);
  const b = transactionReview({ config: { verifyBinding: async () => false } });
  await assert.rejects(b.transaction("read", {}, () => true, allowed));
  assert.deepEqual(b.calls, []);
  const c = transactionReview({ identity: { ssl: false } });
  await assert.rejects(c.transaction("read", {}, () => true, allowed));
  assert.deepEqual(c.calls.slice(-2), ["ROLLBACK", "RELEASE"]);
  assert.ok(!c.calls.includes("read"));
  const d = transactionReview();
  await assert.rejects(d.transaction("read", { id: intent.id }, () => false, allowed));
  assert.deepEqual(d.calls.slice(-3), ["read", "ROLLBACK", "RELEASE"]);
});

test("live transaction rolls back when admission expires before commit", async () => {
  const { transaction, calls } = transactionReview();
  let count = 0;
  await assert.rejects(
    transaction(
      "read",
      { id: intent.id },
      () => true,
      async () => {
        if (++count === 4) throw Error("revoked");
      },
    ),
  );
  assert.deepEqual(calls.slice(-3), ["read", "ROLLBACK", "RELEASE"]);
  assert.ok(!calls.includes("COMMIT"));
});

function checkoutReview(options = {}) {
  const { adapter, calls } = fixture();
  const operations = [];
  let state = options.state ?? "RESERVED";
  const checkout = createOrdersLiveCheckoutReview({
    merchantId: intent.merchantId,
    applicationId: intent.applicationId,
    gateway: adapter,
    authorize: async () => true,
    authorizeInvoice: async () => intent.billingId,
    transaction: async (operation, input, check, gate) => {
      operations.push(operation);
      if (operation === "reserve") assert.equal(input.billing_id, intent.billingId);
      if (operation === "claim") {
        assert.equal(state, "RESERVED");
        state = "CREATING";
      }
      if (operation === "attach") {
        assert.equal(state, "CREATING");
        assert.equal(input.order_id, id);
        if (options.failAttach) throw Error("ambiguous attach");
        state = "READY";
      }
      const result = { ...intent, state, orderId: state === "READY" ? id : null };
      if (!check(result)) throw Error("invalid receipt");
      await gate();
      return result;
    },
    ...options.overrides,
  });
  return { checkout, calls, operations };
}

test("live checkout creates one order after durable claim and returns only after attach", async () => {
  const { checkout, calls, operations } = checkoutReview();
  const receipt = await checkout();
  assert.equal(new URL(receipt.checkoutUrl).searchParams.get("order_id"), id);
  assert.deepEqual(operations, ["reserve", "claim", "attach"]);
  assert.equal(calls.filter((x) => x.opts.method === "POST").length, 1);
  // The fixture GET is an accredited order, so reopening it is denied, not recreated.
  await assert.rejects(checkout());
  assert.equal(calls.filter((x) => x.opts.method === "POST").length, 1);
});

test("live checkout never blindly retries a creating intent or failed attach", async () => {
  const a = checkoutReview({ state: "CREATING" });
  await assert.rejects(a.checkout());
  assert.equal(a.calls.filter((x) => x.opts.method === "POST").length, 0);
  const b = checkoutReview({ failAttach: true });
  await assert.rejects(b.checkout());
  await assert.rejects(b.checkout());
  assert.equal(b.calls.filter((x) => x.opts.method === "POST").length, 1);
});

test("live checkout requires trusted invoice authorization before provider or DB", async () => {
  const { checkout, calls, operations } = checkoutReview({
    overrides: { authorizeInvoice: async () => null },
  });
  await assert.rejects(checkout());
  assert.deepEqual(calls, []);
  assert.deepEqual(operations, []);
});

test("checkout transaction surface cannot invoke webhook confirmation", async () => {
  const { transaction, calls } = transactionReview({ config: { surface: "checkout" } });
  await assert.rejects(
    transaction(
      "confirm-observed",
      {},
      () => true,
      async () => {},
    ),
  );
  assert.deepEqual(calls, []);
});

function httpReview(overrides = {}) {
  const calls = [];
  const role = "neroxa_commercial_orders_checkout";
  const paymentToken = "b".repeat(64);
  let state = "RESERVED";
  let connections = 0;
  const env = {
    WORKER_VERSION: { id: intent.id },
    ORDERS_CHECKOUT_HYPERDRIVE: { connectionString: "synthetic" },
    ORDERS_LIVE_ACCESS_TOKEN: token,
  };
  const worker = createOrdersLiveHttpReview({
    config: {
      project: "iefaoaqzltvpfabyeelj",
      mode: "PRODUCTION",
      surface: "checkout",
      host: "example.invalid",
      artifactId: "a".repeat(64),
      deadline: now() + 60000,
      accessSubject: "synthetic",
      merchantId: intent.merchantId,
      applicationId: intent.applicationId,
      credentialSha256: createHash("sha256").update(token).digest("hex"),
    },
    now,
    authorizeVersion: async () => true,
    verifyAccess: async () => ({ subject: "synthetic", expiresAtMs: now() + 60000 }),
    verifyBinding: async () => true,
    fetcher: async (url, opts) => {
      calls.push(url === "https://api.mercadolibre.com/users/me" ? "IDENTITY" : opts.method);
      if (url === "https://api.mercadolibre.com/users/me")
        return Response.json({ id: 456, site_id: "MLB", tags: ["normal"] });
      return Response.json({
        ...order,
        status: "created",
        status_detail: undefined,
        total_paid_amount: undefined,
        transactions: undefined,
        checkout_url: "https://www.mercadopago.com.br/checkout/v1/redirect?order_id=" + id,
      });
    },
    connect: async () => {
      assert.equal(++connections, 1);
      return {
        async query(sql, args) {
          if (sql.startsWith("SELECT current_user"))
            return { rows: [{ actor: role, session_actor: role, db: "postgres", ssl: true }] };
          if (!sql.startsWith("SELECT private.")) return { rows: [] };
          const [op, raw] = args;
          const input = JSON.parse(raw);
          assert.equal(input.token, paymentToken);
          calls.push(op);
          if (op === "resolve") return { rows: [{ result: { billingId: intent.billingId } }] };
          if (op === "claim") state = "CREATING";
          if (op === "attach") state = "READY";
          return {
            rows: [{ result: { ...intent, state, orderId: state === "READY" ? id : null } }],
          };
        },
        async release() {
          connections--;
        },
      };
    },
    ...overrides,
  });
  const request = (body = { token: paymentToken }, origin = "https://example.invalid") =>
    new Request("https://example.invalid/orders/checkout", {
      method: "POST",
      headers: { "content-type": "application/json", origin },
      body: JSON.stringify(body),
    });
  return { worker, request, env, calls };
}

test("closed HTTP composition resolves capability then claims and attaches once", async () => {
  const { worker, request, env, calls } = httpReview();
  const response = await worker.fetch(request(), env);
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.equal(new URL((await response.json()).checkoutUrl).searchParams.get("order_id"), id);
  assert.equal(calls[0], "resolve");
  assert.deepEqual(
    calls.filter((x) => ["reserve", "claim", "POST", "attach"].includes(x)),
    ["reserve", "claim", "POST", "attach"],
  );
});

test("closed HTTP composition rejects foreign origin, extra fields and mixed binding", async () => {
  const { worker, request, env, calls } = httpReview();
  assert.equal((await worker.fetch(request({}, "https://foreign.invalid"), env)).status, 403);
  assert.equal(
    (await worker.fetch(request({ token: "b".repeat(64), amount: 1 }), env)).status,
    503,
  );
  const mixed = { ...env, MASTER_HYPERDRIVE: {} };
  assert.equal((await worker.fetch(request(), mixed)).status, 503);
  assert.deepEqual(calls, []);
});

test("private GET page requires admission and exact subject and never contacts provider or SQL", async () => {
  const request = new Request("https://example.invalid/orders/checkout");
  const { worker, env, calls } = httpReview();
  const response = await worker.fetch(request, env);
  assert.equal(response.status, 200);
  assert.match(response.headers.get("content-type"), /^text\/html/);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.equal(response.headers.get("referrer-policy"), "no-referrer");
  const html = await response.text();
  assert.match(html, /<button[^>]+disabled>/);
  const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];
  const style = html.match(/<style>([\s\S]*?)<\/style>/)[1];
  for (const content of [script, style])
    assert.ok(
      response.headers
        .get("content-security-policy")
        .includes("sha256-" + createHash("sha256").update(content).digest("base64")),
    );
  assert.deepEqual(calls, []);
  const denied = httpReview({ authorizeVersion: async () => false });
  assert.equal((await denied.worker.fetch(request, denied.env)).status, 503);
  const foreign = httpReview({
    verifyAccess: async () => ({ subject: "foreign", expiresAtMs: now() + 60000 }),
  });
  assert.equal((await foreign.worker.fetch(request, foreign.env)).status, 403);
  const expired = httpReview({
    verifyAccess: async () => ({ subject: "synthetic", expiresAtMs: now() }),
  });
  assert.equal((await expired.worker.fetch(request, expired.env)).status, 403);
  assert.equal((await worker.fetch(new Request(request.url + "?token=bad"), env)).status, 403);
  assert.deepEqual([...denied.calls, ...foreign.calls, ...expired.calls, ...calls], []);
});

test("checkout browser strips fragment and sends exactly one token-only POST on click", async () => {
  const { worker, env } = httpReview();
  const html = await (
    await worker.fetch(new Request("https://example.invalid/orders/checkout"), env)
  ).text();
  const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];
  async function run(hash, destination, fail = false) {
    let click;
    let removed = false;
    const calls = [];
    const redirects = [];
    const button = {
      disabled: true,
      addEventListener: (_, fn) => {
        click = fn;
      },
    };
    const status = { textContent: "" };
    runInNewContext(script, {
      document: { getElementById: (key) => (key === "continue" ? button : status) },
      location: {
        hash,
        pathname: "/orders/checkout",
        search: "",
        protocol: "https:",
        assign: (url) => redirects.push(url),
      },
      history: {
        replaceState: () => {
          removed = true;
        },
      },
      addEventListener: () => {},
      URL,
      AbortSignal,
      fetch: async (url, options) => {
        assert.equal(removed, true);
        calls.push({ url, options });
        if (fail) throw Error("network");
        return Response.json({ checkoutUrl: destination });
      },
    });
    assert.equal(removed, true);
    assert.equal(calls.length, 0);
    if (click) {
      await click();
      await click();
    }
    return { calls, redirects, button, status };
  }
  const valid = "https://www.mercadopago.com.br/checkout/v1/redirect?order_id=" + id;
  const result = await run("#token=" + "b".repeat(64), valid);
  assert.equal(result.calls.length, 1);
  assert.equal(result.calls[0].url, "/orders/checkout");
  assert.equal(result.calls[0].options.method, "POST");
  assert.deepEqual(JSON.parse(result.calls[0].options.body), { token: "b".repeat(64) });
  assert.deepEqual(result.redirects, [valid]);
  const invalid = await run("#token=bad", valid);
  assert.equal(invalid.calls.length, 0);
  assert.equal(invalid.button.disabled, true);
  for (const bad of [
    await run("#token=" + "b".repeat(64), "https://example.invalid"),
    await run("#token=" + "b".repeat(64), valid, true),
  ]) {
    assert.equal(bad.calls.length, 1);
    assert.deepEqual(bad.redirects, []);
  }
});
