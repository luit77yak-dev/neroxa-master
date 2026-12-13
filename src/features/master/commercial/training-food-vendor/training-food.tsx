import {PromissaoTrainingCart} from "./promissao-training-cart";
import {products,pairs,trainingQuote,trainingRegister,type Call} from "./training-food-adapter";
// A verified, same-origin Master transport is provided by the embedding route.
// No login, URL, token or production API is introduced here.
export function TrainingFood({id,assistEnabled,call,onRegistered}:{id:string;assistEnabled:boolean;call:Call;onRegistered:(result:unknown)=>void}){
 return <section aria-label="PDV de treinamento">
  <p className="my-2 rounded-lg border p-3">Treinamento · cardápio e preços fictícios</p>
  <PromissaoTrainingCart key={id} products={products} pairs={pairs} assistEnabled={assistEnabled}
   quote={input=>trainingQuote(call,id,input)}
   registerTraining={async(requestId,inputs)=>{const result=await trainingRegister(call,id,requestId,inputs);onRegistered(result);return result;}}/>
 </section>;
}
