"""Reviewed, bounded, sandbox-only scheduled probe. No payments or HTTP routes."""
import json
import os
import re
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(os.environ["RUNNER_TEMP"]) / "neroxa-orders-probe"
ACCOUNT = "8c26d033e8893cf22a84d11c629d9b42"
NAME = "neroxa-orders-cron-" + os.environ["GITHUB_RUN_ID"] + "-" + os.environ["GITHUB_RUN_ATTEMPT"]
if not re.fullmatch(r"neroxa-orders-cron-[0-9]+-[0-9]+", NAME):
    raise SystemExit("HOLD_INVALID_WORKER_NAME")
BASE = f"https://api.cloudflare.com/client/v4/accounts/{ACCOUNT}/workers"
SCRIPT = f"/scripts/{NAME}"
TOKEN = os.environ.get("CLOUDFLARE_API_TOKEN", "")
CHECKS = ("identity", "database", "tls", "target", "service_only", "role_limit", "read_only")


def api(method, path, body=None):
    data = None if body is None else json.dumps(body).encode()
    request = urllib.request.Request(BASE + path, data=data, method=method,
        headers={"Authorization": "Bearer " + TOKEN, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=15) as response:
            result = json.load(response)
    except urllib.error.HTTPError as exc:
        try:
            payload = json.load(exc)
            codes = [str(x.get("code")) for x in payload.get("errors", [])
                     if isinstance(x.get("code"), int)]
        except Exception:
            codes = []
        raise RuntimeError(f"API_HTTP_{exc.code}_CODES_" + ",".join(codes)) from None
    if result.get("success") is not True:
        raise RuntimeError("API_UNSUCCESSFUL")
    return result.get("result")


def exists():
    scripts = api("GET", "/scripts")
    if not isinstance(scripts, list):
        raise RuntimeError("SCRIPT_LIST_INVALID")
    return any(x.get("id") == NAME for x in scripts)


def safe_diagnostics(path):
    s = path.read_text(errors="replace") if path.exists() else ""
    codes = sorted(set(re.findall(r"\bcode:\s*(\d{3,6})\b", s, re.I)))
    print("CLOUDFLARE_ERROR_CODES=" + (",".join(codes) or "NONE"), flush=True)
    for tag, pattern in {
        "PERMISSION": r"authentication error|unauthorized|403 Forbidden|permission denied",
        "NETWORK": r"ENOTFOUND|ECONNRESET|ETIMEDOUT|fetch failed|ECONNREFUSED",
        "CONFIG": r"invalid binding|invalid compatibility|configuration error",
        "CPU_LIMIT": r"exceededCpu|exceeded cpu|cpu time limit",
    }.items():
        print(f"{tag}_SUSPECTED=" + ("YES" if re.search(pattern, s, re.I) else "NO"), flush=True)


def cleanup():
    owned = ROOT / "owned"
    if not owned.exists():
        print("TEMPORARY_WORKER_CREATION_NOT_STARTED=YES", flush=True)
        return
    if owned.read_text() != NAME:
        raise RuntimeError("CLEANUP_NAME_MISMATCH")
    if exists():
        try:
            api("PUT", SCRIPT + "/schedules", [])
            print("CRON_REMOVED=YES", flush=True)
        except RuntimeError:
            print("CRON_REMOVE_FAILED_WILL_DELETE_WORKER", flush=True)
        api("DELETE", SCRIPT)
    if exists():
        raise RuntimeError("WORKER_STILL_PRESENT")
    print("TEMPORARY_WORKER_ABSENT=YES", flush=True)
    owned.unlink()


def receipt_events(path, start, end):
    # Wrangler --format json prints individual objects (possibly pretty-printed).
    if not path.exists():
        return
    raw = path.read_text(errors="replace")
    decoder = json.JSONDecoder()
    for line in re.finditer(r"(?m)^\{", raw):
        try:
            event, _ = decoder.raw_decode(raw[line.start():])
        except ValueError:
            continue
        if not isinstance(event, dict) or "logs" not in event:
            continue
        if event.get("scriptName") not in (None, NAME):
            continue
        for log in event.get("logs") or []:
            messages = log.get("message", [])
            if not isinstance(messages, list):
                continue
            for message in messages:
                if not isinstance(message, str):
                    continue
                try:
                    row = json.loads(message)
                except ValueError:
                    continue
                if not isinstance(row, dict):
                    continue
                stamp = row.get("scheduledTime")
                if (row.get("schema") == "NEROXA_ORDERS_CRON_V1" and
                    row.get("run") == NAME and isinstance(stamp, int) and
                    start <= stamp < end and row.get("kind") in ("checkout", "webhook") and
                    event.get("outcome") == "ok"):
                    yield row


def run():
    if not TOKEN:
        raise RuntimeError("TOKEN_MISSING")
    cfgpath = ROOT / "wrangler.json"
    config = json.loads(cfgpath.read_text())
    expected = [
        {"binding": "CHECKOUT", "id": "f7281054ecd04324a51a788a12fcd01a"},
        {"binding": "WEBHOOK", "id": "5689662ed5c14b9eb8f9f333a77b6686"},
    ]
    if (config["name"] != NAME or config["account_id"] != ACCOUNT or
        config["hyperdrive"] != expected or config["workers_dev"] is not False or
        config["preview_urls"] is not False or config["routes"] != [] or
        config["triggers"] != {"crons": []}):
        raise RuntimeError("CONFIG_GUARD")
    if exists():
        raise RuntimeError("WORKER_NAME_ALREADY_EXISTS")
    start = int(time.time() * 1000)
    end = start + 20 * 60 * 1000
    config["vars"] = {"PROBE_RUN": NAME, "PROBE_START_MS": str(start),
                      "PROBE_END_MS": str(end)}
    cfgpath.write_text(json.dumps(config))
    (ROOT / "owned").write_text(NAME)
    wrangler = str(ROOT / "node_modules/.bin/wrangler")
    tail = None
    try:
        with (ROOT / "deploy.log").open("w") as log:
            deploy = subprocess.run([wrangler, "deploy", "--config", "wrangler.json"],
                                    cwd=ROOT, stdout=log, stderr=log, timeout=150)
        if deploy.returncode:
            safe_diagnostics(ROOT / "deploy.log")
            raise RuntimeError("CLOSED_DEPLOY_FAILED")
        sub = api("GET", SCRIPT + "/subdomain")
        if sub.get("enabled") is not False or sub.get("previews_enabled") is not False:
            raise RuntimeError("PUBLIC_URL_NOT_CLOSED")
        print("WORKERS_DEV_AND_PREVIEWS=DISABLED", flush=True)
        print("CLOSED_TEMPORARY_WORKER=CREATED", flush=True)
        with (ROOT / "tail.log").open("w") as log:
            tail = subprocess.Popen([wrangler, "tail", NAME, "--format", "json"],
                                    cwd=ROOT, stdout=log, stderr=log, start_new_session=True)
            time.sleep(8)
            if tail.poll() is not None:
                safe_diagnostics(ROOT / "tail.log")
                raise RuntimeError("TAIL_START_FAILED")
            api("PUT", SCRIPT + "/schedules", [{"cron": "* * * * *"}])
            print("CRON_ARMED=YES", flush=True)
            results = {}
            while time.time() * 1000 < end:
                if tail.poll() is not None:
                    safe_diagnostics(ROOT / "tail.log")
                    raise RuntimeError("TAIL_DISCONNECTED")
                for row in receipt_events(ROOT / "tail.log", start, end):
                    kind = row["kind"]
                    if kind not in results:
                        results[kind] = row
                        ok = row.get("result") == "PASS" and row.get("checks") == dict.fromkeys(CHECKS, True)
                        print(f"{kind.upper()}_HYPERDRIVE=" + ("PASS" if ok else "FAIL"), flush=True)
                        if not ok:
                            stage = row.get("stage")
                            print("STAGE=" + (stage if stage in ("BINDING", "CONNECT", "READ_ONLY_IDENTITY") else "CHECKS"), flush=True)
                            for key in CHECKS:
                                print(key.upper()+"="+str(row.get("checks", {}).get(key) is True), flush=True)
                if len(results) == 2:
                    break
                time.sleep(5)
            if len(results) != 2:
                safe_diagnostics(ROOT / "tail.log")
                raise RuntimeError("MISSING_SCHEDULED_RECEIPT")
            if any(r.get("result") != "PASS" or r.get("checks") != dict.fromkeys(CHECKS, True)
                   for r in results.values()):
                raise RuntimeError("SANDBOX_PROBE_FAILED")
            print("SANDBOX_TARGET_TLS_ACL_READ_ONLY=PASS", flush=True)
            print("PAYMENT=NO; BUSINESS_MUTATION=NO", flush=True)
    finally:
        if tail is not None and tail.poll() is None:
            os.killpg(tail.pid, signal.SIGTERM)
            try:
                tail.wait(timeout=8)
            except subprocess.TimeoutExpired:
                os.killpg(tail.pid, signal.SIGKILL)
                tail.wait(timeout=5)
        cleanup()


if __name__ == "__main__":
    try:
        if sys.argv[1:] == ["run"]:
            run()
        elif sys.argv[1:] == ["cleanup"]:
            cleanup()
        else:
            raise RuntimeError("INVALID_MODE")
    except RuntimeError as exc:
        # All emitted RuntimeErrors above use fixed names or numeric API codes.
        print("HOLD_" + str(exc), flush=True)
        sys.exit(1)
    except Exception:
        print("HOLD_UNCLASSIFIED_ORCHESTRATION_ERROR", flush=True)
        sys.exit(1)
