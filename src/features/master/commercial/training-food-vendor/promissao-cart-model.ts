import type { HalfInput } from "./promissao-half-model";
export type Choice={id:string;name:string;cents:number};
export type Product=Choice & {options:{id:string;required:boolean;choices:Choice[]}[];groups:{id:string;name:string;min:number;max:number;addons:Choice[]}[]};
export type Selection={options:Record<string,string>;addons:string[];quantity:number};
export type QuoteInput={product_id:string;quantity:number;group_addon_ids:string[];expected_unit_price:number;size_id?:string;crust_id?:string};
export type Line={id:string;name:string;labels:string[];cents:number;quantity:number;input:QuoteInput|HalfInput};
const validCents=(x:number)=>Number.isSafeInteger(x)&&x>=0&&x<=1000000;
export function makeLine(p:Product,s:Selection):Omit<Line,"id">{
 if(!Number.isInteger(s.quantity)||s.quantity<1||s.quantity>10||!validCents(p.cents))throw Error("Quantidade ou preço inválido.");
 if(Object.keys(s.options).some(k=>!p.options.some(o=>o.id===k))||new Set(s.addons).size!==s.addons.length||s.addons.length>50)throw Error("Escolhas inválidas.");
 let cents=p.cents;const labels:string[]=[];const input:QuoteInput={product_id:p.id,quantity:s.quantity,group_addon_ids:[],expected_unit_price:0};
 for(const o of p.options){
  const selected=s.options[o.id];
  if(!selected){if(o.required)throw Error("Selecione uma opção obrigatória.");continue;}
  const ch=o.choices.find(c=>c.id===selected);
  if(!ch||!validCents(ch.cents))throw Error("Opção indisponível.");
  if(o.id==="tamanho")input.size_id=ch.id;else if(o.id==="borda")input.crust_id=ch.id;else throw Error("Opção não suportada.");
  cents+=ch.cents;labels.push(ch.name);
 }
 const matched=new Set<string>();
 for(const g of p.groups){
  const selected=g.addons.filter(c=>s.addons.includes(c.id));
  if(selected.length<g.min||selected.length>g.max)throw Error("Confira os limites de "+g.name+".");
  for(const ch of selected){if(matched.has(ch.id)||!validCents(ch.cents))throw Error("Adicional inválido.");matched.add(ch.id);cents+=ch.cents;labels.push(ch.name);}
 }
 if(matched.size!==s.addons.length||!Number.isSafeInteger(cents)||cents>10000000)throw Error("Adicional ou total inválido.");
 input.group_addon_ids=[...matched].sort();input.expected_unit_price=cents/100;
 return {name:p.name,labels,cents,quantity:s.quantity,input};
}
export function verifyQuote(line:Omit<Line,"id">,q:unknown){
 if(!q||typeof q!=="object"||Array.isArray(q))throw Error("Preço não confirmado.");
 const x=q as Record<string,unknown>;
 if(Object.keys(x).sort().join(",")!=="line_total,unit_price"||x["unit_price"]!==line.cents/100||x["line_total"]!==line.cents*line.quantity/100)throw Error("Preço alterado. Atualize o cardápio.");
 return line;
}
export function cartTotal(lines:Line[]){return lines.reduce((sum,l)=>sum+l.cents*l.quantity,0);}
