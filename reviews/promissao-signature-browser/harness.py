"""Create a disposable browser harness, never a deployable portal."""
from pathlib import Path
import sys
root = Path(sys.argv[1]).resolve()
lab = root / '.signature-browser-lab'
lab.mkdir(exist_ok=False)
files = {
    'index.html': '''<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Assinatura sintética</title></head><body><div id="root"></div><script type="module" src="/.signature-browser-lab/entry.tsx"></script></body></html>''',
    'entry.tsx': '''import React from "react";
import {createRoot} from "react-dom/client";
import "../src/styles.css";
import {CustomCommercialEntry} from "../src/features/master/commercial/CustomCommercialEntry";
import {ReviewedContractIssue} from "../src/features/master/commercial/ReviewedContractIssue";
const id="70000000-0000-4000-8000-000000000099";
createRoot(document.getElementById("root")!).render(location.pathname==="/issue"
 ? <ReviewedContractIssue id={id} onIssued={()=>{}}/>
 : <CustomCommercialEntry kind="contract" legacy={<p>Legacy unavailable in lab</p>}/>);''',
    'auth.ts': '''const actor=location.hostname==="master.neroxa.ia.br"?1:2;
let level="aal1";
export const labClaims=()=>({sub:"10000000-0000-4000-8000-00000000000"+actor,session_id:"20000000-0000-4000-8000-00000000000"+actor,role:"authenticated",aud:"authenticated",iss:"https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1",aal:level,exp:Math.floor(Date.now()/1000)+3600});
export const supabase={auth:{
 getSession:async()=>({data:{session:{access_token:"synthetic-signature-"+actor,user:{id:labClaims().sub}}},error:null}),
 signInWithPassword:async()=>({error:new Error("Synthetic session only")}),
 refreshSession:async()=>({data:{},error:null}),
 onAuthStateChange:()=>({data:{subscription:{unsubscribe(){}}}}),
 mfa:{
  getAuthenticatorAssuranceLevel:async()=>({data:{currentLevel:level},error:null}),
  listFactors:async()=>({data:{totp:[{id:"synthetic-factor",status:"verified"}]},error:null}),
  challengeAndVerify:async({code}:{code:string})=>{if(code!=="123456")return {error:new Error("Synthetic code required")};level="aal2";return {error:null};}
 }
}};''',
    'server.ts': '''import {executePrivateSignatureStage} from "../src/features/master/commercial/contract-private-signature";
import {verifiedCommercialClaims} from "../src/features/master/commercial/custom-commercial-transport";
import {labClaims} from "./auth";
const body="Synthetic contract document. ".repeat(6);
export async function reviewedSignatureAction(input:{data:unknown;headers:Record<string,string>}){
 const actor=labClaims();
 const claims=verifiedCommercialClaims(actor,actor.sub,actor.sub);
 const digest=await crypto.subtle.digest("SHA-256",new TextEncoder().encode(body));
 const hash=Array.from(new Uint8Array(digest),b=>b.toString(16).padStart(2,"0")).join("");
 const now=Math.floor(Date.now()/1000);
 const env:Record<string,string>={NEROXA_CUSTOM_COMMERCIAL_ENABLED:"true",NEROXA_PROPOSAL_ONLY_ENABLED:"true",NEROXA_PROMISSAO_TRANSPORT_ENABLED:"true",NEROXA_CONTRACT_DRAFT_ID:"70000000-0000-4000-8000-000000000099",NEROXA_PROPOSAL_ONLY_ID:"60000000-0000-4000-8000-000000000001",NEROXA_PROPOSAL_ONLY_CLIENT_ID:"30000000-0000-4000-8000-000000000001",NEROXA_INSTRUMENT_SHA256:hash};
 for(const stage of ["ISSUE","CUSTOMER","PROVIDER"]){
  const prefix="NEROXA_SIGNATURE_"+stage+"_";
  const n=stage==="CUSTOMER"?2:1;
  Object.assign(env,{[prefix+"ENABLED"]:"true",[prefix+"ACTOR_ID"]:"10000000-0000-4000-8000-00000000000"+n,[prefix+"SESSION_ID"]:"20000000-0000-4000-8000-00000000000"+n,[prefix+"STARTS_AT"]:String(now-60),[prefix+"EXPIRES_AT"]:String(now+3600)});
 }
 // Chromium forbids setting Origin on a browser Request. This object represents
 // the synthetic server-side request; Python independently checks real HTTP Origin.
 const request={url:location.origin+"/__signature_lab",method:"POST",headers:new Headers({origin:location.origin})} as Request;
 try { return await executePrivateSignatureStage(request,input.data,claims,env,async(sql,values)=>{
  const response=await fetch("/__signature_lab",{method:"POST",headers:{"Content-Type":"application/json",Authorization:input.headers.Authorization},body:JSON.stringify({sql,values})});
  if(!response.ok)throw new Error("Operação não confirmada.");
  return response.json();
 }); } catch(error) { console.warn("SYNTHETIC_SIGNATURE_ADAPTER_DENIED",error instanceof Error?error.message:"unknown"); throw error; }
}
export async function customCommercialAction(){throw Error("Proposal and downstream actions closed");}
export async function createReviewedContractDraft(){throw Error("Draft already prepared in isolated fixture");}
export async function registerReviewedInstrument(){throw Error("Instrument already prepared in isolated fixture");}
''',
    'build.mjs': '''import {build} from "vite";
import tailwindcss from "@tailwindcss/vite";
import path from "node:path";
const root=process.cwd(),lab=path.join(root,".signature-browser-lab");
await build({configFile:false,root,publicDir:false,resolve:{alias:[
 {find:"@/integrations/supabase/client",replacement:path.join(lab,"auth.ts")},
 {find:"@",replacement:path.join(root,"src")}
]},plugins:[tailwindcss(),{name:"closed-signature-server-fixture",enforce:"pre",resolveId(id){if(id==="./custom-commercial-transport.functions")return path.join(lab,"server.ts");}}],esbuild:{jsx:"automatic"},build:{outDir:path.resolve(process.argv[2]),emptyOutDir:true,rollupOptions:{input:path.join(lab,"index.html")}}});'''
}
for name, content in files.items():
    (lab / name).write_text(content + '\n')
