import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHmac, randomBytes } from "node:crypto";
import { readFileSync, readdirSync } from "node:fs";
import { createServer } from "node:http";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { fromCrossJSON, toJSONAsync } from "seroval";
import { createDefaultSerovalPlugins } from "@tanstack/router-core/ssr/client";

const { Miniflare } = await import(pathToFileURL(process.env.MINIFLARE_MODULE).href);
const db = process.env.SYNTHETIC_CONTRACT_DB_URL;
assert.match(
  db,
  /^postgresql:\/\/neroxa_promissao_runtime:[0-9a-f]+@127\.0\.0\.1:55438\/postgres$/,
);
const root = resolve(".output/server");
const config = JSON.parse(readFileSync(resolve(root, "wrangler.json"), "utf8"));
const ssr = resolve(root, "_ssr");
const actionPath = (prefix, name) => {
  const files = readdirSync(ssr).filter((file) => file.startsWith(prefix) && file.endsWith(".mjs"));
  assert.equal(files.length, 1);
  const code = readFileSync(resolve(ssr, files[0]), "utf8");
  const id = code.match(new RegExp(`id: "([0-9a-f]+)",\\s*name: "${name}"`))?.[1];
  assert.match(id ?? "", /^[0-9a-f]{64}$/);
  return "/_serverFn/" + id;
};
const action = actionPath("promissao-contract-review.functions-", "promissaoContractReview");
const ownerAction = actionPath("custom-commercial-transport.functions-", "customCommercialAction");
const staffOrigin = "https://master.neroxa.ia.br";
const ownerOrigin = "https://propostas.neroxa.ia.br";
const pid = process.env.SYNTHETIC_PROPOSAL_ID;
const org = process.env.SYNTHETIC_ORG_ID;
for (const id of [pid, org]) {
  assert.match(id ?? "", /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/);
}
const sub = "10000000-0000-4000-8000-000000000001";
const sid = "20000000-0000-4000-8000-000000000001";
const payload = { proposalId: pid, clientId: org };
const signingKey = randomBytes(32);
const tokens = new Set();
const encode = (obj) => Buffer.from(JSON.stringify(obj)).toString("base64url");
function jwt(overrides = {}) {
  const now = Math.floor(Date.now() / 1000);
  const encoded =
    encode({ alg: "HS256", typ: "JWT" }) +
    "." +
    encode({
      sub,
      aud: "authenticated",
      role: "authenticated",
      aal: "aal2",
      session_id: sid,
      iss: "https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1",
      exp: now + 300,
      iat: now,
      ...overrides,
    });
  const token =
    encoded + "." + createHmac("sha256", signingKey).update(encoded).digest("base64url");
  tokens.add(token);
  return token;
}
const auth = createServer((req, res) => {
  res.setHeader("Content-Type", "application/json");
  if (req.url !== "/auth/v1/user" || !tokens.has(req.headers.authorization?.slice(7))) {
    res.writeHead(401).end(JSON.stringify({ msg: "Fixture denied" }));
    return;
  }
  res.end(
    JSON.stringify({
      id: sub,
      aud: "authenticated",
      role: "authenticated",
      app_metadata: {},
      user_metadata: {},
      created_at: "2026-12-14T00:00:00Z",
    }),
  );
});
await new Promise((ready) => auth.listen(0, "127.0.0.1", ready));

function worker(enabled, binding = true) {
  return new Miniflare({
    cf: false,
    host: "127.0.0.1",
    modules: true,
    scriptPath: resolve(root, config.main),
    modulesRoot: root,
    modulesRules: [{ type: "ESModule", include: ["**/*.mjs", "**/*.js"], fallthrough: true }],
    compatibilityDate: config.compatibility_date,
    compatibilityFlags: config.compatibility_flags,
    bindings: {
      SUPABASE_URL: "http://127.0.0.1:" + auth.address().port,
      SUPABASE_PUBLISHABLE_KEY: "sb_publishable_fixture_only",
      NEROXA_OWNER_PROPOSAL_ENABLED: "true",
      NEROXA_OWNER_PROPOSAL_ACTION_PATH: ownerAction,
      NEROXA_PROMISSAO_CONTRACT_REVIEW_ENABLED: String(enabled),
      NEROXA_PROMISSAO_CONTRACT_REVIEW_PROPOSAL_ID: pid,
      NEROXA_PROMISSAO_CONTRACT_REVIEW_CLIENT_ID: org,
    },
    serviceBindings: { ASSETS: () => new Response(null, { status: 404 }) },
    hyperdrives: binding ? { NEROXA_PROMISSAO_DB: db } : {},
  });
}
async function execute(emulator, options = {}) {
  const res = await emulator.dispatchFetch((options.host ?? staffOrigin) + action, {
    method: "POST",
    headers: {
      Origin: options.origin ?? staffOrigin,
      Authorization: "Bearer " + (options.token ?? jwt()),
      "content-type": "application/json",
      "x-tsr-serverFn": "true",
      accept: "application/json",
    },
    body: JSON.stringify(await toJSONAsync({ data: options.data ?? payload })),
  });
  const body = await res.text();
  let result;
  try {
    result = fromCrossJSON(JSON.parse(body), { plugins: createDefaultSerovalPlugins() });
  } catch {
    /* deny by absence of the expected receipt */
  }
  return { response: res, receipt: result?.result, body };
}

async function denied(emulator, name, options, status) {
  const r = await execute(emulator, options);
  if (status) assert.equal(r.response.status, status);
  assert.equal(r.receipt?.proposal_id, undefined, name);
  assert.doesNotMatch(r.body, /accepted_document_sha256|postgresql:\/\/|CONTRACT_REVIEW_DENIED/i);
  console.log(name + "=PASS");
}

try {
  for (const [name, enabled, binding] of [
    ["CLOSED_RUNTIME", false, true],
    ["MISSING_BINDING", true, false],
  ]) {
    const emulator = worker(enabled, binding);
    try {
      await denied(emulator, name, {});
    } finally {
      await emulator.dispose();
    }
  }
  const emulator = worker(true);
  try {
    const checks = await Promise.all([execute(emulator), execute(emulator)]);
    for (const row of checks) {
      assert.equal(row.response.status, 200);
      assert.equal(row.response.headers.get("cache-control"), "no-store");
      assert.equal(row.receipt?.proposal_id, pid);
      assert.equal(row.receipt?.client_id, org);
      assert.equal(row.receipt?.setup_cents, 14990);
      assert.equal(row.receipt?.monthly_cents, 9990);
      assert.equal(row.receipt?.scope?.length, 11);
      assert.match(row.receipt?.accepted_document_sha256, /^[0-9a-f]{64}$/);
    }
    assert.deepEqual(checks[0].receipt, checks[1].receipt);
    console.log("EXACT_WORKER_CONCURRENT_RECEIPT=PASS");
    await denied(
      emulator,
      "OWNER_HOST_CONTRACT_DENIED",
      { host: ownerOrigin, origin: ownerOrigin },
      404,
    );
    const admin = await emulator.dispatchFetch(ownerOrigin + "/master-comercial");
    assert.equal(admin.status, 404);
    console.log("OWNER_HOST_MASTER_DENIED=PASS");
    await denied(emulator, "CROSS_ORIGIN_DENIED", { origin: ownerOrigin });
    await denied(emulator, "WRONG_TENANT_DENIED", { data: { ...payload, clientId: pid } });
    await denied(emulator, "AAL1_DENIED", { token: jwt({ aal: "aal1" }) });
    await denied(emulator, "WRONG_SESSION_DENIED", { token: jwt({ session_id: pid }) });
    assert.match(process.env.SYNTHETIC_LOCAL_SOCKET, /^\/dev\/shm\/neroxa-v2\/socket$/);
    const result = execFileSync(
      process.env.SYNTHETIC_LOCAL_PSQL,
      [
        "-XqAtw",
        "-h",
        process.env.SYNTHETIC_LOCAL_SOCKET,
        "-p",
        "55438",
        "-U",
        "postgres",
        "-d",
        "postgres",
        "-v",
        "ON_ERROR_STOP=1",
        "-c",
        "UPDATE neroxa_promissao_contract_review.lease SET revoked_at=clock_timestamp() " +
          "WHERE approval_reference='synthetic-test-only' AND revoked_at IS NULL AND EXISTS " +
          "(SELECT FROM pg_roles WHERE rolname='fixture_checkout_writer') RETURNING singleton",
      ],
      { encoding: "utf8" },
    );
    assert.equal(result.trim(), "t");
    await denied(emulator, "REVOKED_LEASE_DENIED", {});
  } finally {
    await emulator.dispose();
  }
} finally {
  auth.closeAllConnections();
  await new Promise((done) => auth.close(done));
}
