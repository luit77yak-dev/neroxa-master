// Exact Food cart inputs -> isolated Master training commands. No production transport.
import type { Product, QuoteInput } from "./promissao-cart-model";
import type { HalfPair, HalfInput } from "./promissao-half-model";
export type Item={product:"calabresa"|"frango"|"meio-a-meio";quantity:number};
export type Command=
 | {id:string;action:"training_quote";product:Item["product"];quantity:number}
 | {id:string;action:"training_create";requestId:string;items:Item[]};
export type Call=(command:Command)=>Promise<unknown>;
export const products:Product[]=[
 {id:"calabresa",name:"Pizza Calabresa",cents:4000,options:[{id:"tamanho",required:false,choices:[{id:"G",name:"Grande",cents:0}]}],groups:[]},
 {id:"frango",name:"Pizza Frango",cents:4200,options:[{id:"tamanho",required:false,choices:[{id:"G",name:"Grande",cents:0}]}],groups:[]}
];
export const pairs:HalfPair[]=[{first_id:"calabresa",second_id:"frango",first_name:"Calabresa",second_name:"Frango",size_id:"G",size_name:"Grande",first_cents:4000,second_cents:4200,cents:4200}];
export function trainingItem(input:QuoteInput|HalfInput):Item {
 if(!Number.isInteger(input.quantity)||input.quantity<1||input.quantity>10)throw Error("Quantidade inválida.");
 if("selection_contract" in input){
  if(input.selection_contract!=="PDV_HALF_V1"||input.size_id!=="G"||input.product_id!=="calabresa"||input.second_product_id!=="frango"||input.expected_first_price!==40||input.expected_second_price!==42||input.expected_unit_price!==42)throw Error("Combinação de treinamento inválida.");
  return {product:"meio-a-meio",quantity:input.quantity};
 }
 if((input.product_id!=="calabresa"&&input.product_id!=="frango")||input.group_addon_ids.length||input.crust_id!==undefined||(input.size_id!==undefined&&input.size_id!=="G")||input.expected_unit_price!==(input.product_id==="calabresa"?40:42))throw Error("Item de treinamento inválido.");
 return {product:input.product_id,quantity:input.quantity};
}
export async function trainingQuote(call:Call,id:string,input:QuoteInput|HalfInput){
 return call({id,action:"training_quote",...trainingItem(input)});
}
export async function trainingRegister(call:Call,id:string,requestId:string,inputs:(QuoteInput|HalfInput)[]){
 if(!inputs.length||inputs.length>20)throw Error("Confira o carrinho.");
 const result=await call({id,action:"training_create",requestId,items:inputs.map(trainingItem)});
 if(!result||typeof result!=="object"||Array.isArray(result))throw Error("Registro indisponível.");
 const r=result as Record<string,unknown>;
 if(r.mode!=="TRAINING_ONLY"||r.contract_id!==id||r.billing!==false||!Array.isArray(r.orders))throw Error("Resposta de treinamento inválida.");
 return result;
}
