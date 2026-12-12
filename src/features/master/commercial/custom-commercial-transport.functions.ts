import { createServerFn } from "@tanstack/react-start";
import { getRequest, setResponseHeader } from "@tanstack/react-start/server";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import type { Json } from "@/integrations/supabase/types";
import {
  commercialActionSchema,
  commercialPayload,
  instrumentRegistrationSchema,
  signatureReviewSchema,
  validateInstrumentRegistration,
  verifiedRegistrationReceipt,
  verifiedCommercialClaims,
} from "./custom-commercial-transport";

// HOLD: disabled unless a separately approved server release enables the flow.
export const customCommercialAction = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(commercialActionSchema)
  .handler(async ({ context, data }) => {
    setResponseHeader("Cache-Control", "no-store");
    if (process.env["NEROXA_CUSTOM_COMMERCIAL_ENABLED"] !== "true") {
      throw new Error("Fluxo comercial personalizado indisponível.");
    }
    const header = getRequest().headers.get("authorization");
    const token = header?.startsWith("Bearer ") ? header.slice(7) : null;
    if (!token) throw new Error("Sessão comercial inválida.");
    const verified = await context.supabase.auth.getUser(token);
    if (verified.error || !verified.data.user) throw new Error("Sessão comercial inválida.");
    const claims = verifiedCommercialClaims(context.claims, context.userId, verified.data.user.id);
    const signingEnabled = process.env["NEROXA_CONTRACT_SIGNATURES_ENABLED"] === "true";
    if (data.action === "customer_sign" || data.action === "provider_sign") {
      if (!signingEnabled || claims.aal !== "aal2") {
        throw new Error("Assinatura indisponível ou autenticação multifator necessária.");
      }
    }
    if (
      (data.action === "review_operational" || data.action === "accept_operational") &&
      process.env["NEROXA_OPERATIONAL_ACCEPTANCE_ENABLED"] !== "true"
    ) {
      throw new Error("Homologação operacional ainda indisponível.");
    }
    if (data.action.startsWith("training_") && process.env["NEROXA_TRAINING_ENABLED"] !== "true") {
      throw new Error("Treinamento ainda indisponível.");
    }
    const payload = commercialPayload(data);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const { data: result, error } = await supabaseAdmin.rpc(
      "neroxa_custom_commercial_dispatch_v1" as never,
      {
        p_claims: claims,
        p_action: data.action,
        p_id: data.id,
        p_payload: payload,
      } as never,
    );
    if (error || result == null)
      throw new Error("Operação comercial não autorizada ou indisponível.");
    if (data.action === "review_contract" || data.action === "review_provider_contract") {
      const review = signatureReviewSchema.parse(result);
      const signingAvailable = signingEnabled && claims.aal === "aal2" && review.signingAvailable;
      return { document: review.document as Json, signingAvailable } as Json;
    }
    return result as Json;
  });

// HOLD: separate native-user RPC; never use the service-role commercial dispatcher.
export const registerReviewedInstrument = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(instrumentRegistrationSchema)
  .handler(async ({ context, data }) => {
    setResponseHeader("Cache-Control", "no-store");
    if (
      process.env["NEROXA_CUSTOM_COMMERCIAL_ENABLED"] !== "true" ||
      process.env["NEROXA_INSTRUMENT_REGISTRATION_ENABLED"] !== "true"
    ) {
      throw new Error("Registro do instrumento ainda indisponível.");
    }
    const header = getRequest().headers.get("authorization");
    const token = header?.startsWith("Bearer ") ? header.slice(7) : null;
    if (!token) throw new Error("Sessão comercial inválida.");
    const verified = await context.supabase.auth.getUser(token);
    if (verified.error || !verified.data.user) throw new Error("Sessão comercial inválida.");
    const claims = verifiedCommercialClaims(context.claims, context.userId, verified.data.user.id);
    if (claims.aal !== "aal2") throw new Error("Autenticação multifator necessária.");
    try {
      const input = await validateInstrumentRegistration(data);
      const { data: result, error } = await context.supabase.rpc(
        "neroxa_register_reviewed_instrument_v1" as never,
        {
          cid: input.id,
          version_no: input.version,
          body_text: input.body,
          expected_sha256: input.sha256,
        } as never,
      );
      if (error) throw new Error("Registro não confirmado.");
      return verifiedRegistrationReceipt(result, input);
    } catch {
      // Never expose database details or the instrument in error responses.
      throw new Error("Registro não confirmado. Confira a autorização e o documento.");
    }
  });
