import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";

const { Miniflare } = await import(pathToFileURL(process.env.MINIFLARE_MODULE).href);
const output = resolve(".output/server");
const generated = JSON.parse(readFileSync(resolve(output, "wrangler.json"), "utf8"));
const options = {
  modules: true,
  compatibilityDate: generated.compatibility_date,
  compatibilityFlags: [...new Set([...(generated.compatibility_flags ?? []), "nodejs_compat"])],
  cf: false,
  telemetry: false,
  host: "127.0.0.1",
};
const mf = new Miniflare({
  ...options,
  scriptPath: resolve(output, generated.main ?? "index.mjs"),
  modulesRoot: output,
  modulesRules: [{ type: "ESModule", include: ["**/*.mjs", "**/*.js"], fallthrough: true }],
  bindings: {
    NEROXA_OWNER_PROPOSAL_ENABLED: "false",
    NEROXA_CUSTOM_COMMERCIAL_ENABLED: "false",
    NEROXA_PROPOSAL_ONLY_ENABLED: "false",
    NEROXA_PROMISSAO_TRANSPORT_ENABLED: "false",
  },
  serviceBindings: { ASSETS: () => new Response(null, { status: 404 }) },
});
try {
  const response = await mf.dispatchFetch("https://propostas.neroxa.ia.br/proposta-publica");
  assert.equal(response.status, 404);
  assert.equal(response.headers.get("cache-control"), "no-store");
  console.log("BUILT_MASTER_OWNER_DISABLED_PASS");
} finally {
  await mf.dispose();
}

const url = process.env.LAB_DATABASE_URL;
assert.match(
  url,
  /^postgresql:\/\/neroxa_runtime:[a-f0-9]+@127\.0\.0\.1:55432\/neroxa_worker_lab$/,
);
const probe = new Miniflare({
  ...options,
  scriptPath: resolve(process.env.PROBE_BUNDLE),
  hyperdrives: { NEROXA_PROMISSAO_DB: url },
});
try {
  const res = await probe.dispatchFetch("https://master.neroxa.ia.br/runtime-probe");
  assert.equal(res.status, 200);
  const receipt = await res.json();
  assert.deepEqual(receipt, {
    bindingIsolation: true,
    missingBindingDenied: true,
    operatorScope: true,
    driverReceipt: true,
  });
  console.log("WORKER_BINDING_SCOPE_AND_DRIVER_PASS");
} finally {
  await probe.dispose();
}
