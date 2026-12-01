"""Build two deliberately unusable local Orders bundles. Never deploy or upload."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

GATEWAY = Path(__file__).resolve().parent
archive, tools = (Path(x).resolve() for x in sys.argv[1:3])
commercial_targets = sys.argv[3:] == ["--commercial-targets"]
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
for surface in ("checkout", "webhook"):
    root = tools / ("orders-" + surface + "-closed")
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
        print(surface.upper() + "_CLOSED_BUNDLE_SHA256=" + hashlib.sha256(bundle.read_bytes()).hexdigest(), flush=True)
    print(surface.upper() + "_CLOSED_ENTRY=PASS; BUNDLE_DRY_RUN=PASS", flush=True)
print("ORDERS_CLOSED_COMPOSITION=PASS; DEPLOY=NO; ADMISSION=CLOSED", flush=True)
if commercial_targets:
    print("ORDERS_COMMERCIAL_TARGET_DRY_RUN=PASS; DEPLOY=NO; ADMISSION=CLOSED", flush=True)
