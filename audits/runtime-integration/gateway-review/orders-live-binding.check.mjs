import test from "node:test";
import assert from "node:assert/strict";
import { createOrdersBindingReview } from "./orders-live-binding-review.mjs";

const project = "iefaoaqzltvpfabyeelj";
const id = "a".repeat(32);
const version = "12345678-1234-4234-8234-123456789abc";
const role = "neroxa_commercial_orders_checkout";
const scope = { project, role, cache: false };
const config = {
  project,
  mode: "PRODUCTION",
  surface: "checkout",
  script: "neroxa-orders-checkout-commercial",
  hyperdriveId: id,
  caCertificateId: "synthetic-ca",
};
const binding = { connectionString: "synthetic" };
const env = {
  WORKER_VERSION: { id: version },
  ORDERS_CHECKOUT_HYPERDRIVE: binding,
  ORDERS_CF_READ_TOKEN: "synthetic-read-only-token",
};
const meta = {
  id: version,
  resources: {
    bindings: [
      { type: "hyperdrive", name: "ORDERS_CHECKOUT_HYPERDRIVE", id },
      { type: "d1", name: "RUNTIME_ADMISSIONS", id: "d617b518-eb23-47b0-bcf2-9c60665cf44f" },
      { type: "version_metadata", name: "WORKER_VERSION" },
    ],
  },
};
const hd = {
  id,
  origin: {
    host: "db." + project + ".supabase.co",
    database: "postgres",
    user: role,
    port: 5432,
    scheme: "postgres",
  },
  caching: { disabled: true },
  mtls: { sslmode: "verify-full", ca_certificate_id: "synthetic-ca" },
};

function setup({ metadata = meta, hyperdrive = hd, settings = config, runtime = env } = {}) {
  const calls = [];
  const verify = createOrdersBindingReview({
    config: settings,
    env: runtime,
    fetcher: async (url, options) => {
      calls.push({ url, options });
      return Response.json({
        success: true,
        result: url.includes("/versions/") ? metadata : hyperdrive,
      });
    },
  });
  return { verify, calls };
}

test("reads exact version and origin on every verification", async () => {
  const { verify, calls } = setup();
  assert.equal(await verify(binding, scope), true);
  assert.equal(await verify(binding, scope), true);
  assert.equal(calls.length, 4);
  assert.ok(calls[0].url.endsWith("/workers/scripts/" + config.script + "/versions/" + version));
  assert.ok(calls[1].url.endsWith("/hyperdrive/configs/" + id));
  for (const { options } of calls) {
    assert.equal(options.method, "GET");
    assert.equal(options.redirect, "manual");
    assert.equal(options.cache, "no-store");
  }
});

test("rejects a substituted binding object before network", async () => {
  const { verify, calls } = setup();
  assert.equal(await verify({ ...binding }, scope), false);
  assert.equal(calls.length, 0);
});

test("rejects foreign versions and duplicate Hyperdrive bindings", async () => {
  for (const metadata of [
    { ...meta, id: "wrong" },
    {
      ...meta,
      resources: {
        bindings: [...meta.resources.bindings, { type: "hyperdrive", name: "OTHER", id }],
      },
    },
  ]) {
    const { verify, calls } = setup({ metadata });
    assert.equal(await verify(binding, scope), false);
    assert.equal(calls.length, 1);
  }
});

test("rejects sandbox origin, wrong role, enabled cache and weak TLS", async () => {
  for (const hyperdrive of [
    { ...hd, origin: { ...hd.origin, host: "db.ectpwklbhgxysccjhbhe.supabase.co" } },
    { ...hd, origin: { ...hd.origin, user: "neroxa_commercial_master_runtime" } },
    { ...hd, caching: { disabled: false } },
    { ...hd, mtls: { ...hd.mtls, sslmode: "require" } },
    { ...hd, mtls: { ...hd.mtls, ca_certificate_id: "wrong" } },
  ]) {
    const { verify } = setup({ hyperdrive });
    assert.equal(await verify(binding, scope), false);
  }
});

test("rejects missing credential and sandbox script before network", async () => {
  for (const options of [
    { runtime: { ...env, ORDERS_CF_READ_TOKEN: undefined } },
    { settings: { ...config, script: "neroxa-orders-checkout-sandbox" } },
  ]) {
    const { verify, calls } = setup(options);
    assert.equal(await verify(binding, scope), false);
    assert.equal(calls.length, 0);
  }
});

test("rejects failed provider metadata read", async () => {
  const verify = createOrdersBindingReview({
    config,
    env,
    fetcher: async () => new Response(null, { status: 403 }),
  });
  assert.equal(await verify(binding, scope), false);
});
