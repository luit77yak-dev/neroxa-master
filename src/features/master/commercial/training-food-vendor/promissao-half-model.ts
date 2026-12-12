export type HalfPair={first_id:string;second_id:string;first_name:string;second_name:string;size_id:string;size_name:string;first_cents:number;second_cents:number;cents:number};
export type HalfInput={selection_contract:"PDV_HALF_V1";product_id:string;second_product_id:string;size_id:string;quantity:number;expected_first_price:number;expected_second_price:number;expected_unit_price:number};
export function makeHalfLine(p:HalfPair,quantity:number){
 if(!Number.isInteger(quantity)||quantity<1||quantity>10||p.first_id===p.second_id||![p.first_cents,p.second_cents,p.cents].every(v=>Number.isSafeInteger(v)&&v>=0&&v<=10000000))throw Error("Combinação inválida.");
 const input:HalfInput={selection_contract:"PDV_HALF_V1",product_id:p.first_id,second_product_id:p.second_id,size_id:p.size_id,quantity,expected_first_price:p.first_cents/100,expected_second_price:p.second_cents/100,expected_unit_price:p.cents/100};
 return {name:p.first_name+" / "+p.second_name,labels:[p.size_name,"Meio a meio"],cents:p.cents,quantity,input};
}
