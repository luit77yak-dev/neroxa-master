import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { createServer } from "node:http";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { createHmac, randomBytes } from "node:crypto";
import { fromCrossJSON, toJSONAsync } from "seroval";
import { createDefaultSerovalPlugins } from "@tanstack/router-core/ssr/client";

const { Miniflare } = await import(pathToFileURL(process.env.MINIFLARE_MODULE).href);
const staffDb = process.env.SYNTHETIC_STAFF_DB_URL;
const ownerDb = process.env.SYNTHETIC_OWNER_DB_URL;
assert.match(
  staffDb,
  /^postgresql:\/\/neroxa_promissao_runtime:[a-f0-9]+@127\.0\.0\.1:55438\/neroxa_delivery_candidate$/,
);
assert.match(
  ownerDb,
  /^postgresql:\/\/neroxa_promissao_owner_runtime:[a-f0-9]+@127\.0\.0\.1:55438\/neroxa_delivery_candidate$/,
);
const fixture = JSON.parse(process.env.SYNTHETIC_DELIVERY_WITNESS);
const cid = "90000000-0000-4000-8000-000000000001";
const staffOrigin = "https://master.neroxa.ia.br";
const ownerOrigin = "https://propostas.neroxa.ia.br";
const root = resolve(".output/server");
const config = JSON.parse(readFileSync(resolve(root, "wrangler.json"), "utf8"));
const ssr = resolve(root, "_ssr");
const files = readdirSync(ssr).filter((file) => file.startsWith("promissao-delivery.functions-"));
assert.equal(files.length, 1);
const code = readFileSync(resolve(ssr, files[0]), "utf8");
const actionId = code.match(/id: "([a-f0-9]{64})",\s*name: "promissaoDeliveryAction"/)?.[1];
assert.match(actionId ?? "", /^[a-f0-9]{64}$/);
const actionPath = "/_serverFn/" + actionId;

const key = randomBytes(32);
const tokens = new Map();
const encode = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");
function sign(subject, session, level = "aal2") {
  const now = Math.floor(Date.now() / 1000);
  const value =
    encode({ alg: "HS256", typ: "JWT" }) +
    "." +
    encode({
      sub: subject,
      session_id: session,
      role: "authenticated",
      aud: "authenticated",
      iss: "https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1",
      aal: level,
      exp: now + 600,
      iat: now,
    });
  const token = value + "." + createHmac("sha256", key).update(value).digest("base64url");
  tokens.set(token, subject);
  return token;
}
const staffToken = sign(fixture.provider_id, fixture.staff_session);
const ownerToken = sign(fixture.owner_id, fixture.owner_session);
const aal1 = sign(fixture.owner_id, fixture.owner_session, "aal1");
const wrongSession = sign(fixture.owner_id, cid);
const auth = createServer((req, res) => {
  res.setHeader("Content-Type", "application/json");
  const subject = tokens.get(req.headers.authorization?.slice(7));
  if (!subject || req.url !== "/auth/v1/user") {
    res.writeHead(401).end(JSON.stringify({ msg: "Fixture denied" }));
    return;
  }
  res.end(
    JSON.stringify({
      id: subject,
      aud: "authenticated",
      role: "authenticated",
      app_metadata: {},
      user_metadata: {},
      created_at: "2026-12-14T00:00:00Z",
    }),
  );
});
await new Promise((ready) => auth.listen(0, "127.0.0.1", ready));

function worker(enabled) {
  return new Miniflare({
    modules: true,
    scriptPath: resolve(root, config.main),
    modulesRoot: root,
    modulesRules: [{ type: "ESModule", include: ["**/*.mjs", "**/*.js"], fallthrough: true }],
    compatibilityDate: config.compatibility_date,
    compatibilityFlags: config.compatibility_flags,
    host: "127.0.0.1",
    cf: false,
    bindings: {
      SUPABASE_URL: "http://127.0.0.1:" + auth.address().port,
      SUPABASE_PUBLISHABLE_KEY: "sb_publishable_fixture_only",
      NEROXA_PROMISSAO_DELIVERY_ENABLED: String(enabled),
      NEROXA_PROMISSAO_DELIVERY_OWNER_ENABLED: String(enabled),
      NEROXA_PROMISSAO_DELIVERY_CONTRACT_ID: cid,
      NEROXA_PROMISSAO_DELIVERY_ACTION_PATH: actionPath,
    },
    hyperdrives: { NEROXA_PROMISSAO_DB: staffDb, NEROXA_PROMISSAO_OWNER_DB: ownerDb },
    serviceBindings: { ASSETS: () => new Response(null, { status: 404 }) },
  });
}

async function rpc(runtime, host, token, input, origin = host) {
  const response = await runtime.dispatchFetch(host + actionPath, {
    method: "POST",
    headers: {
      Origin: origin,
      Authorization: "Bearer " + token,
      "content-type": "application/json",
      "x-tsr-serverFn": "true",
      accept: "application/json",
    },
    body: JSON.stringify(await toJSONAsync({ data: { id: cid, ...input } })),
  });
  const text = await response.text();
  const receipt = response.headers.get("content-type")?.includes("application/json")
    ? fromCrossJSON(JSON.parse(text), { plugins: createDefaultSerovalPlugins() }).result
    : undefined;
  return { response, receipt };
}

try {
  const closed = worker(false);
  try {
    const { response } = await rpc(closed, ownerOrigin, ownerToken, { action: "review_contract" });
    assert.equal(response.status, 404);
    console.log("CLOSED_CONTRACT_OWNER_ROUTE=PASS");
  } finally {
    await closed.dispose();
  }
  const live = worker(true);
  try {
    const [staff, owner] = await Promise.all([
      rpc(live, staffOrigin, staffToken, { action: "review_provider_contract" }),
      rpc(live, ownerOrigin, ownerToken, { action: "review_contract" }),
    ]);
    assert.equal(staff.response.status, 200);
    assert.equal(owner.response.status, 200);
    assert.equal(owner.response.headers.get("cache-control"), "no-store");
    assert.equal(owner.receipt?.document.contract_id, cid);
    assert.equal(owner.receipt?.document.instrument.sha256, fixture.instrument_hash);
    assert.equal(owner.receipt?.signingAvailable, false);
    assert.deepEqual(staff.receipt.document, owner.receipt.document);
    console.log("EXACT_WORKER_STAFF_AND_OWNER_DOCUMENT=PASS");

    for (const [name, host, token, data, origin] of [
      [
        "CROSS_CHANNEL_DENIED",
        ownerOrigin,
        staffToken,
        { action: "review_provider_contract" },
        ownerOrigin,
      ],
      ["OWNER_AAL1_DENIED", ownerOrigin, aal1, { action: "review_contract" }, ownerOrigin],
      [
        "OWNER_SESSION_MISMATCH_DENIED",
        ownerOrigin,
        wrongSession,
        { action: "review_contract" },
        ownerOrigin,
      ],
      [
        "OWNER_CROSS_ORIGIN_DENIED",
        ownerOrigin,
        ownerToken,
        { action: "review_contract" },
        staffOrigin,
      ],
    ]) {
      const { receipt } = await rpc(live, host, token, data, origin);
      assert.equal(receipt?.document, undefined);
      console.log(name + "=PASS");
    }
    const master = await live.dispatchFetch(ownerOrigin + "/master-comercial");
    assert.equal(master.status, 404);
    console.log("OWNER_MASTER_ROUTE_DENIED=PASS");
  } finally {
    await live.dispose();
  }
} finally {
  auth.closeAllConnections();
  await new Promise((done) => auth.close(done));
}
