#!/usr/bin/env python3
"""Compose the real Nitro output for a CLOSED, local-only Worker dry run."""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path.cwd()
SURFACE = sys.argv[1] if len(sys.argv) == 2 else ""
assert SURFACE in {"master", "food"}
AUDIT = ROOT / "audits/runtime-integration"
SERVER = ROOT / ".output/server"
PUBLIC = ROOT / ".output/public"
assert (SERVER / "index.mjs").is_file() and PUBLIC.is_dir()
TARGET = SERVER / "neroxa-runtime"
assert not TARGET.exists()
TARGET.mkdir()
manifest = {}
for line in (AUDIT / "SHA256SUMS.txt").read_text().splitlines():
    digest, name = line.split("  ", 1)
    assert re.fullmatch(r"[a-f0-9]{64}", digest)
    assert re.fullmatch(r"(admin|worker|review-only)/[a-z0-9.-]+", name)
    assert name not in manifest
    manifest[name] = digest
seen = set()
for line in (AUDIT / "sources.ndjson").read_text().splitlines():
    record = json.loads(line)
    name = record["path"]
    assert name in manifest and name not in seen
    content = record["content"].encode("utf-8")
    assert hashlib.sha256(content).hexdigest() == manifest[name] == record["sha256"]
    seen.add(name)
    # Review-only SQL and historical tests are never copied into the bundle.
    if name.startswith("review-only/") or (name.endswith(".test.mjs") and name != "worker/master-catalog-api.test.mjs"):
        continue
    out = TARGET / name
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(content)
assert seen == set(manifest) and len(seen) == 25
print("RUNTIME_SOURCE_SHA256=PASS_25_OF_25", flush=True)
if SURFACE == "master":
    test_file = TARGET / "worker/master-catalog-api.test.mjs"
    subprocess.run(["node", "--test", str(test_file)], check=True, timeout=60)
    test_file.unlink()
    print("MASTER_DEDICATED_BINDING=PASS", flush=True)
    # Apply only after archive verification. Keep the archived sources immutable.
    finance_api = TARGET / "worker/master-finance-api.mjs"
    finance_source = finance_api.read_text()
    overlays = (
        ("['cancel-billing',{id:uuid}]", "['cancel-billing',{id:uuid}],['issue-orders-payment-link',{id:uuid}]"),
        ("return r.committed===true&&r.id===p.id", "if(op==='issue-orders-payment-link')return r.committed===true&&r.id===p.id&&uuid(r.audit_id)&&uuid(r.organization_id)&&uuid(r.subscription_id)&&typeof r.token==='string'&&/^[a-f0-9]{64}$/.test(r.token)&&typeof r.expires_at==='string'&&Number.isFinite(Date.parse(r.expires_at));return r.committed===true&&r.id===p.id"),
    )
    for before, after in overlays:
        assert finance_source.count(before) == 1, "Finance overlay anchor mismatch"
        finance_source = finance_source.replace(before, after)
    finance_api.write_text(finance_source)
    subprocess.run(["node", "--check", str(finance_api)], check=True, timeout=30)
    print("MASTER_PAYMENT_ISSUE_OVERLAY=PASS_SYNTAX", flush=True)
config = json.loads((TARGET / "worker/private-config.json").read_text())
assert config["host"] == "unconfigured.invalid" and config["deadline"] == 0
assert config["artifactId"] == "NOT_CONFIGURED" and config["role"] == "NOT_CONFIGURED"
assert config["access"]["keys"] == [] and config["admission"]["publicKey"] == "NOT_CONFIGURED"

entry = TARGET / "worker/entry.ts"
source = entry.read_text()
needle = "import { handlePreparedCommercialCheckout } from '../src/server/commercial-checkout.server.ts';"
assert source.count(needle) == 1
if SURFACE == "master":
    # Master cannot invoke the Food checkout implementation.
    replacement = "const handlePreparedCommercialCheckout = () => { throw Error('Food checkout not available on Master'); };"
else:
    checkout = ROOT / "src/server/commercial-checkout.server.ts"
    assert checkout.is_file()
    relative = os.path.relpath(checkout, entry.parent).replace(os.sep, "/")
    replacement = "import { handlePreparedCommercialCheckout } from " + json.dumps(relative) + ";"
entry.write_text(source.replace(needle, replacement))

assets = []
for path in sorted(PUBLIC.rglob("*")):
    if not path.is_file() or path.is_symlink():
        continue
    rel = "/" + path.relative_to(PUBLIC).as_posix()
    if re.fullmatch(r"/(?:[A-Za-z0-9_.-]+/)*[A-Za-z0-9_.-]+", rel) and not any(
        p.startswith(".") for p in rel.split("/") if p
    ) and not rel.startswith("/api/") and not rel.endswith((".map", ".html")) and rel not in {
        "/_headers", "/_redirects"
    }:
        assets.append(rel)
assert assets, "No SSR client assets"
wrapper = """import app from '../index.mjs';
import { createProtectedWorker } from './worker/entry.ts';
export default createProtectedWorker({
  surface: SURFACE,
  assetPaths: ASSET_PATHS,
  ssr: (request, env, ctx) => app.fetch(request, env, ctx)
});
""".replace("SURFACE", json.dumps(SURFACE)).replace("ASSET_PATHS", json.dumps(assets))
(TARGET / "private-entry.ts").write_text(wrapper)

generated = json.loads((SERVER / "wrangler.json").read_text())
flags = generated.get("compatibility_flags", [])
assert isinstance(flags, list) and all(isinstance(x, str) for x in flags)
date = generated.get("compatibility_date")
assert isinstance(date, str) and re.fullmatch(r"\d{4}-\d{2}-\d{2}", date)
closed = {
    "name": "neroxa-" + SURFACE + "-closed-build-only",
    "main": "private-entry.ts",
    "compatibility_date": date,
    "compatibility_flags": sorted(set(flags + ["nodejs_compat"])),
    "workers_dev": False,
    "preview_urls": False,
    "assets": {
        "directory": "../../public",
        "binding": "ASSETS",
        "run_worker_first": True,
        "not_found_handling": "none",
    },
}
(TARGET / "wrangler.json").write_text(json.dumps(closed, indent=2) + "\n")
assert not list(TARGET.rglob("*.sql"))
# No secret or Cloudflare credential is passed. Do not upload any artifact.
env = {k: v for k, v in os.environ.items() if not (
    k.startswith(("CLOUDFLARE_", "CF_", "SUPABASE_", "NEROXA_")) or
    "TOKEN" in k or "SECRET" in k or "PASSWORD" in k
)}
env["CI"] = "true"
env["WRANGLER_SEND_METRICS"] = "false"
with tempfile.TemporaryDirectory(prefix="neroxa-build-tools-") as tmp:
    tools = Path(tmp)
    subprocess.run(
        ["npm", "install", "--prefix", tmp, "--no-audit", "--no-fund",
         "--ignore-scripts", "--save-exact", "pg@8.16.3", "wrangler@4.169.0"],
        check=True, env=env, timeout=300,
    )
    (TARGET / "node_modules").symlink_to(tools / "node_modules", target_is_directory=True)
    try:
        output = tools / "dry-run"
        subprocess.run(
            [str(tools / "node_modules/.bin/wrangler"), "deploy",
             "--config", str(TARGET / "wrangler.json"),
             "--dry-run", "--outdir", str(output)],
            cwd=TARGET, env=env, check=True, timeout=180,
        )
        bundle = [p for p in output.rglob("*") if p.is_file() and p.suffix in {".js", ".mjs"}]
        assert bundle, "Dry run did not produce a Worker bundle"
        for p in sorted(bundle):
            print("BUNDLE_SHA256=" + hashlib.sha256(p.read_bytes()).hexdigest()
                  + " " + p.relative_to(output).as_posix(), flush=True)
        if SURFACE == "master":
            subprocess.run(
                ["python3", str(AUDIT / "gateway-review/orders-compose-closed.py"),
                 str(TARGET / "worker"), str(tools)],
                check=True, env=env, timeout=180,
            )
    finally:
        (TARGET / "node_modules").unlink(missing_ok=True)
print("SURFACE=" + SURFACE, flush=True)
print("REAL_SSR_COMPOSITION=PASS_DRY_RUN", flush=True)
print("SQL_EXECUTED=NO; DEPLOY=NO; ADMISSION=CLOSED", flush=True)
