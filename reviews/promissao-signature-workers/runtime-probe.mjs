import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { createHash } from "node:crypto";

const { Miniflare, convertV4MiniflareOptions, Response: RuntimeResponse } = await import(
  pathToFileURL(process.env.MINIFLARE_MODULE).href
);
assert.equal(typeof convertV4MiniflareOptions, "function");
assert.equal(typeof RuntimeResponse, "function");
// The v5 converter is the upstream-supported migration path. Supply the complete
// explicit module list rather than the removed automatic module discovery rules.
function emulator(config) {
  const converted = convertV4MiniflareOptions(config);
  assert.equal(converted.workers.length, 1);
  return new Miniflare(converted);
}
const output = resolve(".output/server");
const generated = JSON.parse(readFileSync(resolve(output, "wrangler.json"), "utf8"));
// Local runtime only. Do not edit the generated artifact or claim exact parity.
const labMaxDate = "2026-12-08";
assert.match(generated.compatibility_date, /^\d{4}-\d{2}-\d{2}$/);
const labDate = generated.compatibility_date > labMaxDate ? labMaxDate : generated.compatibility_date;
const exactDate = labDate === generated.compatibility_date;
console.log("WORKER_COMPATIBILITY_DATE", generated.compatibility_date);
console.log("LOCAL_EMULATOR_COMPATIBILITY_DATE", labDate);
console.log(exactDate ? "EXACT_RUNTIME_DATE_MATCH" : "EXACT_RUNTIME_DATE_BLOCKED");
const options = {
  compatibilityDate: labDate,
  compatibilityFlags: [...new Set([...(generated.compatibility_flags ?? []), "nodejs_compat"])],
  cf: false,
  host: "127.0.0.1",
  outboundService: () => new RuntimeResponse("External network disabled", { status: 503 }),
};
const owner = "https://propostas.neroxa.ia.br";
const cid = "70000000-0000-4000-8000-000000000099";
const pid = "60000000-0000-4000-8000-000000000001";
const page = "/assinar-contrato?customId=" + cid;
const proposal = "/proposta-publica?customId=" + pid;
const baseBindings = {
  NEROXA_OWNER_PROPOSAL_ENABLED: "false",
  NEROXA_OWNER_SIGNATURE_ENABLED: "false",
  NEROXA_CUSTOM_COMMERCIAL_ENABLED: "false",
  NEROXA_PROPOSAL_ONLY_ENABLED: "false",
  NEROXA_PROMISSAO_TRANSPORT_ENABLED: "false",
  NEROXA_CONTRACT_DRAFT_ID: cid,
  SUPABASE_URL: "https://auth.invalid",
  SUPABASE_PUBLISHABLE_KEY: "synthetic-not-a-real-key",
};
const entry = resolve(output, generated.main ?? "index.mjs");
const serverFiles = readdirSync(output, { recursive: true })
  .filter((p) => /\.(mjs|js)$/.test(p))
  .sort();
const modules = [
  { type: "ESModule", path: entry },
  ...serverFiles
    .map((p) => resolve(output, p))
    .filter((p) => p !== entry)
    .map((path) => ({ type: "ESModule", path })),
];
assert.ok(modules.length > 1, "Expected a compiled module graph");
console.log("EXPLICIT_WORKER_MODULES", modules.length);
function built(bindings) {
  return emulator({
    ...options,
    modules,
    modulesRoot: output,
    bindings: { ...baseBindings, ...bindings },
    serviceBindings: { ASSETS: () => new RuntimeResponse(null, { status: 404 }) },
  });
}
async function closed(mf, path, init) {
  const response = await mf.dispatchFetch(owner + path, init);
  assert.equal(response.status, 404, path);
  assert.equal(response.headers.get("cache-control"), "no-store", path);
}
const off = built({});
try {
  await closed(off, proposal);
  await closed(off, page);
  await closed(off, "/_serverFn/not-authorized", { method: "POST", headers: { origin: owner } });
  console.log("BUILT_MASTER_SIGNATURE_DEFAULT_CLOSED_PASS");
} finally {
  await off.dispose();
}
const on = built({
  NEROXA_OWNER_SIGNATURE_ENABLED: "true",
  // A synthetic fixed route tests ingress only, not the generated serverFn mapping.
  NEROXA_OWNER_SIGNATURE_ACTION_PATH: "/_serverFn/synthetic-pinned",
});
try {
  for (const path of [
    proposal,
    "/master",
    "/assinar-contrato",
    page + "&review=provider",
    page + "&token=legacy",
    page + "&customId=" + cid,
    "/assinar-contrato?customId=" + pid,
  ]) {
    await closed(on, path);
  }
  await closed(on, "/_serverFn/unrelated", { method: "POST", headers: { origin: owner } });
  await closed(on, "/_serverFn/synthetic-pinned", {
    method: "POST",
    headers: { origin: "https://master.neroxa.ia.br" },
  });
  const response = await on.dispatchFetch(owner + page);
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.equal(response.headers.get("referrer-policy"), "no-referrer");
  assert.equal(response.headers.get("x-frame-options"), "DENY");
  assert.match(await response.text(), /Carregando/);
  console.log("BUILT_MASTER_SIGNATURE_OWNER_SSR_SCOPE_FOCUSED_PASS");
} finally {
  await on.dispose();
}
// Record generated artifact digest and candidate endpoint identifiers without guessing or
// making a release approval dependent on an unverified manifest match.
const hash = createHash("sha256");
for (const path of serverFiles) {
  hash.update(path);
  hash.update(readFileSync(resolve(output, path)));
}
console.log("BUILT_SERVER_TREE_SHA256", hash.digest("hex"));

const staffUrl = process.env.LAB_STAFF_DATABASE_URL;
const ownerUrl = process.env.LAB_OWNER_DATABASE_URL;
assert.match(staffUrl, /^postgresql:\/\/neroxa_promissao_runtime:[a-f0-9]+@127\.0\.0\.1:55432\/postgres$/);
assert.match(ownerUrl, /^postgresql:\/\/neroxa_promissao_owner_runtime:[a-f0-9]+@127\.0\.0\.1:55432\/postgres$/);
const probePath = resolve(process.env.PROBE_BUNDLE);
const probe = emulator({
  ...options,
  modules: [{ type: "ESModule", path: probePath }],
  modulesRoot: dirname(probePath),
  hyperdrives: { NEROXA_PROMISSAO_DB: staffUrl, NEROXA_PROMISSAO_OWNER_DB: ownerUrl },
});
try {
  const response = await probe.dispatchFetch("https://master.neroxa.ia.br/runtime-probe");
  assert.equal(response.status, 200, await response.clone().text());
  assert.deepEqual(await response.json(), {
    staffOnly: true,
    ownerOnly: true,
    staffCannotReviewCustomer: true,
    ownerCannotReviewProvider: true,
    wrongSession: true,
    noBinding: true,
    unknownOrigin: true,
    sameSignedDocument: true,
  });
  console.log("SIGNATURE_WORKER_PRIVATE_BINDINGS_FOCUSED_PASS");
} finally {
  await probe.dispose();
}
