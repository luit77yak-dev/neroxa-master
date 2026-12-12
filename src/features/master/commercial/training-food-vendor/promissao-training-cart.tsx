import { useEffect, useRef, useState } from "react";
import { makeLine, verifyQuote, cartTotal } from "./promissao-cart-model";
import { parseFoodAssist } from "./promissao-assist-model";
import type { Line, Product, QuoteInput } from "./promissao-cart-model";
import { makeHalfLine } from "./promissao-half-model";
import type { HalfPair, HalfInput } from "./promissao-half-model";
const money=(c:number)=>(c/100).toLocaleString("pt-BR",{style:"currency",currency:"BRL"});
export function PromissaoTrainingCart({products,pairs,quote,assistEnabled,registerTraining}:{products:Product[];pairs:HalfPair[];quote:(input:QuoteInput|HalfInput)=>Promise<unknown>;assistEnabled:boolean;registerTraining:(id:string,inputs:(QuoteInput|HalfInput)[])=>Promise<unknown>}){
 const [assistText,setAssistText]=useState("");
 const [assistReview,setAssistReview]=useState(false);
 const [search,setSearch]=useState("");const [selected,setSelected]=useState<Product|null>(null);
 const [half,setHalf]=useState<HalfPair|null>(null);
 const [options,setOptions]=useState<Record<string,string>>({});const [addons,setAddons]=useState<string[]>([]);
 const [quantity,setQuantity]=useState(1);const [lines,setLines]=useState<Line[]>([]);const [error,setError]=useState("");const [busy,setBusy]=useState(false);
 const [registrationLocked,setRegistrationLocked]=useState(false);
 const pending=useRef<{id:string;inputs:(QuoteInput|HalfInput)[]}|null>(null);
 const mounted=useRef(true);const inflight=useRef(false);
 useEffect(()=>{mounted.current=true;return()=>{mounted.current=false}},[]);
 function choose(p:Product){setHalf(null);setSelected(p);setOptions({});setAddons([]);setQuantity(1);setError("");}
 let preview:Omit<Line,"id">|null=null;
 if(half){try{preview=makeHalfLine(half,quantity)}catch{/* incomplete configuration */}}
 if(selected){try{preview=makeLine(selected,{options,addons,quantity});}catch{/* incomplete configuration */}}
 async function add(){
  if(!preview||inflight.current||registrationLocked||lines.length>=20)return;
  inflight.current=true;setBusy(true);setError("");
  try{
   const v=verifyQuote(preview,await quote(preview.input));
   if(mounted.current){setLines(old=>[...old,{...v,id:crypto.randomUUID()}]);setSelected(null);setHalf(null);}
  }catch{if(mounted.current)setError("Não foi possível conferir o preço. Atualize o cardápio e tente novamente.");}
  finally{inflight.current=false;if(mounted.current)setBusy(false);}
 }
 const draft=assistEnabled&&assistReview?parseFoodAssist(assistText,products,pairs,makeLine,makeHalfLine):null;
 async function addAssist(){
  if(!draft?.ok||inflight.current||registrationLocked||lines.length+draft.lines.length>20)return;
  inflight.current=true;setBusy(true);setError("");
  try{
   const verified:Line[]=[];
   for(const l of draft.lines){
    const response=await quote(l.input);
    verified.push({...verifyQuote(l,response),id:crypto.randomUUID()});
   }
   if(mounted.current){setLines(old=>old.length+verified.length<=20?[...old,...verified]:old);setAssistText("");setAssistReview(false);}
  }catch{if(mounted.current){setAssistReview(false);setError("Não foi possível conferir todos os preços. Nenhum item do Assist foi adicionado.");}}
  finally{inflight.current=false;if(mounted.current)setBusy(false);}
 }
 async function submitTraining(){
  if(inflight.current||(!pending.current&&!lines.length))return;
  if(!pending.current)pending.current={id:crypto.randomUUID(),inputs:lines.map(l=>l.input)};
  inflight.current=true;setRegistrationLocked(true);setBusy(true);setError("");
  try{
   await registerTraining(pending.current.id,pending.current.inputs);
   if(mounted.current){pending.current=null;setRegistrationLocked(false);setLines([]);setSelected(null);setHalf(null);setAssistText("");setAssistReview(false);}
  }catch{if(mounted.current)setError("Registro não confirmado. Confira a sessão e reenvie o mesmo pedido de treinamento.");}
  finally{inflight.current=false;if(mounted.current)setBusy(false);}
 }
 return <div className="grid gap-3 lg:grid-cols-2">
  <div>
   {assistEnabled&&<details className="my-2 rounded-lg border p-3">
    <summary className="cursor-pointer font-semibold">NEROXA Assist</summary>
    <fieldset disabled={busy||registrationLocked} className="mt-3 space-y-2">
     <label className="block text-sm">Cole ou digite a mensagem do cliente
      <textarea className="mt-1 min-h-24 w-full rounded-lg border p-2" maxLength={500} value={assistText} onChange={e=>{setAssistText(e.target.value);setAssistReview(false);}}/>
     </label>
     <p className="text-sm text-slate-600">Use nomes do cardápio. Confira as opções obrigatórias. Não envie dados pessoais.</p>
     <button type="button" className="rounded-lg border px-3 py-2" onClick={()=>setAssistReview(true)}>Interpretar pedido</button>
     {draft&&<section aria-label="Sugestão do Assist" className="space-y-2">
      {draft.issues.map((issue,i)=><p key={i} role="alert" className="text-sm">{issue}</p>)}
      {draft.lines.map((l,i)=><div key={i} className="text-sm">{l.quantity} × {l.name} · {l.labels.join(" · ")} · {money(l.quantity*l.cents)}</div>)}
      {draft.ok&&<button type="button" disabled={busy||registrationLocked||lines.length+draft.lines.length>20} onClick={()=>void addAssist()} className="w-full rounded-lg bg-[#245e44] p-3 text-white disabled:opacity-50">Conferir e adicionar itens ao carrinho</button>}
     </section>}
    </fieldset>
   </details>}
   <input type="search" aria-label="Buscar produto" placeholder="Buscar produto" value={search} onChange={e=>setSearch(e.target.value)} className="my-2 w-full rounded-lg border p-2"/>
   <div className="grid max-h-[35dvh] gap-2 overflow-y-auto sm:grid-cols-2">
    {products.filter(p=>p.name.toLocaleLowerCase("pt-BR").includes(search.toLocaleLowerCase("pt-BR"))).map(p=><button key={p.id} type="button" disabled={busy||registrationLocked} onClick={()=>choose(p)} className="rounded-lg border p-3 text-left"><strong>{p.name}</strong><span className="block text-sm">A partir de {money(p.cents)}</span></button>)}
   </div>
   {pairs.length>0&&<label className="mt-3 block text-sm font-semibold">Pizza meio a meio<select disabled={busy||registrationLocked} value={half?JSON.stringify([half.first_id,half.second_id,half.size_id]):""} onChange={e=>{const p=pairs.find(x=>JSON.stringify([x.first_id,x.second_id,x.size_id])===e.target.value)??null;setHalf(p);setSelected(null);setQuantity(1);setError("");}} className="mt-1 w-full rounded-lg border p-2"><option value="">Escolha uma combinação autorizada</option>{pairs.map(p=><option key={JSON.stringify([p.first_id,p.second_id,p.size_id])} value={JSON.stringify([p.first_id,p.second_id,p.size_id])}>{p.first_name} / {p.second_name} · {p.size_name} · {money(p.cents)}</option>)}</select></label>}
   {half&&<fieldset disabled={busy||registrationLocked} className="mt-3 space-y-3 rounded-lg border p-3"><legend>Meio a meio</legend><p>{half.first_name} / {half.second_name} · {half.size_name}</p><p className="text-sm">Sem bordas ou adicionais nesta combinação.</p><label className="block">Quantidade <select className="rounded-lg border p-2" value={quantity} onChange={e=>setQuantity(Number(e.target.value))}>{Array.from({length:10},(_,i)=><option key={i+1}>{i+1}</option>)}</select></label><button type="button" disabled={!preview||busy||registrationLocked||lines.length>=20} onClick={()=>void add()} className="w-full rounded-lg bg-[#245e44] p-3 text-white disabled:opacity-50">{busy?"Conferindo…":preview?"Conferir e adicionar · "+money(preview.cents*preview.quantity):"Complete as escolhas"}</button></fieldset>}
   {selected&&<fieldset disabled={busy||registrationLocked} className="mt-3 space-y-3 rounded-lg border p-3">
    <legend className="font-semibold">{selected.name}</legend>
    {selected.options.map(o=><label key={o.id} className="block text-sm">{o.id==="tamanho"?"Tamanho":"Borda"}{o.required?" (obrigatório)":""}<select value={options[o.id]??""} onChange={e=>setOptions(old=>({...old,[o.id]:e.target.value}))} className="mt-1 block w-full rounded-lg border p-2"><option value="">{o.required?"Selecione":"Sem opção"}</option>{o.choices.map(c=><option key={c.id} value={c.id}>{c.name} · +{money(c.cents)}</option>)}</select></label>)}
    {selected.groups.map(g=><fieldset key={g.id} className="text-sm"><legend>{g.name} ({g.min}–{g.max})</legend>{g.addons.map(c=><label key={c.id} className="flex items-center gap-2 py-1"><input type="checkbox" checked={addons.includes(c.id)} disabled={busy||registrationLocked||(!addons.includes(c.id)&&g.addons.filter(a=>addons.includes(a.id)).length>=g.max)} onChange={e=>setAddons(old=>e.target.checked?[...old,c.id]:old.filter(v=>v!==c.id))}/>{c.name} · +{money(c.cents)}</label>)}</fieldset>)}
    <label className="block text-sm">Quantidade <select value={quantity} onChange={e=>setQuantity(Number(e.target.value))} className="rounded-lg border p-2">{Array.from({length:10},(_,i)=><option key={i+1}>{i+1}</option>)}</select></label>
    <button type="button" disabled={!preview||busy||registrationLocked||lines.length>=20} onClick={()=>void add()} className="w-full rounded-lg bg-[#245e44] p-3 text-white disabled:opacity-50">{busy?"Conferindo…":preview?"Conferir e adicionar · "+money(preview.cents*preview.quantity):"Complete as escolhas"}</button>
   </fieldset>}
   {error&&<p role="alert" className="py-2">{error}</p>}
  </div>
  <section aria-label="Carrinho de revisão" className="rounded-xl border p-3">
   <h3 className="font-semibold">Carrinho de revisão</h3>
   {!lines.length&&<p className="py-2 text-sm">Adicione um produto.</p>}
   <div className="max-h-[40dvh] overflow-y-auto">{lines.map(l=><div key={l.id} className="border-b py-2"><div className="flex justify-between gap-2"><strong>{l.quantity} × {l.name}</strong><span>{money(l.cents*l.quantity)}</span></div><p className="text-sm">{l.labels.join(" · ")}</p><button type="button" disabled={busy||registrationLocked} onClick={()=>setLines(old=>old.filter(x=>x.id!==l.id))} className="py-2 text-sm underline">Remover</button></div>)}</div>
   <p className="my-3 flex justify-between font-semibold"><span>Subtotal conferido</span><span>{money(cartTotal(lines))}</span></p>
   <p className="text-sm">Somente treinamento. Nenhuma venda ou pagamento.</p><button type="button" disabled={busy||(!pending.current&&!lines.length)} onClick={()=>void submitTraining()} className="w-full rounded-lg bg-[#245e44] p-3 text-white disabled:opacity-50">{registrationLocked?"Reenviar mesmo exercício":"Registrar pedido fictício"}</button>
  </section>
 </div>;
}
