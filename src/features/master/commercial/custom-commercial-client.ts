import { supabase } from "@/integrations/supabase/client";
import { promissaoDeliveryAction } from "./promissao-delivery.functions";
import type { DeliveryInput } from "./promissao-delivery";
import type { z } from "zod";
import type {
  commercialActionSchema,
  instrumentRegistrationSchema,
} from "./custom-commercial-transport";
import {
  customCommercialAction,
  registerReviewedInstrument,
} from "./custom-commercial-transport.functions";

export async function callCustomCommercial(input: z.infer<typeof commercialActionSchema>) {
  const { data, error } = await supabase.auth.getSession();
  if (error || !data.session) throw new Error("Entre com sua conta para continuar.");
  const headers = { Authorization: "Bearer " + data.session.access_token };
  if (
    input.action === "create_proposal_draft" ||
    input.action === "send_proposal" ||
    input.action === "review_proposal" ||
    input.action === "decide_proposal"
  ) {
    return customCommercialAction({ data: input, headers });
  }
  return promissaoDeliveryAction({ data: input, headers });
}

export async function callInstrumentRegistration(
  input: z.infer<typeof instrumentRegistrationSchema>,
) {
  const { data, error } = await supabase.auth.getSession();
  if (error || !data.session) throw new Error("Entre com sua conta para continuar.");
  return registerReviewedInstrument({
    data: input,
    headers: { Authorization: "Bearer " + data.session.access_token },
  });
}

export async function callPromissaoDelivery(input: DeliveryInput) {
  const { data, error } = await supabase.auth.getSession();
  if (error || !data.session) throw new Error("Entre com sua conta para continuar.");
  return promissaoDeliveryAction({
    data: input,
    headers: { Authorization: "Bearer " + data.session.access_token },
  });
}
