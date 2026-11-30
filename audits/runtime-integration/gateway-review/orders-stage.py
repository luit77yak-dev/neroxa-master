"""Replace only the two pinned closed Orders sandbox versions. No new secret, permit or public URL."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import urllib.request

ROOT = Path(__file__).resolve().parents[3]
AUDIT = ROOT / "audits/runtime-integration"
GATEWAY = AUDIT / "gateway-review"
ACCOUNT = "8c26d033e8893cf22a84d11c629d9b42"
ISSUER = "https://nameless-fog-67d3.cloudflareaccess.com"
KEY = "C01yx5vn5bduXGF0jkey4T56SWNQbiFbyggLFCssjWk"
KEY_ID = "33b3a2ba76a2b7c30b8c9aa4ebf5f083459a323221e994a4f6ec2c308ca93b2f"
D1 = "d617b518-eb23-47b0-bcf2-9c60665cf44f"
APP = "31433a2b-6e48-4f54-b55e-9a20f0b807e7"
AUDIENCE = "c2fd0d0b417ee9d94f243a97fb76c51afc98077f3b5c543fd68b154b0f7a354c"
SUBJECT = "287ac347-0f8f-52dc-8538-08b826d3fbc9"
HD = {"checkout": "f7281054ecd04324a51a788a12fcd01a", "webhook": "5689662ed5c14b9eb8f9f333a77b6686"}
BASELINE = {"checkout": "03a249b2-cc5b-4ce5-82a7-747b5b1c3cea", "webhook": "ef73b1d3-964d-495a-b691-c398b9f72b86"}
EXPECTED_SECRET_NAMES = {"checkout": {"ORDERS_TEST_ACCESS_TOKEN"}, "webhook": {"ORDERS_TEST_ACCESS_TOKEN", "ORDERS_TEST_WEBHOOK_SECRET"}}
TOKEN = os.environ.get("CLOUDFLARE_API_TOKEN", "")


def require(ok, label):
    if not ok:
        raise RuntimeError(label)


def name(surface):
    return "neroxa-orders-" + surface + "-sandbox"


def host(surface):
    return name(surface) + ".luit77yak.workers.dev"


def digest(b):
    return hashlib.sha256(b).hexdigest()


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":")).encode()


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def get(url, token=None):
    headers = {"Accept": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    request = urllib.request.Request(url, headers=headers)
    with urllib.request.build_opener(NoRedirect()).open(request, timeout=20) as response:
        require(response.geturl() == url, "REDIRECT_DENIED")
        return json.load(response)


def cf(path):
    value = get("https://api.cloudflare.com/client/v4/accounts/" + ACCOUNT + path, TOKEN)
    require(value.get("success") is True, "CF_READ_FAILED")
    return value["result"]


def access_keys():
    records = get(ISSUER + "/cdn-cgi/access/certs")["keys"]
    require(isinstance(records, list) and 1 <= len(records) <= 8, "ACCESS_KEYS")
    keys = []
    for k in records:
        require(k.get("kty") == "RSA" and k.get("alg", "RS256") == "RS256", "ACCESS_KEY_TYPE")
        require(all(isinstance(k.get(n), str) and k[n] for n in ("kid", "n", "e")), "ACCESS_KEY_FIELDS")
        require(all(re.fullmatch(r"[A-Za-z0-9_-]+", k[n]) for n in ("n", "e")), "ACCESS_KEY_ENCODING")
        require(len(base64.urlsafe_b64decode(k["n"] + "=" * (-len(k["n"]) % 4))) >= 256, "ACCESS_KEY_SIZE")
        keys.append({n: k[n] for n in ("kty", "kid", "n", "e")})
    require(len({k["kid"] for k in keys}) == len(keys), "ACCESS_DUPLICATE_KEY")
    return sorted(keys, key=lambda k: k["kid"])


def preflight():
    require(TOKEN, "TOKEN_MISSING")
    require(os.environ.get("GITHUB_ACTOR") == "dev-luizt5" and os.environ.get("GITHUB_TRIGGERING_ACTOR") == "dev-luizt5", "REVIEWER_REQUIRED")
    scripts = cf("/workers/scripts")
    require({x["id"] for x in scripts if x["id"] in {name(s) for s in HD}} == {name(s) for s in HD}, "EXACT_SANDBOX_WORKERS_REQUIRED")
    for surface in HD:
        script = "/workers/scripts/" + name(surface)
        closed = cf(script + "/subdomain")
        require(closed.get("enabled") is False and closed.get("previews_enabled") is False, "SANDBOX_URL_NOT_CLOSED")
        versions = cf(script + "/deployments")["deployments"][0]["versions"]
        require(versions == [{"version_id": BASELINE[surface], "percentage": 100}], "BASELINE_CHANGED_INSPECT_NO_RETRY")
        require({x["name"] for x in cf(script + "/secrets")} == EXPECTED_SECRET_NAMES[surface], "SECRET_METADATA_CHANGED_INSPECT")
    require(not any(x.get("service") in {name(s) for s in HD} for x in cf("/workers/domains")), "SANDBOX_CUSTOM_DOMAIN_PRESENT")
    require(cf("/workers/subdomain")["subdomain"] == "luit77yak", "SUBDOMAIN_MISMATCH")
    app = cf("/access/apps/" + APP)
    require(app["domain"] == host("checkout") and app["aud"] == AUDIENCE and app["type"] == "self_hosted" and app["session_duration"] == "15m" and app["http_only_cookie_attribute"] is True and app["same_site_cookie_attribute"] == "lax", "ACCESS_APP_MISMATCH")
    policies = cf("/access/apps/" + APP + "/policies")
    require(len(policies) == 1, "ACCESS_POLICY_COUNT")
    p = policies[0]
    require(p["decision"] == "allow" and p["session_duration"] == "15m" and not p.get("exclude") and not p.get("require") and len(p["include"]) == 1 and set(p["include"][0]) == {"email"}, "ACCESS_POLICY_MISMATCH")
    require(digest(p["include"][0]["email"]["email"].encode()) == "52dec8b86af8abc724665af0bad53621ba3fac39d871ed1cf5949ce7fdd22215", "ACCESS_OPERATOR_MISMATCH")
    print("ISOLATED_CLOSED_STAGE_PREFLIGHT=PASS", flush=True)


def verified_sources():
    manifest = {}
    for line in (AUDIT / "SHA256SUMS.txt").read_text().splitlines():
        d, p = line.split("  ", 1)
        require(p not in manifest and re.fullmatch(r"[a-f0-9]{64}", d), "ARCHIVE_MANIFEST")
        manifest[p] = d
    sources = {}
    for line in (AUDIT / "sources.ndjson").read_text().splitlines():
        item = json.loads(line)
        p, content = item["path"], item["content"].encode()
        require(p not in sources and digest(content) == manifest.get(p) == item["sha256"], "ARCHIVE_SHA")
        sources[p] = content
    require(set(sources) == set(manifest) and len(sources) == 25, "ARCHIVE_COMPLETE")
    return sources


def prepare(out, tools, keys):
    require(digest(base64.urlsafe_b64decode(KEY + "=")) == KEY_ID, "AUTHORITY_KEY_PIN")
    sources = verified_sources()
    plans = []
    for surface, hd in HD.items():
        root = out / surface
        root.mkdir()
        for file in ("orders.mjs", "orders-worker.mjs", "orders-entry.mjs"):
            shutil.copyfile(GATEWAY / file, root / file)
        for file in ("access.mjs", "version-admission.mjs"):
            (root / file).write_bytes(sources["worker/" + file])
        cfg = {
            "project": "iefaoaqzltvpfabyeelj",
            "target": "ectpwklbhgxysccjhbhe",
            "mode": "TEST", "surface": surface,
            "role": "neroxa_orders_test_" + surface,
            "host": host(surface),
            "billingId": "4bc7c033-9d09-4627-aff7-f7feed2dcc61",
            "merchantId": "3889434290",
            "applicationId": "768717810156371",
            "parentApplicationId": "441409778419861",
            "recoveryIntentId": "9346fc3f-64a8-4e6f-bc17-59f311699b10",
            "recoveryOrderId": "ORDTST01M8PMGRPVWB7PJ1M3MMCDXSXF",
            "credentialSha256": "f4497df17aa13c313c6f31a9adc037021fdcf2cbf7ee4d8c6d8c5d6c21d3682b",
            "accessSubject": SUBJECT if surface == "checkout" else "",
            "access": {"issuer": ISSUER, "audience": AUDIENCE, "keys": keys if surface == "checkout" else []},
            "admission": {"publicKey": KEY, "keyId": KEY_ID},
        }
        wrangler = {
            "name": name(surface), "account_id": ACCOUNT, "main": "orders-entry.mjs",
            "compatibility_date": "2025-10-01", "compatibility_flags": ["nodejs_compat"],
            "workers_dev": False, "preview_urls": False, "routes": [], "triggers": {"crons": []},
            "hyperdrive": [{"binding": "ORDERS_TEST_HYPERDRIVE", "id": hd}],
            "d1_databases": [{"binding": "RUNTIME_ADMISSIONS", "database_name": "neroxa-v1-commercial-runtime-admissions", "database_id": D1}],
            "version_metadata": {"binding": "WORKER_VERSION"},
            "observability": {"enabled": True, "head_sampling_rate": 1, "logs": {"enabled": True, "invocation_logs": False}},
        }
        h = hashlib.sha256(canonical({"runtime": cfg, "wrangler": wrangler}))
        for file in sorted(root.glob("*.mjs")):
            h.update(canonical([file.name, digest(file.read_bytes())]))
        cfg["artifactId"] = h.hexdigest()
        (root / "orders-config.json").write_bytes(canonical(cfg))
        (root / "wrangler.json").write_bytes(canonical(wrangler))
        (root / "node_modules").symlink_to(tools / "node_modules", target_is_directory=True)
        plans.append((surface, root, cfg["artifactId"]))
    return plans


def command(root, tools, args, credential=False):
    env = dict(os.environ)
    if not credential:
        env = {k: v for k, v in env.items() if not ("TOKEN" in k or "SECRET" in k or "PASSWORD" in k or k.startswith(("CF_", "CLOUDFLARE_")))}
    env.update(CI="true", WRANGLER_SEND_METRICS="false")
    result = subprocess.run([str(tools / "node_modules/.bin/wrangler"), "deploy", "--config", "wrangler.json", *args], cwd=root, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180)
    if result.returncode:
        output = result.stdout.decode(errors="replace")
        codes = sorted(set(re.findall(r"\bcode:\s*(\d{3,6})\b", output, re.I)))
        print("WRANGLER_ERROR_CODES=" + (",".join(codes) or "NONE"), flush=True)
        raise RuntimeError("WRANGLER_FAILED")


def main():
    require(len(sys.argv) == 4 and sys.argv[1] == "stage", "EXPLICIT_STAGE_REQUIRED")
    out, tools = Path(sys.argv[2]).resolve(), Path(sys.argv[3]).resolve()
    require(not out.exists(), "LOCAL_OUTPUT_EXISTS")
    preflight()
    out.mkdir(mode=0o700)
    plans = prepare(out, tools, access_keys())
    for surface, root, artifact in plans:
        command(root, tools, ["--dry-run", "--outdir", "dry-run"])
        print(surface.upper() + "_BUNDLE_DRY_RUN=PASS", flush=True)
    # Recheck both exact closed baselines before replacing either version.
    preflight()
    for surface, root, artifact in plans:
        command(root, tools, [], credential=True)
        script = "/workers/scripts/" + name(surface)
        closed = cf(script + "/subdomain")
        require(closed.get("enabled") is False and closed.get("previews_enabled") is False, "PUBLIC_URL_NOT_CLOSED")
        require({x["name"] for x in cf(script + "/secrets")} == EXPECTED_SECRET_NAMES[surface], "SECRET_METADATA_CHANGED_INSPECT")
        versions = cf(script + "/deployments")["deployments"][0]["versions"]
        require(len(versions) == 1 and versions[0]["percentage"] == 100 and versions[0]["version_id"] != BASELINE[surface], "VERSION_UNEXPECTED")
        print(json.dumps({"surface": surface, "host": host(surface), "artifactId": artifact, "closedVersion": versions[0]["version_id"]}), flush=True)
    print("ORDERS_CLOSED_RESTAGE=PASS; SECRET_VALUES_NOT_VERIFIED; PERMITS_CREATED=NO; PUBLIC_ROUTES=NONE; PAYMENT=NO", flush=True)


if __name__ == "__main__":
    try:
        main()
    except RuntimeError as e:
        print("HOLD_" + str(e), flush=True)
        sys.exit(1)
    except Exception as e:
        print("HOLD_" + type(e).__name__, flush=True)
        sys.exit(1)
