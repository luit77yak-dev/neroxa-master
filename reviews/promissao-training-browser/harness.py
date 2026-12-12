"""Generate a disposable Vite harness around the actual Master TrainingEntry.
Only auth and the server-function HTTP boundary are substituted.
"""
from pathlib import Path
import sys
root=Path(sys.argv[1]).resolve()
lab=root/'.training-browser-lab'
lab.mkdir()
files={
'index.html': '''<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Treinamento fechado</title></head><body><div id="root"></div><script type="module" src="/.training-browser-lab/entry.tsx"></script></body></html>''',
'entry.tsx': '''import React from "react";
import {createRoot} from "react-dom/client";
import {TrainingEntry} from "../src/features/master/commercial/TrainingEntry";
createRoot(document.getElementById("root")!).render(<TrainingEntry id="70000000-0000-4000-8000-000000000004"/>);''',
'auth.ts': '''const listeners=new Set<(event:string)=>void>();
let session=true;
export const supabase={auth:{
 getSession:async()=>({data:{session:session?{access_token:"synthetic-training-token"}:null},error:null}),
 signInWithPassword:async()=>({error:new Error("Synthetic sessions only")}),
 onAuthStateChange:(cb:(event:string)=>void)=>{listeners.add(cb);return {data:{subscription:{unsubscribe:()=>listeners.delete(cb)}}};}
}};
Object.defineProperty(window,"labLogout",{value:()=>{session=false;for(const cb of listeners)cb("SIGNED_OUT");}});''',
'server.ts': '''import {commercialActionSchema,commercialPayload} from "../src/features/master/commercial/custom-commercial-transport";
export async function customCommercialAction(input:{data:unknown;headers:Record<string,string>}){
 const command=commercialActionSchema.parse(input.data);
 if(!command.action.startsWith("training_"))throw Error("Closed lab");
 const r=await fetch("/__training_lab",{method:"POST",headers:{"Content-Type":"application/json",Authorization:input.headers.Authorization},body:JSON.stringify({id:command.id,action:command.action,payload:commercialPayload(command)})});
 if(!r.ok)throw Error("Training unavailable");
 return r.json();
}''',
'build.mjs': '''import {build} from "vite";
import path from "node:path";
const root=process.cwd(),lab=path.join(root,".training-browser-lab");
await build({configFile:false,root,publicDir:false,resolve:{alias:[
 {find:"@/integrations/supabase/client",replacement:path.join(lab,"auth.ts")},
 {find:"@",replacement:path.join(root,"src")}
]},plugins:[{name:"closed-training-server-fixture",enforce:"pre",resolveId(id){if(id==="./custom-commercial-transport.functions")return path.join(lab,"server.ts");}}],esbuild:{jsx:"automatic"},build:{outDir:path.resolve(process.argv[2]),emptyOutDir:true,rollupOptions:{input:path.join(lab,"index.html")}}});'''
}
for name,content in files.items():
    (lab/name).write_text(content+'\n')
