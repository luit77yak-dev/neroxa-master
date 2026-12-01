#!/usr/bin/env python3
"""One reviewed, explicitly dispatched, closed staging operation. No route or permit creation."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
import urllib.request
import urllib.error
import secrets
import tempfile
from importlib import import_module

renewable = import_module('renewable-overlay')

ACCOUNT = "8c26d033e8893cf22a84d11c629d9b42"
ZONE = "d051c012ba5baa8c7f1f1b1a74b5d2f3"
PROJECT = "iefaoaqzltvpfabyeelj"
ISSUER = "https://nameless-fog-67d3.cloudflareaccess.com"
KEY = "C01yx5vn5bduXGF0jkey4T56SWNQbiFbyggLFCssjWk"
KEY_ID = "33b3a2ba76a2b7c30b8c9aa4ebf5f083459a323221e994a4f6ec2c308ca93b2f"
D1 = "d617b518-eb23-47b0-bcf2-9c60665cf44f"
AUTH_PUBLIC = "sb_publishable_-7jcJhtrCicArfXEq6Z69A_M9qdQQqe"
SURFACES = {
    "master": {
        "host": "master.neroxa.ia.br",
        "access_app_id": "3afe9992-8c38-43eb-a201-433176c35afb",
        "name": "neroxa-v1-commercial-master",
        "old_version": "0c088abd-78fa-40ef-927d-589d3b5cf8f1",
        "role": "neroxa_commercial_master_runtime",
        "audience": "19e507d2cba5f6a43ff1520bfa3eadf4e14c380a00693ae23b3d8cf180af7ce4",
        "hyperdrive": [{"binding": "MASTER_HYPERDRIVE", "id": "710504ff36534eeeb172f89ac6ecb8c5"}],
    },
    "food": {
        "host": "food.neroxa.ia.br",
        "access_app_id": "a06b8a6d-42ba-4994-b60e-2229035519f8",
        "name": "neroxa-v1-commercial-food",
        "old_version": "63405523-6a20-4a9a-a2cd-8ca5120bc1b5",
        "role": "neroxa_commercial_runtime",
        "audience": "4c8ef0a92f18b6ad2938a970c1d3d9921a65a80212d8e81e3eca0fc831bbc2ce",
        "hyperdrive": [
            {"binding": "COMMERCIAL_HYPERDRIVE", "id": "e7a8dfc19bfe48ef8c1641a81d855202"},
            {"binding": "ADMIN_HYPERDRIVE", "id": "eb4817d38dc04f22b297807fc7ae3e03"},
        ],
    },
}


# Master-only correction. Do not rebuild or mutate Food.
SURFACES = {"master": SURFACES["master"]}


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":")).encode()


def get_json(url, token=None, body=None):
    headers = {"Accept": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    if body is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, headers=headers, data=canonical(body) if body is not None else None)
    with urllib.request.urlopen(req, timeout=20) as response:
        require(response.geturl() == url, "Unexpected redirect")
        return json.load(response)


def cf(path, body=None):
    result = get_json("https://api.cloudflare.com/client/v4" + path, os.environ["CLOUDFLARE_API_TOKEN"], body)
    require(result.get("success") is True, "Cloudflare API preflight")
    return result["result"]


def public_keys():
    key = base64.urlsafe_b64decode(KEY + "=")
    require(len(key) == 32 and hashlib.sha256(key).hexdigest() == KEY_ID, "Admission fingerprint mismatch")
    source = get_json(ISSUER + "/cdn-cgi/access/certs")
    keys = source.get("keys")
    require(isinstance(keys, list) and 1 <= len(keys) <= 8, "Missing Access JWKS")
    result = []
    for key in keys:
        require(key.get("kty") == "RSA" and key.get("alg", "RS256") == "RS256", "Unexpected Access key algorithm")
        require(isinstance(key.get("kid"), str) and 0 < len(key["kid"]) <= 256, "Invalid Access kid")
        for name in ("n", "e"):
            require(isinstance(key.get(name), str) and re.fullmatch(r"[A-Za-z0-9_-]+", key[name]), "Invalid RSA component")
        n = base64.urlsafe_b64decode(key["n"] + "=" * (-len(key["n"]) % 4))
        require(len(n) >= 256, "Short RSA modulus")
        result.append({name: key[name] for name in ("kty", "kid", "n", "e")})
    require(len({k["kid"] for k in result}) == len(result), "Duplicate Access kid")
    return sorted(result, key=lambda k: k["kid"])


def artifact_preimage(root, target, runtime, wrangler, surface):
    # This ID covers the actual assembled source and assets plus runtime configuration
    # (with the self-referential artifactId field omitted). It is not a final bundle hash.
    digest = hashlib.sha256()
    digest.update(canonical({"surface": surface, "runtime": runtime, "wrangler": wrangler}))
    for path in sorted((root / ".output").rglob("*")):
        if not path.is_file() or path.is_symlink() or "node_modules" in path.relative_to(root / ".output").parts:
            continue
        if path in (target / "worker/private-config.json", target / "wrangler.json"):
            continue
        relative = path.relative_to(root / ".output").as_posix()
        digest.update(canonical([relative, hashlib.sha256(path.read_bytes()).hexdigest()]))
    return digest.hexdigest()


def preflight():
    require(os.environ.get('CLOUDFLARE_API_TOKEN'), 'Missing scoped token')
    zone = cf("/zones/" + ZONE)
    require(zone["name"] == "neroxa.ia.br" and zone["status"] == "active" and zone["account"]["id"] == ACCOUNT, "Zone not active")
    scripts = cf("/accounts/" + ACCOUNT + "/workers/scripts")
    existing = {x["id"] for x in scripts}
    require(all(s["name"] in existing for s in SURFACES.values()), "Expected existing Workers")
    domains = cf("/accounts/" + ACCOUNT + "/workers/domains")
    result = cf("/accounts/" + ACCOUNT + "/d1/database/" + D1 + "/query", {
        "sql": "SELECT count(*) AS active FROM runtime_admissions WHERE version_id = ? AND revoked_at IS NULL AND json_extract(permit_json, '$.payload.deadline') > CAST((julianday('now')-2440587.5)*86400000 AS INTEGER)",
        "params": [SURFACES["master"]["old_version"]],
    })
    require(result[0]["results"][0]["active"] == 0, "Current Master admission still active")
    for s in SURFACES.values():
        worker = "/accounts/" + ACCOUNT + "/workers/scripts/" + s["name"]
        sub = cf(worker + "/subdomain")
        require(sub.get("enabled") is False and sub.get("previews_enabled") is False, "Unexpected Worker exposure")
        require(cf(worker + "/deployments")["deployments"][0]["versions"] == [{"version_id": s["old_version"], "percentage": 100}], "Unexpected active version")
        versions = cf(worker + "/versions")["items"]
        require({v["id"] for v in versions} == {"5384ff46-a32f-41b6-a173-4644bbebf7a7", "a58bfbb2-f3a3-40ee-9ba6-dd6960e04f39", s["old_version"]}, "Unexpected uploaded version; inspect before retry")
        ds = [d for d in domains if d.get("hostname") == s["host"] or d.get("service") == s["name"]]
        require(len(ds) == 1 and ds[0].get("hostname") == s["host"] and ds[0].get("service") == s["name"] and ds[0].get("zone_id") == ZONE and ds[0].get("enabled") is True and ds[0].get("previews_enabled") is False, "Existing domain mismatch")
        require(cf(worker + "/secrets") == [], "Existing secret; do not rotate")
    for name, surface in SURFACES.items():
        path = "/accounts/" + ACCOUNT + "/access/apps/" + surface["access_app_id"]
        app = cf(path)
        require(app.get("id") == surface["access_app_id"], name + ": Access application ID mismatch")
        require(app.get("aud") == surface["audience"], name + ": Access audience mismatch")
        require(app.get("type") == "self_hosted" and app.get("domain") == surface["host"], name + ": Access application type or host mismatch")
        require(app.get("session_duration") == "15m" and app.get("same_site_cookie_attribute") == "lax" and app.get("http_only_cookie_attribute") is True, name + ": Access session/cookie mismatch")
        destinations = app.get("destinations")
        require(isinstance(destinations, list) and len(destinations) == 1, name + ": Access destination count mismatch")
        dest = destinations[0]
        require(dest.get("type") == "public" and dest.get("uri") == surface["host"] and not dest.get("overrides"), name + ": Access destination or overrides mismatch")
        policies = cf(path + "/policies")
        require(isinstance(policies, list) and len(policies) == 1, name + ": Access policy count mismatch")
        policy = policies[0]
        include = policy.get("include", [])
        require(policy.get("decision") == "allow" and policy.get("session_duration") == "15m" and not policy.get("exclude") and not policy.get("require"), name + ": Access policy mismatch")
        require(len(include) == 1 and set(include[0]) == {"email"} and set(include[0]["email"]) == {"email"}, name + ": Access identity rule mismatch")
        email = include[0]["email"]["email"]
        require(isinstance(email, str) and hashlib.sha256(email.encode()).hexdigest() == "52dec8b86af8abc724665af0bad53621ba3fac39d871ed1cf5949ce7fdd22215", name + ": Access identity mismatch")
        print("ACCESS_APP_" + name.upper() + "=PASS", flush=True)
    keys = public_keys()
    print("ACCESS_JWKS_AND_ADMISSION_FINGERPRINT=PASS", flush=True)
    return keys


def preflight_after_upload(worker, s):
    result = cf("/accounts/" + ACCOUNT + "/d1/database/" + D1 + "/query", {
        "sql": "SELECT count(*) AS active FROM runtime_admissions WHERE version_id = ? AND revoked_at IS NULL AND json_extract(permit_json, '$.payload.deadline') > CAST((julianday('now')-2440587.5)*86400000 AS INTEGER)",
        "params": [s["old_version"]],
    })
    require(result[0]["results"][0]["active"] == 0, "Master admission renewed during build; do not deploy")


def main():
    if sys.argv[1:] == ["--preflight"]:
        preflight()
        print("READ_ONLY_PREFLIGHT=PASS", flush=True)
        return
    require(len(sys.argv) == 4 and sys.argv[1] == "--master-auth-fix", "Explicit Master correction required")
    require(os.environ.get("GITHUB_ACTOR") == "dev-luizt5" and os.environ.get("GITHUB_TRIGGERING_ACTOR") == "dev-luizt5", "Reviewer actor required")
    require(os.environ.get("NEROXA_AUTH_TRANSPORT_PROVEN") == "PASS", "Local workerd and actual Auth HTTPS comparison required")
    roots = {"master": Path(sys.argv[2]).resolve()}
    tools = Path(sys.argv[3]).resolve()
    require((tools / "node_modules/.bin/wrangler").is_file(), "Pinned Wrangler missing")
    require(os.environ.get("CLOUDFLARE_API_TOKEN"), "Missing scoped token")
    keys = preflight()
    deadline = 0
    prepared = []
    for surface, root in roots.items():
        s = SURFACES[surface]
        target = root / ".output/server/neroxa-runtime"
        renewable.apply_overlay(target, surface)
        path = target / "worker/private-config.json"
        config = json.loads(path.read_text())
        require(config["host"] == "unconfigured.invalid" and config["deadline"] == 0 and config["admission"]["publicKey"] == "NOT_CONFIGURED", "Original closed config required")
        wpath = target / "wrangler.json"
        w = json.loads(wpath.read_text())
        require(w["workers_dev"] is False and w["preview_urls"] is False and "routes" not in w and "route" not in w and w["assets"]["run_worker_first"] is True, "Closed config mismatch")
        w.update({
            "name": s["name"], "account_id": ACCOUNT,
            "hyperdrive": s["hyperdrive"],
            "d1_databases": [{"binding": "RUNTIME_ADMISSIONS", "database_name": "neroxa-v1-commercial-runtime-admissions", "database_id": D1}],
            "version_metadata": {"binding": "WORKER_VERSION"},
            "vars": {"COMMERCIAL_AUTH_PUBLISHABLE_KEY": AUTH_PUBLIC},
        })
        config.update({
            "host": s["host"], "role": s["role"], "deadline": deadline,
            "access": {"issuer": ISSUER, "audience": s["audience"], "keys": keys},
            "admission": {"publicKey": KEY, "keyId": KEY_ID},
        })
        config.pop("artifactId")
        artifact = artifact_preimage(root, target, config, w, surface)
        config["artifactId"] = artifact
        path.write_text(json.dumps(config, indent=2) + "\n")
        wpath.write_text(json.dumps(w, indent=2) + "\n")
        (target / "node_modules").symlink_to(tools / "node_modules", target_is_directory=True)
        prepared.append((surface, target, s, artifact))
    uploaded = []
    for surface, target, s, artifact in prepared:
        worker = "/accounts/" + ACCOUNT + "/workers/scripts/" + s["name"]
        message = "NEROXA master auth transport closed " + artifact
        args = [str(tools / "node_modules/.bin/wrangler"), "versions", "upload", "--config", str(target / "wrangler.json"), "--message", message]
        # The buyer API previously lacked its required quota HMAC secret.
        # Generate exactly once, inside the runner, never print or commit it.
        with tempfile.TemporaryDirectory(prefix="neroxa-quota-") as tmp:
            if surface == "food":
                require(cf(worker + "/secrets") == [], "Existing quota secret; stop rather than rotate")
                secret = Path(tmp) / "secrets.json"
                secret.write_text(json.dumps({"COMMERCIAL_QUOTA_SECRET": secrets.token_urlsafe(48)}))
                secret.chmod(0o600)
                args += ["--secrets-file", str(secret)]
            subprocess.run(args, cwd=target, check=True, timeout=180)
        sub = cf(worker + "/subdomain")
        require(sub.get("enabled") is False and sub.get("previews_enabled") is False, "Unexpected Worker exposure")
        versions = cf(worker + "/versions")["items"]
        found = [v for v in versions if v.get("annotations", {}).get("workers/message") == message]
        require(len(found) == 1 and found[0]["id"] != s["old_version"], "Cannot identify uploaded version")
        version = found[0]["id"]
        require(re.fullmatch(r"[a-f0-9-]{36}", version), "Unexpected version ID")
        require(cf(worker + "/deployments")["deployments"][0]["versions"] == [{"version_id": s["old_version"], "percentage": 100}], "Upload unexpectedly changed deployment")
        uploaded.append((surface, s, artifact, version))
        print("RENEWABLE_UPLOAD_RECEIPT=" + json.dumps({"surface": surface, "worker": s["name"], "host": s["host"], "artifactId": artifact, "version": version, "keyId": KEY_ID, "maximum_window_ms": 900000}, separators=(",", ":")), flush=True)
    # Both uploads must succeed before either deployment changes. Only the
    # new unsigned versions are deployed, preserving the existing custom domains.
    for surface, s, artifact, version in uploaded:
        worker = "/accounts/" + ACCOUNT + "/workers/scripts/" + s["name"]
        preflight_after_upload(worker, s)
        require(cf(worker + "/deployments")["deployments"][0]["versions"] == [{"version_id": s["old_version"], "percentage": 100}], "Deployment changed concurrently")
        cf(worker + "/deployments", {"strategy": "percentage", "versions": [{"version_id": version, "percentage": 100}], "annotations": {"workers/message": "NEROXA renewable private closed " + artifact}})
        require(cf(worker + "/deployments")["deployments"][0]["versions"] == [{"version_id": version, "percentage": 100}], "Deployment verification failed")
        sub = cf(worker + "/subdomain")
        require(sub.get("enabled") is False and sub.get("previews_enabled") is False, "Unexpected Worker exposure")
        domains = cf("/accounts/" + ACCOUNT + "/workers/domains")
        ds = [x for x in domains if x.get("service") == s["name"] or x.get("hostname") == s["host"]]
        require(len(ds) == 1 and ds[0].get("hostname") == s["host"] and ds[0].get("service") == s["name"] and ds[0].get("enabled") is True and ds[0].get("previews_enabled") is False, "Domain changed")
        if surface == "food":
            require(any(x.get("name") == "COMMERCIAL_QUOTA_SECRET" and x.get("type") == "secret_text" for x in cf(worker + "/secrets")), "Missing Food quota secret")
        print("RENEWABLE_STAGE_RECEIPT=" + json.dumps({"surface": surface, "worker": s["name"], "host": s["host"], "artifactId": artifact, "version": version, "keyId": KEY_ID, "maximum_window_ms": 900000}, separators=(",", ":")), flush=True)
    print("MASTER_AUTH_FIX_STAGE=PASS; FOOD_UNCHANGED; DOMAINS=PRESERVED; SIGNED_PERMITS=NONE; COMMERCIAL_GO=NO_GO", flush=True)


if __name__ == "__main__":
    main()
