// Adapt the recovered deterministic Assist grammar to the authorized Food catalog.
// No static menu, external API, persistent text, payment or order submission.
import type { Line, Product, Selection } from "./promissao-cart-model";
import type { HalfPair } from "./promissao-half-model";
type Draft=Omit<Line,"id">;
type SimpleBuilder=(p:Product,s:Selection)=>Draft;
type HalfBuilder=(p:HalfPair,n:number)=>Draft;
type Result={lines:Draft[];issues:string[];ok:boolean};
const normalize=(s:string)=>s.normalize("NFD").replace(/[\u0300-\u036f]/g,"").toLowerCase().replace(/[-–—]/g," ").replace(/\s+/g," ").trim().replace(/\bpizzas\b/g,"pizza").replace(/\besfihas\b/g,"esfiha");
const counts:Record<string,number>={um:1,uma:1,dois:2,duas:2,tres:3,quatro:4,cinco:5,seis:6,sete:7,oito:8,nove:9,dez:10};
const alias=(s:string)=>normalize(s).replace(/^(pizza|esfiha)\s+de\s+/,"$1 ");
const flavor=(s:string)=>alias(s).replace(/^pizza\s+/,"");
export function parseFoodAssist(text:string,products:Product[],pairs:HalfPair[],simple:SimpleBuilder,half:HalfBuilder):Result{
 const lines:Draft[]=[],issues:string[]=[];
 if(!text.trim()||text.length>500)return {lines,issues:["Escreva um pedido de até 500 caracteres."],ok:false};
 function item(raw:string):Draft|null{
  let s=alias(raw),n=1;
  const allMatches=(v:string)=>products.filter(p=>alias(p.name)===v);
  if(!allMatches(s).length){
   const q=s.match(/^(\d+|um|uma|dois|duas|tres|quatro|cinco|seis|sete|oito|nove|dez)\s+(?:x\s+)?(.+)$/);
   if(q){n=counts[q[1]]??Number(q[1]);s=alias(q[2]);}
  }
  if(!Number.isInteger(n)||n<1||n>10)return null;
  const b=s.match(/\s+(?:com\s+)?borda de (.+)$/);
  const border=b?.[1];if(b)s=s.slice(0,b.index);
  const size=s.match(/\s+(?:tamanho\s+)?(grande|media|medio|pequena|pequeno|p|m|g)$/);
  const wanted=size?.[1];if(size)s=s.slice(0,size.index);
  const h=s.match(/^(?:pizza\s+)?mei[ao]\s+(?:de\s+)?(.+?)\s+(?:e\s+)?mei[ao]\s+(?:de\s+)?(.+)$/);
  const sameSize=(a:string,id:string)=>wanted===normalize(a)||wanted===normalize(id);
  if(h){
   if(border)return null; // existing half contract forbids borders/addons
   const found=pairs.filter(p=>((flavor(p.first_name)===flavor(h[1])&&flavor(p.second_name)===flavor(h[2]))||(flavor(p.second_name)===flavor(h[1])&&flavor(p.first_name)===flavor(h[2])))&&(!wanted||sameSize(p.size_name,p.size_id)));
   if(found.length!==1)return null;
   try{return half(found[0],n);}catch{return null;}
  }
  const found=allMatches(s);
  if(found.length!==1)return null;
  const p=found[0],options:Record<string,string>={};
  if(wanted){
   const choices=p.options.filter(o=>o.id==="tamanho").flatMap(o=>o.choices).filter(c=>sameSize(c.name,c.id));
   if(choices.length!==1)return null;options.tamanho=choices[0].id;
  }
  if(border){
   const choices=p.options.filter(o=>o.id==="borda").flatMap(o=>o.choices).filter(c=>normalize(c.name).replace(/^borda de /,"")===border);
   if(choices.length!==1)return null;options.borda=choices[0].id;
  }
  // Existing validated model rejects missing mandatory size and addon groups.
  try{return simple(p,{options,addons:[],quantity:n});}catch{return null;}
 }
 let attempts=0;
 function segment(s:string,depth=0):Draft[]|null{
  if(++attempts>200||depth>10)return null;
  const l=item(s);if(l)return [l];
  for(const m of s.matchAll(/\s+e\s+/gi)){
   const i=m.index??0,a=segment(s.slice(0,i),depth+1);if(!a)continue;
   const b=segment(s.slice(i+m[0].length),depth+1);if(b)return [...a,...b];
  }
  return null;
 }
 const clauses=text.trim().split(/[,;\n]+/).map(s=>s.trim()).filter(Boolean);
 if(clauses.length>20)return {lines:[],issues:["Divida pedidos muito longos."],ok:false};
 for(const s of clauses){const a=segment(s);if(a)lines.push(...a);else issues.push("Confira manualmente: "+s);}
 // Never return a partially usable draft when any clause is ambiguous.
 if(issues.length||!lines.length||lines.length>50)return {lines:[],issues:issues.length?issues:["Pedido inválido ou acima do limite."],ok:false};
 return {lines,issues,ok:true};
}
