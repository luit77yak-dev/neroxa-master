"""One exact reviewed overlay for both previously hash-verified runtime archives."""
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

HELPER = """
// A fixed deadline in the bundle is intentionally zero. Only a fresh, correctly
// signed D1 permit supplies a request-scoped deadline. The existing gate is
// still called by protected UI/composition before SSR or database dispatch.
export async function resolveSignedDeadline({config,version,readPermit,now=Date.now}){
 try{
  if(config.deadline!==0||!UUID.test(version??'')||typeof readPermit!=='function')return null;
  const raw=await readPermit(version);
  if(typeof raw!=='string'||raw.length>4096)return null;
  const deadline=JSON.parse(raw)?.payload?.deadline;
  if(!Number.isSafeInteger(deadline))return null;
  const ok=await createVersionAuthorizer({publicKey:config.admission.publicKey,keyId:config.admission.keyId,readPermit:async v=>v===version?raw:null,now})({project:config.project,artifactId:config.artifactId,version,host:config.host,deadline});
  return ok&&now()<deadline?deadline:null;
 }catch{return null;}
}
"""

TEST = """
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync,sign,createHash} from 'node:crypto';
import {admissionMessage,resolveSignedDeadline,createVersionAuthorizer,d1PermitReader} from './version-admission.mjs';
const {privateKey,publicKey}=generateKeyPairSync('ed25519');
const raw=publicKey.export({format:'der',type:'spki'}).subarray(-32);
const keyId=createHash('sha256').update(raw).digest('hex');
const t=1795950000000,version='5384ff46-a32f-41b6-a173-4644bbebf7a7';
const config={deadline:0,project:'iefaoaqzltvpfabyeelj',artifactId:'a'.repeat(64),host:'master.neroxa.ia.br',admission:{publicKey:raw.toString('base64url'),keyId}};
const payload={purpose:'NEROXA_PRIVATE_RUNTIME_ADMISSION_V1',project:config.project,artifactId:config.artifactId,version,host:config.host,notBefore:t,deadline:t+900000,decision:'ALLOW_PRIVATE_HOMOLOGATION',keyId};
const permit=(over={})=>{const p={...payload,...over};return JSON.stringify({payload:p,signature:sign(null,admissionMessage(p),privateKey).toString('base64url')})};
const resolve=(raw,clock=t,over={})=>resolveSignedDeadline({config,version,readPermit:async()=>raw,now:()=>clock,...over});
test('signed original and renewed window for same version',async()=>{
 assert.equal(await resolve(permit()),t+900000);
 const later=t+910000;
 assert.equal(await resolve(permit({notBefore:later,deadline:later+900000}),later),later+900000);
});
test('closed, revoked, malformed, expired and future',async()=>{
 for(const p of [null,'x','x'.repeat(4097),permit({deadline:t}),permit({notBefore:t+1}),permit({deadline:t+900001})])assert.equal(await resolve(p),null);
 assert.equal(await resolve(permit(),t+900000),null);
 assert.equal(await resolve(permit(),t,{config:{...config,deadline:t+1000}}),null);
 assert.equal(await resolve(permit(),t,{readPermit:async()=>{throw Error('D1 unavailable')}}),null);
});
test('signed scope mismatch',async()=>{
 for(const k of ['purpose','project','artifactId','version','host','decision','keyId'])assert.equal(await resolve(permit({[k]:'bad'})),null);
});
test('signature tampering',async()=>{
 const obj=JSON.parse(permit());obj.payload.deadline-=1;
 assert.equal(await resolve(JSON.stringify(obj)),null);
});
test('wrong pinned key and expired during lookup',async()=>{
 assert.equal(await resolve(permit(),t,{config:{...config,admission:{...config.admission,keyId:'b'.repeat(64)}}}),null);
 let tick=t;
 assert.equal(await resolve(permit(),t,{now:()=>tick,readPermit:async()=>{tick=t+900000;return permit()}}),null);
});
test('D1 primary, exact version and revoked row denial',async()=>{
 let calls=0;const binding={withSession(s){assert.equal(s,'first-primary');return {prepare(sql){assert.match(sql,/revoked_at IS NULL/);return {bind(v){assert.equal(v,version);return {first:async()=>{calls++;return null}}}}}}}};
 assert.equal(await resolveSignedDeadline({config,version,readPermit:d1PermitReader(binding),now:()=>t}),null);
 assert.equal(calls,1);
});
"""

def exactly(source, old, new):
    if source.count(old) != 1:
        raise RuntimeError("Renewable overlay source mismatch")
    return source.replace(old, new)


def append_helper(path):
    source = path.read_text()
    if "resolveSignedDeadline" in source:
        raise RuntimeError("Overlay already applied")
    path.write_text(source + HELPER)


def test_helper(path):
    with tempfile.TemporaryDirectory(prefix="neroxa-renew-test-") as tmp:
        root = Path(tmp)
        (root / "version-admission.mjs").write_bytes(path.read_bytes())
        (root / "renewable.test.mjs").write_text(TEST)
        subprocess.run(["node", "--test", str(root / "renewable.test.mjs")], check=True, timeout=60)


def apply_overlay(target, surface):
    entry = target / "worker/entry.ts"
    source = entry.read_text()
    source = exactly(source, "{createVersionAuthorizer,d1PermitReader}", "{createVersionAuthorizer,d1PermitReader,resolveSignedDeadline}")
    if surface == "master":
        source = exactly(source, "surface:'food'|'master'='food')", "surface:'food'|'master'='food',runtimeConfig=config)")
        source = exactly(source, "({surface,config,verifyAccess:createAccessVerifier(config.access)", "({surface,config:runtimeConfig,verifyAccess:createAccessVerifier(runtimeConfig.access)")
        call = "createWorker(authorizeVersion,options.surface,runtimeConfig)"
        old = "createWorker(authorizeVersion,options.surface)"
    elif surface == "food":
        source = exactly(source, "createWorker(authorizeVersion?: Admission)", "createWorker(authorizeVersion?: Admission,runtimeConfig=config)")
        source = exactly(source, "({config,verifyAccess:createAccessVerifier(config.access)", "({config:runtimeConfig,verifyAccess:createAccessVerifier(runtimeConfig.access)")
        call = "createWorker(authorizeVersion,runtimeConfig)"
        old = "createWorker(authorizeVersion)"
    else:
        raise RuntimeError("Unknown surface")
    original = "  return {fetch:createProtectedUi({...options,config,api:" + old + ".fetch,verifyAccess,authorizeVersion})};"
    replacement = """  return {fetch:async(request:Request,env:any,ctx:unknown)=>{
    const deny=()=>new Response('Homologação privada indisponível',{status:503,headers:{'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'}});
    const u=new URL(request.url),version=env?.WORKER_VERSION?.id;
    if(u.protocol!=='https:'||u.host!==config.host)return deny();
    const deadline=await resolveSignedDeadline({config,version,readPermit:d1PermitReader(env?.RUNTIME_ADMISSIONS)});
    if(deadline===null||Date.now()>=deadline||env?.WORKER_VERSION?.id!==version)return deny();
    const runtimeConfig=Object.freeze({...config,deadline});
    // Existing UI and API gates re-read the primary and verify this exact deadline.
    return createProtectedUi({...options,config:runtimeConfig,api:CALL.fetch,verifyAccess,authorizeVersion})(request,env,ctx);
  }};""".replace("CALL", call)
    source = exactly(source, original, replacement)
    entry.write_text(source)
    verifier = target / "worker/version-admission.mjs"
    append_helper(verifier)
    test_helper(verifier)
    print("RENEWABLE_RUNTIME_" + surface.upper() + "=PASS_FOCAL", flush=True)


if __name__ == "__main__":
    # Test the exact archived verifier, before requiring any credentials/build.
    import sys
    root = Path(sys.argv[1])
    records = [json.loads(line) for line in (root / "audits/runtime-integration/sources.ndjson").read_text().splitlines()]
    matches = [r for r in records if r["path"] == "worker/version-admission.mjs"]
    if len(matches) != 1:
        raise RuntimeError("Missing archived verifier")
    record = matches[0]
    if hashlib.sha256(record["content"].encode()).hexdigest() != record["sha256"]:
        raise RuntimeError("Archived verifier hash mismatch")
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "version-admission.mjs"
        path.write_text(record["content"])
        append_helper(path)
        test_helper(path)
