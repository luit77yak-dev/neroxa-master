"""Private operator-only upload; never deploy, never write permits, never log secrets."""
import getpass
import hashlib
import json
from pathlib import Path
import re
import secrets
import sys
import urllib.error
import urllib.request
import warnings

ROOT = Path(__file__).resolve().parent
ACCOUNT = "8c26d033e8893cf22a84d11c629d9b42"
BASE = "https://api.cloudflare.com/client/v4/accounts/" + ACCOUNT
D1 = "d617b518-eb23-47b0-bcf2-9c60665cf44f"
MP_SHA = "2c8f149fbf07cee67a7ad741d90dab7af5119e711eea2153c0f91f98f02dac7f"
EXPECTED = {
    "checkout": {
        "sha": "23cdea14b315b33736ec4b61026cc16583ce2b0cad01e30087d2fcead08e37a9",
        "artifact": "2933fed79d50faea66a7af10cfa807c6ea7442a76c44499b2bf662cae493c3f3",
        "baseline": "637111ec-28c8-452a-bc76-44677828cc66",
        "hd": "b904abbbf202419c936160f0050c076e",
    },
    "webhook": {
        "sha": "6e10e3984a2e070ddef48548f6b85ce75a1bf6cf6d966a90a9605999dd8bed5d",
        "artifact": "5649d5be90d7ded9fb2812f6a64e575e5b912dcc4d0d97db4641bd15bd0a7e34",
        "baseline": "261a3abb-5c05-4d99-875b-44c5ca5e5b79",
        "hd": "3e30ce5b98ab4ade85edd955aed9de9e",
    },
}
UUID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")


def require(ok, label):
    if not ok:
        raise RuntimeError(label)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def target(surface):
    return "/workers/scripts/neroxa-orders-" + surface + "-commercial"


def check_files():
    result = {}
    for surface, expected in EXPECTED.items():
        code = (ROOT / (surface + ".mjs")).read_bytes()
        require(digest(code) == expected["sha"], surface.upper() + "_HASH_MISMATCH")
        result[surface] = code
        print(surface.upper() + "_REVIEWED_BUNDLE=PASS", flush=True)
    return result


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


OPENER = urllib.request.build_opener(NoRedirect())


def request(token, path, body=None, content_type=None):
    headers = {"Authorization": "Bearer " + token, "Accept": "application/json"}
    if body is not None:
        require(path in {target(s) + "/versions" for s in EXPECTED}, "WRITE_PATH_DENIED")
        headers["Content-Type"] = content_type
    try:
        req = urllib.request.Request(
            BASE + path, data=body, headers=headers, method="GET" if body is None else "POST"
        )
        with OPENER.open(req, timeout=60) as response:
            data = response.read(8 * 1024 * 1024 + 1)
        require(len(data) <= 8 * 1024 * 1024, "RESPONSE_SIZE")
        result = json.loads(data)
        require(result["success"] is True, "CF_API_DENIED")
        return result["result"]
    except urllib.error.HTTPError as error:
        raise RuntimeError("CF_HTTP_" + str(error.code)) from None
    except Exception:
        raise RuntimeError("CF_REQUEST_FAILED") from None


def baseline(token, surface):
    path = target(surface)
    exp = EXPECTED[surface]
    active = request(token, path + "/deployments")["deployments"][0]["versions"]
    require(active == [{"version_id": exp["baseline"], "percentage": 100}], "ACTIVE_VERSION_CHANGED")
    sub = request(token, path + "/subdomain")
    require(sub["enabled"] is False and sub["previews_enabled"] is False, "PREVIEW_OR_SUBDOMAIN_ENABLED")
    require(request(token, path + "/schedules")["schedules"] == [], "CRON_CHANGED")


def bindings(surface, mp, cf, hook):
    values = [
        {"type": "hyperdrive", "name": "ORDERS_" + surface.upper() + "_HYPERDRIVE", "id": EXPECTED[surface]["hd"]},
        {"type": "d1", "name": "RUNTIME_ADMISSIONS", "id": D1},
        {"type": "version_metadata", "name": "WORKER_VERSION"},
        {"type": "secret_text", "name": "ORDERS_LIVE_ACCESS_TOKEN", "text": mp},
        {"type": "secret_text", "name": "ORDERS_CF_READ_TOKEN", "text": cf},
    ]
    if surface == "webhook":
        values.append({"type": "secret_text", "name": "ORDERS_LIVE_WEBHOOK_SECRET", "text": hook})
    return values


def multipart(surface, code, mp, cf, hook):
    filename = "orders-live-entry.mjs"
    metadata = {
        "main_module": filename,
        "compatibility_date": "2025-10-01",
        "compatibility_flags": ["nodejs_compat"],
        "bindings": bindings(surface, mp, cf, hook),
    }
    boundary = "neroxa-" + secrets.token_hex(24)
    def part(name, value, mime, filename=None):
        header = '--' + boundary + '\r\nContent-Disposition: form-data; name="' + name + '"'
        if filename is not None:
            header += '; filename="' + filename + '"'
        return (header + "\r\nContent-Type: " + mime + "\r\n\r\n").encode() + value + b"\r\n"
    body = (
        part("metadata", json.dumps(metadata).encode(), "application/json")
        + part(filename, code, "application/javascript+module", filename)
        + ("--" + boundary + "--\r\n").encode()
    )
    return body, "multipart/form-data; boundary=" + boundary


def verify_uploaded(token, surface, version):
    path = target(surface)
    detail = request(token, path + "/versions/" + version)
    require(detail["id"] == version, "VERSION_ID_MISMATCH")
    expected = sorted((x["type"], x["name"], x.get("id", "")) for x in bindings(surface, "", "", ""))
    actual = sorted((x["type"], x["name"], x.get("id") or "") for x in detail["resources"]["bindings"])
    require(actual == expected, "BINDINGS_MISMATCH")
    runtime = detail["resources"]["script_runtime"]
    require(runtime["compatibility_date"][:10] == "2025-10-01", "COMPATIBILITY_DATE")
    require(sorted(runtime["compatibility_flags"]) == ["nodejs_compat"], "COMPATIBILITY_FLAGS")
    etag = detail["resources"]["script"]["etag"]
    require(re.fullmatch(r"[a-f0-9]{64}", etag), "REMOTE_ETAG_MISSING")
    baseline(token, surface)
    print(surface.upper() + "_STAGED_BINDINGS=PASS; VERSION=" + version + "; REMOTE_ETAG=" + etag, flush=True)
    print(surface.upper() + "_ORIGINAL_TRAFFIC=PASS", flush=True)


def main():
    code = check_files()
    if sys.argv[1:] == ["--check"]:
        print("PACKAGE_CHECK=PASS; UPLOAD=NO")
        return
    require(sys.argv[1:] == ["--upload-reviewed"], "USE_CHECK_OR_UPLOAD_REVIEWED")
    warnings.simplefilter("error", getpass.GetPassWarning)
    # Approval and exact package review must precede this explicit operator action.
    print("Upload two non-active versions only. No deployment or permit.")
    require(input("Type UPLOAD_PRIVATE_ORDERS_V1: ") == "UPLOAD_PRIVATE_ORDERS_V1", "OPERATOR_ABORT")
    mp = getpass.getpass("Mercado Pago production access token: ")
    require(mp.startswith("APP_USR-") and digest(mp.encode()) == MP_SHA, "MP_SHA_MISMATCH")
    cf = getpass.getpass("Cloudflare READ token: ")
    hook = getpass.getpass("Mercado Pago webhook signing secret: ")
    require(20 <= len(cf) <= 512 and 16 <= len(hook) <= 512 and hook == hook.strip(), "SECRET_FORMAT")
    edit = getpass.getpass("Temporary Cloudflare Workers Scripts Edit token: ")
    require(len(edit) >= 20 and edit != cf, "EDIT_TOKEN_REQUIRED")
    for surface, exp in EXPECTED.items():
        baseline(edit, surface)
        require(request(cf, target(surface) + "/versions/" + exp["baseline"])["id"] == exp["baseline"], "READ_TOKEN_VERSION")
        h = request(cf, "/hyperdrive/configs/" + exp["hd"])
        require(h["id"] == exp["hd"] and h["origin"]["user"] == "neroxa_commercial_orders_" + surface, "READ_TOKEN_HYPERDRIVE")
    print("BOTH_BASELINES_AND_CREDENTIALS=PASS", flush=True)
    for surface in EXPECTED:
        baseline(edit, surface)
        body, mime = multipart(surface, code[surface], mp, cf, hook)
        print(surface.upper() + "_UPLOAD_START; NO_RETRY", flush=True)
        result = request(edit, target(surface) + "/versions", body, mime)
        version = result["id"]
        require(UUID.fullmatch(version), "UPLOAD_VERSION_ID")
        print(surface.upper() + "_UPLOAD_VERSION=" + version, flush=True)
        verify_uploaded(cf, surface, version)
    for surface in EXPECTED:
        baseline(edit, surface)
    print("ORDERS_PRIVATE_STAGING=PASS; ACTIVE_VERSIONS_UNCHANGED=YES; ADMISSION=NONE; PAYMENT=NO")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("HOLD_RECONCILE; DO_NOT_RETRY")
        sys.exit(1)
    except Exception as error:
        # Never print an arbitrary exception, request body, API response or credential.
        label = str(error) if isinstance(error, RuntimeError) and re.fullmatch(r"[A-Z0-9_]+", str(error)) else type(error).__name__
        print("HOLD_RECONCILE; ERROR=" + label + "; DO_NOT_RETRY")
        sys.exit(1)
