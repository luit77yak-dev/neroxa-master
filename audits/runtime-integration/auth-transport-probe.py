#!/usr/bin/env python3
"""Temporary remote Auth transport comparison, no DB or genuine user credentials."""
import hashlib
import json
import os
from pathlib import Path
import secrets
import signal
import subprocess
import sys
import time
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
previous = source.replace("const runtimeFetch=(input,init)=>globalThis.fetch(input,init);\n", "").replace("fetcher=runtimeFetch", "fetcher=fetch").replace("if(res.status===401||res.status===403)throw Error('AUTH_REMOTE_DENIED');\n  if(!res.ok)throw Error('AUTH_REMOTE_STATUS');", "if(!res.ok)throw Error('AUTH_REMOTE_DENIED');")
assert hashlib.sha256(previous.encode()).hexdigest() == "1192f354797655a5d7ee6bfe2680cb8a8bd0fff7e53fc746b0fd4589674cc39a"
assert hashlib.sha256(source.encode()).hexdigest() == "d2c7c21d0e3dd2d5c4f41f9cd9df0dbfdc11530ce5c69a34ed65418430e78857"
nonce = secrets.token_hex(32)
files = [target / "worker/composition-baseline.mjs", target / "auth-probe.mjs", target / "auth-probe.json", target / "auth-preview.log"]
assert not any(p.exists() for p in files)
assert not (target / "node_modules").exists()
process = None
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
 catch(e){return ['AUTH_TRANSPORT','AUTH_REMOTE_DENIED','AUTH_REMOTE_STATUS','AUTH_REMOTE_RESPONSE'].includes(e?.message)?e.message:'OTHER';}
}
export default {async fetch(req,env){
 if(new URL(req.url).pathname!=='/probe'||req.method!=='POST'||req.headers.get('x-neroxa-probe')!==env.PROBE_NONCE||typeof env.PROBE_NONCE!=='string'||env.PROBE_NONCE.length!==64||typeof app.fetch!=='function')return new Response(null,{status:404});
 const attempts=[];
 for(let i=0;i<2;i++)attempts.push({baseline:await run(baseline),candidate:await run(candidate)});
 return Response.json({attempts},{headers:{'Cache-Control':'no-store'}});
}};""")
    config = {"name":"neroxa-auth-probe-"+os.environ["GITHUB_RUN_ID"]+"-"+os.environ["GITHUB_RUN_ATTEMPT"],
              "account_id":"8c26d033e8893cf22a84d11c629d9b42","main":"auth-probe.mjs",
              "compatibility_date":cfg["compatibility_date"],"compatibility_flags":cfg["compatibility_flags"],
              "workers_dev":False,"preview_urls":False,"vars":{"PROBE_NONCE":nonce}}
    files[2].write_text(json.dumps(config))
    files[2].chmod(0o600)
    (target / "node_modules").symlink_to(tools / "node_modules", target_is_directory=True)
    with files[3].open("w") as log:
        process = subprocess.Popen([str(tools / "node_modules/.bin/wrangler"),"dev","--remote","--config",str(files[2]),"--ip","127.0.0.1","--port","8787"],cwd=target,stdout=log,stderr=log,start_new_session=True)
        ready=False
        for _ in range(60):
            if process.poll() is not None:
                break
            try:
                urllib.request.urlopen("http://127.0.0.1:8787/",timeout=2)
            except urllib.error.HTTPError as e:
                if e.code==404 and "ready on" in files[3].read_text(errors="replace").lower():
                    ready=True
                    break
            except OSError:
                pass
            time.sleep(2)
        if not ready:
            raise RuntimeError("HOLD_AUTH_REMOTE_PREVIEW")
        try:
            urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:8787/probe",method="POST"),timeout=5)
        except urllib.error.HTTPError as e:
            assert e.code==404
        else:
            raise RuntimeError("Probe not closed")
        req=urllib.request.Request("http://127.0.0.1:8787/probe",method="POST",headers={"x-neroxa-probe":nonce})
        with urllib.request.urlopen(req,timeout=35) as response:
            result=json.load(response)
        allowed={"AUTH_TRANSPORT","AUTH_REMOTE_DENIED","AUTH_REMOTE_STATUS","AUTH_REMOTE_RESPONSE","OTHER","UNEXPECTED_ACCEPT"}
        attempts=result.get("attempts")
        assert isinstance(attempts,list) and len(attempts)==2
        assert all(set(x)=={"baseline","candidate"} and all(v in allowed for v in x.values()) for x in attempts)
        print("AUTH_TRANSPORT_COMPARISON="+json.dumps(attempts,separators=(",",":")),flush=True)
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
        print("LOCAL_PREVIEW_PROCESS_STOPPED=YES; REMOTE_SESSION_REVOCATION=NOT_INDEPENDENTLY_VERIFIED",flush=True)
    (target / "node_modules").unlink(missing_ok=True)
    for path in files:
        path.unlink(missing_ok=True)
print("REAL_AUTH_TRANSPORT_PROVEN=PASS; INVALID_TOKEN_REJECTED=PASS; DATABASE=NOT_ACCESSED; DEPLOY=NO",flush=True)
