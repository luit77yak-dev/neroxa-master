#!/usr/bin/env python3
"""Local workerd Auth comparison with real outbound HTTPS, no DB or real user tokens."""
import hashlib
import json
import os
from pathlib import Path
import secrets
import signal
import subprocess
import sys
import time
import tempfile
from collections import Counter
import urllib.request
import urllib.error

root = Path(sys.argv[1]).resolve()
tools = Path(sys.argv[2]).resolve()
target = root / ".output/server/neroxa-runtime"
cfg = json.loads((target / "wrangler.json").read_text())
assert cfg["workers_dev"] is False and cfg["preview_urls"] is False
assert "routes" not in cfg and "route" not in cfg
source = (target / "worker/composition.mjs").read_text()
# Reconstruct the exact previous source; verify against its reviewed digest.
previous = source.replace("const runtimeFetch=(input,init)=>globalThis.fetch(input,init);\n", "").replace("fetcher=runtimeFetch", "fetcher=fetch").replace("redirect:'manual',cache:'no-store'", "redirect:'error',cache:'no-store'").replace("if(res.status>=300&&res.status<400)throw Error('AUTH_REMOTE_REDIRECT');\n  ", "").replace("if(res.status===401||res.status===403)throw Error('AUTH_REMOTE_DENIED');\n  if(!res.ok)throw Error('AUTH_REMOTE_STATUS');", "if(!res.ok)throw Error('AUTH_REMOTE_DENIED');")
assert hashlib.sha256(previous.encode()).hexdigest() == "1192f354797655a5d7ee6bfe2680cb8a8bd0fff7e53fc746b0fd4589674cc39a"
assert hashlib.sha256(source.encode()).hexdigest() == "f73125d3344a8c8c05afec9984089f232444c2d0a2b82954e9203d1d875589a0"
nonce = secrets.token_hex(32)
files = [target / "worker/composition-baseline.mjs", target / "auth-probe.mjs", target / "auth-probe.json", target / "auth-preview.log"]
assert not any(p.exists() for p in files)
assert not (target / "node_modules").exists()
process = None
# Keep explicit local config outside Nitro's generated .wrangler/deploy tree.
scratch = tempfile.TemporaryDirectory(prefix="neroxa-auth-preview-", dir=os.environ["RUNNER_TEMP"])
config_path = Path(scratch.name) / "wrangler.json"
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None
http = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
statuses = Counter()
def classify_startup():
    log = files[3].read_text(errors="replace").lower() if files[3].exists() else ""
    # Never emit raw logs, preview URLs, headers or credentials.
    patterns = {
        "READY_MESSAGE": "ready on",
        "PREVIEW_SESSION_ERROR": "could not create remote preview session",
        "AUTHENTICATION_ERROR": "authentication error",
        "PERMISSION_10000": "10000",
        "PERMISSION_9109": "9109",
        "BUNDLE_ERROR": "build failed",
        "MODULE_NOT_FOUND": "could not resolve",
        "MEMORY_MAPPING": "mmapaligned",
        "RUNTIME_EXCEPTION": "uncaught",
        "ILLEGAL_INVOCATION": "illegal invocation",
        "STARTUP_VALIDATION": "validation error",
        "ADDRESS_IN_USE": "eaddrinuse",
        "CONFIG_REDIRECT": "redirected configuration",
        "ACCOUNT_SUBDOMAIN": "workers.dev subdomain",
    }
    print("AUTH_PREVIEW_STARTUP="+json.dumps({"process_exit":process.poll() if process else None,"statuses":dict(statuses),"markers":[k for k,v in patterns.items() if v in log]},separators=(",",":")),flush=True)
try:
    files[0].write_text(previous)
    files[1].write_text("""import app from '../index.mjs';
import {authGetUser as baseline} from './worker/composition-baseline.mjs';
import {authGetUser as candidate} from './worker/composition.mjs';
const publicKey='sb_publishable_-7jcJhtrCicArfXEq6Z69A_M9qdQQqe';
// Deliberately invalid signature, never a real account/session.
const token='eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJzeW50aGV0aWMifQ.invalid';
async function run(fn){
 try{await fn({publicKey})(token);return 'UNEXPECTED_ACCEPT';}
 catch(e){return ['AUTH_TRANSPORT','AUTH_REMOTE_DENIED','AUTH_REMOTE_REDIRECT','AUTH_REMOTE_STATUS','AUTH_REMOTE_RESPONSE'].includes(e?.message)?e.message:'OTHER';}
}
export default {async fetch(req,env){
 const path=new URL(req.url).pathname;
 if(!['/probe','/ready'].includes(path)||req.method!=='POST'||req.headers.get('x-neroxa-probe')!==env.PROBE_NONCE||typeof env.PROBE_NONCE!=='string'||env.PROBE_NONCE.length!==64)return new Response(null,{status:404});
 if(typeof app.fetch!=='function')return new Response(null,{status:503});
 if(path==='/ready')return Response.json({ready:'NERoxa_AUTH_PREVIEW_V2'},{headers:{'Cache-Control':'no-store'}});
 const attempts=[];
 let redirectErrorSupported=false;
 try{new Request('https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1/user',{redirect:'error'});redirectErrorSupported=true;}catch{}
 for(let i=0;i<2;i++)attempts.push({baseline:await run(baseline),candidate:await run(candidate)});
 return Response.json({attempts,redirectErrorSupported},{headers:{'Cache-Control':'no-store'}});
}};""")
    config = {"name":"neroxa-auth-probe-"+os.environ["GITHUB_RUN_ID"]+"-"+os.environ["GITHUB_RUN_ATTEMPT"],
              "main":str(files[1]),
              "compatibility_date":cfg["compatibility_date"],"compatibility_flags":cfg["compatibility_flags"],
              "workers_dev":False,"preview_urls":False,"vars":{"PROBE_NONCE":nonce}}
    config_path.write_text(json.dumps(config))
    config_path.chmod(0o600)
    (target / "node_modules").symlink_to(tools / "node_modules", target_is_directory=True)
    with files[3].open("w") as log:
        process = subprocess.Popen([str(tools / "node_modules/.bin/wrangler"),"dev","--config",str(config_path),"--ip","127.0.0.1","--port","8787"],cwd=scratch.name,stdout=log,stderr=log,start_new_session=True)
        ready=False
        ready_request=urllib.request.Request("http://127.0.0.1:8787/ready",method="POST",headers={"x-neroxa-probe":nonce})
        # Readiness is a positive authenticated response from the actual probe,
        # not a Wrangler banner or an arbitrary 404 from a local proxy.
        stop_at=time.monotonic()+150
        while time.monotonic()<stop_at:
            if process.poll() is not None:
                break
            try:
                with http.open(ready_request,timeout=4) as response:
                    statuses[str(response.status)]+=1
                    if response.status==200 and json.loads(response.read(1024))=={"ready":"NERoxa_AUTH_PREVIEW_V2"}:
                        ready=True
                        break
            except urllib.error.HTTPError as e:
                statuses[str(e.code)]+=1
                e.close()
            except (OSError,ValueError):
                statuses["not_ready"]+=1
            time.sleep(2)
        classify_startup()
        if not ready:
            raise RuntimeError("HOLD_LOCAL_WORKERD_PREVIEW")
        print("LOCAL_WORKERD_POSITIVE_READY=PASS",flush=True)
        try:
            http.open(urllib.request.Request("http://127.0.0.1:8787/probe",method="POST"),timeout=5)
        except urllib.error.HTTPError as e:
            assert e.code==404
        else:
            raise RuntimeError("Probe not closed")
        req=urllib.request.Request("http://127.0.0.1:8787/probe",method="POST",headers={"x-neroxa-probe":nonce})
        with http.open(req,timeout=35) as response:
            result=json.load(response)
        allowed={"AUTH_TRANSPORT","AUTH_REMOTE_DENIED","AUTH_REMOTE_REDIRECT","AUTH_REMOTE_STATUS","AUTH_REMOTE_RESPONSE","OTHER","UNEXPECTED_ACCEPT"}
        attempts=result.get("attempts")
        assert isinstance(attempts,list) and len(attempts)==2
        assert all(set(x)=={"baseline","candidate"} and all(v in allowed for v in x.values()) for x in attempts)
        print("WORKERD_AUTH_TRANSPORT_COMPARISON="+json.dumps({"attempts":attempts,"redirect_error_supported":result.get("redirectErrorSupported")},separators=(",",":")),flush=True)
        if attempts != [{"baseline":"AUTH_TRANSPORT","candidate":"AUTH_REMOTE_DENIED"}]*2:
            raise RuntimeError("HOLD_TRANSPORT_HYPOTHESIS_NOT_PROVEN; NO_DEPLOY")
finally:
    if process is not None:
        try:
            os.killpg(process.pid,signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid,signal.SIGKILL)
            process.wait(timeout=5)
        print("LOCAL_WORKERD_STOPPED=YES; REMOTE_SESSION_CREATED=NO",flush=True)
    (target / "node_modules").unlink(missing_ok=True)
    for path in files:
        path.unlink(missing_ok=True)
    scratch.cleanup()
print("LOCAL_WORKERD_AUTH_TRANSPORT_PROVEN=PASS; REAL_HTTPS_INVALID_TOKEN_REJECTED=PASS; DATABASE=NOT_ACCESSED; DEPLOY=NO",flush=True)
