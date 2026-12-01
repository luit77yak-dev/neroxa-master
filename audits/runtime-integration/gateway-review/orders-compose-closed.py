"""Build two deliberately unusable local Orders bundles. Never deploy or upload."""
import base64
import hashlib
import json
import os
import re
from pathlib import Path
import shutil
import subprocess
import sys

GATEWAY = Path(__file__).resolve().parent
archive, tools = (Path(x).resolve() for x in sys.argv[1:3])
private_candidate = sys.argv[3:] == ["--private-candidate"]
commercial_targets = private_candidate or sys.argv[3:] == ["--commercial-targets"]
if sys.argv[3:] and not commercial_targets:
    raise RuntimeError("UNKNOWN_MODE")
if os.environ.get("CI") != "true":
    raise RuntimeError("CI_ONLY")
if any(k.startswith(("CF_", "CLOUDFLARE_", "SUPABASE_")) or "TOKEN" in k or "SECRET" in k or "PASSWORD" in k for k in os.environ):
    raise RuntimeError("CREDENTIAL_ENV_DENIED")
manifest = {
    line.split("  ", 1)[1]: line.split("  ", 1)[0]
    for line in (GATEWAY.parent / "SHA256SUMS.txt").read_text().splitlines()
}
modules = (
    "orders-live-entry.mjs",
    "orders-live-http-review.mjs",
    "orders-live-page.mjs",
    "orders-live-binding-review.mjs",
    "orders-live-transaction-review.mjs",
    "orders-live-review.mjs",
    "orders-live-checkout-review.mjs",
    "orders-live-webhook-review.mjs",
)
def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":")).encode()


def unb64(value):
    assert re.fullmatch(r"[A-Za-z0-9_-]+", value)
    raw = base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))
    assert base64.urlsafe_b64encode(raw).decode().rstrip("=") == value
    return raw


if private_candidate:
    pins = json.loads((GATEWAY / "orders-private-pins.json").read_text())
    assert pins["merchantId"] == "1590940497" and pins["applicationId"] == "5447624713559017"
    assert re.fullmatch(r"[a-f0-9]{64}", pins["credentialSha256"])
    public_key = unb64(pins["admission"]["publicKey"])
    assert len(public_key) == 32 and hashlib.sha256(public_key).hexdigest() == pins["admission"]["keyId"]
    assert pins["access"]["issuer"] == "https://nameless-fog-67d3.cloudflareaccess.com"
    assert pins["access"]["audience"] == "c96362b76b867f5de2fade958525a42a82341fbbb7de84b7382a064c2989078c"
    assert pins["accessSubject"] == "287ac347-0f8f-52dc-8538-08b826d3fbc9"
    keys = pins["access"]["keys"]
    assert len(keys) == 2 and len({k["kid"] for k in keys}) == 2
    for k in keys:
        assert set(k) == {"kid", "kty", "n", "e"}
        assert k["kty"] == "RSA" and len(unb64(k["n"])) == 256 and k["e"] == "AQAB"
        assert re.fullmatch(r"[a-f0-9]{64}", k["kid"])
    print("PRIVATE_PUBLIC_PINS=PASS", flush=True)

for surface in ("checkout", "webhook"):
    root = tools / ("orders-" + surface + ("-private-candidate" if private_candidate else "-closed"))
    root.mkdir()
    for name in modules:
        shutil.copyfile(GATEWAY / name, root / name)
    for name in ("access.mjs", "version-admission.mjs"):
        content = (archive / name).read_bytes()
        if hashlib.sha256(content).hexdigest() != manifest["worker/" + name]:
            raise RuntimeError("ARCHIVE_HASH_MISMATCH")
        (root / name).write_bytes(content)
    config = {
        "project": "iefaoaqzltvpfabyeelj", "mode": "CLOSED",
        "surface": surface, "host": "unconfigured.invalid",
        "artifactId": "NOT_CONFIGURED", "script": "NOT_CONFIGURED",
        "admission": {"publicKey": "NOT_CONFIGURED", "keyId": "NOT_CONFIGURED"},
        "access": {"issuer": "", "audience": "", "keys": []},
    }
    (root / "orders-live-config.json").write_text(json.dumps(config))
    wrangler = {
        "name": "neroxa-orders-" + surface + "-closed-build-only",
        "main": "orders-live-entry.mjs",
        "compatibility_date": "2025-10-01",
        "compatibility_flags": ["nodejs_compat"],
        "workers_dev": False, "preview_urls": False, "routes": [],
        "triggers": {"crons": []},
    }
    if commercial_targets:
        # CLOSED remains immutable in the embedded config; no real host,
        # merchant, signing key, permit, token, or enabled URL is supplied.
        target = "neroxa-orders-" + surface + "-commercial"
        hyperdrive_id = {
            "checkout": "b904abbbf202419c936160f0050c076e",
            "webhook": "3e30ce5b98ab4ade85edd955aed9de9e",
        }[surface]
        config.update(script=target, hyperdriveId=hyperdrive_id,
                      caCertificateId="96ff031a-1517-4d18-85ac-893ed17494dd")
        (root / "orders-live-config.json").write_text(json.dumps(config))
        wrangler.update(
            name=target, account_id="8c26d033e8893cf22a84d11c629d9b42",
            hyperdrive=[{"binding": "ORDERS_" + surface.upper() + "_HYPERDRIVE", "id": hyperdrive_id}],
            d1_databases=[{"binding": "RUNTIME_ADMISSIONS", "database_name": "neroxa-v1-commercial-runtime-admissions",
                           "database_id": "d617b518-eb23-47b0-bcf2-9c60665cf44f"}],
            version_metadata={"binding": "WORKER_VERSION"},
        )
        assert config["mode"] == "CLOSED" and config["artifactId"] == "NOT_CONFIGURED"
        assert wrangler["workers_dev"] is False and wrangler["preview_urls"] is False
        assert not wrangler["routes"] and not wrangler["triggers"]["crons"]
        print(surface.upper() + "_COMMERCIAL_TARGET_CONFIG=CLOSED", flush=True)
    if private_candidate:
        config.update(
            mode="PRODUCTION", host=surface + ".neroxa.ia.br",
            merchantId=pins["merchantId"], applicationId=pins["applicationId"],
            credentialSha256=pins["credentialSha256"], admission=pins["admission"],
            accessSubject=pins["accessSubject"] if surface == "checkout" else "",
            access=pins["access"] if surface == "checkout" else {"issuer": "", "audience": "", "keys": []},
        )
        # Same source/config identity algorithm as the previously reviewed sandbox composer.
        h = hashlib.sha256(canonical({"runtime": config, "wrangler": wrangler}))
        for source_file in sorted(root.glob("*.mjs")):
            h.update(canonical([source_file.name, hashlib.sha256(source_file.read_bytes()).hexdigest()]))
        config["artifactId"] = h.hexdigest()
        (root / "orders-live-config.json").write_bytes(canonical(config))
        print(surface.upper() + "_PRIVATE_ARTIFACT_ID=" + config["artifactId"], flush=True)
    (root / "wrangler.json").write_text(json.dumps(wrangler))
    # Exercise the actual entrypoint under Node, with no binding and a network trap.
    probe = """
import assert from 'node:assert/strict';
import worker from './orders-live-entry.mjs';
globalThis.fetch = () => { throw Error('unexpected network'); };
const poison = new Proxy({}, {get() { throw Error('unexpected binding access'); }});
for (const path of ['/orders/checkout', '/orders/webhook', '/']) {
  for (const method of ['GET','POST']) {
    const response = await worker.fetch(new Request('https://unconfigured.invalid'+path, {method}), poison);
    assert.equal(response.status, 503);
    assert.equal(response.headers.get('cache-control'), 'no-store');
  }
}
"""
    if private_candidate:
        probe = """
import assert from 'node:assert/strict';
import worker from './orders-live-entry.mjs';
import config from './orders-live-config.json' with { type: 'json' };
let reads = 0;
let network = 0;
globalThis.fetch = () => { network++; throw Error('unexpected network'); };
const version = '11111111-1111-4111-8111-111111111111';
const env = {
  WORKER_VERSION: {id: version},
  RUNTIME_ADMISSIONS: {withSession(scope) {
    assert.equal(scope, 'first-primary');
    return {prepare(sql) {
      assert.equal(sql, 'SELECT permit_json FROM runtime_admissions WHERE version_id = ? AND revoked_at IS NULL');
      return {bind(id) {assert.equal(id, version); return {async first() {reads++; return null;}};}};
    }};
  }}
};
const url = 'https://' + config.host + '/orders/' + config.surface;
const method = config.surface === 'checkout' ? 'GET' : 'POST';
const response = await worker.fetch(new Request(url, {method}), env);
assert.equal(response.status, 503);
assert.equal(response.headers.get('cache-control'), 'no-store');
assert.deepEqual(await response.json(), {});
assert.equal(reads, 1);
assert.equal(network, 0);
const foreign = await worker.fetch(new Request('https://example.invalid/orders/' + config.surface, {method}), env);
assert.equal(foreign.status, 503);
assert.equal(reads, 1);
assert.equal(network, 0);
"""
    # Wrangler bundles JSON imports. Node's ESM loader requires the JSON import attribute.
    entry = root / "orders-live-entry.mjs"
    source = entry.read_text()
    entry.write_text(source.replace('from "./orders-live-config.json";', 'from "./orders-live-config.json" with { type: "json" };'))
    try:
        subprocess.run(["node", "--input-type=module", "-e", probe], cwd=root, check=True, timeout=20)
    finally:
        entry.write_text(source)
    output = root / "dry-run"
    subprocess.run(
        [str(tools / "node_modules/.bin/wrangler"), "deploy", "--config",
         str(root / "wrangler.json"), "--dry-run", "--outdir", str(output)],
        cwd=root, check=True, timeout=65,
    )
    bundles = sorted(p for p in output.rglob("*") if p.is_file() and p.suffix in {".js", ".mjs"})
    if not bundles:
        raise RuntimeError("NO_BUNDLE")
    for bundle in bundles:
        label = "_PRIVATE_BUNDLE_SHA256=" if private_candidate else "_CLOSED_BUNDLE_SHA256="
        print(surface.upper() + label + hashlib.sha256(bundle.read_bytes()).hexdigest(), flush=True)
    if private_candidate:
        print(surface.upper() + "_NO_PERMIT_DENIED=PASS; BUNDLE_DRY_RUN=PASS", flush=True)
    else:
        print(surface.upper() + "_CLOSED_ENTRY=PASS; BUNDLE_DRY_RUN=PASS", flush=True)
if private_candidate:
    print("ORDERS_PRIVATE_CANDIDATE_DRY_RUN=PASS; DEPLOY=NO; PERMIT=NONE; PAYMENT=NO", flush=True)
else:
    print("ORDERS_CLOSED_COMPOSITION=PASS; DEPLOY=NO; ADMISSION=CLOSED", flush=True)
    if commercial_targets:
        print("ORDERS_COMMERCIAL_TARGET_DRY_RUN=PASS; DEPLOY=NO; ADMISSION=CLOSED", flush=True)
