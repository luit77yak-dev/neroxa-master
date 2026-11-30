"""Build two deliberately unusable local Orders bundles. Never deploy or upload."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

GATEWAY = Path(__file__).resolve().parent
archive, tools = (Path(x).resolve() for x in sys.argv[1:])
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
    (root / "wrangler.json").write_text(json.dumps(wrangler))
    # Exercise the actual entrypoint under Node, with no binding and a network trap.
    probe = """
import assert from 'node:assert/strict';
import worker from './orders-live-entry.mjs';
globalThis.fetch = () => { throw Error('unexpected network'); };
const response = await worker.fetch(new Request('https://unconfigured.invalid/orders/checkout', {method:'POST'}), {});
assert.equal(response.status, 503);
assert.equal(response.headers.get('cache-control'), 'no-store');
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
