import { supabase } from "@/integrations/supabase/client";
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
