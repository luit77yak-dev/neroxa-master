import { supabase } from "@/integrations/supabase/client";
import type { z } from "zod";
import {
  type contractDraftActionSchema,
  verifyContractDraftReceipt,
} from "./contract-private-draft";
import type {
  commercialActionSchema,
  instrumentRegistrationSchema,
} from "./custom-commercial-transport";
import {
  createReviewedContractDraft,
  customCommercialAction,
  registerReviewedInstrument,
  reviewedSignatureAction,
} from "./custom-commercial-transport.functions";

export async function callCustomCommercial(input: z.infer<typeof commercialActionSchema>) {
  const { data, error } = await supabase.auth.getSession();
  if (error || !data.session) throw new Error("Entre com sua conta para continuar.");
  return customCommercialAction({
    data: input,
    headers: { Authorization: "Bearer " + data.session.access_token },
  });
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

export async function callReviewedContractDraft(input: z.infer<typeof contractDraftActionSchema>) {
  const { data, error } = await supabase.auth.getSession();
  if (error || !data.session) throw new Error("Entre com sua conta para continuar.");
  const receipt = await createReviewedContractDraft({
    data: input,
    headers: { Authorization: "Bearer " + data.session.access_token },
  });
  return verifyContractDraftReceipt(receipt, input);
}

export async function callReviewedSignature(input: z.infer<typeof commercialActionSchema>) {
  const { data, error } = await supabase.auth.getSession();
  if (error || !data.session) throw new Error("Entre com sua conta para continuar.");
  return reviewedSignatureAction({
    data: input,
    headers: { Authorization: "Bearer " + data.session.access_token },
  });
}
