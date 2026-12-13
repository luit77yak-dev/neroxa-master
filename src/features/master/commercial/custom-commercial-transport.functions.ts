import { createServerFn } from "@tanstack/react-start";
import { getRequest, setResponseHeader } from "@tanstack/react-start/server";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { isOwnerProposalAction, isProposalOwnerHost } from "./proposal-owner-surface";
import type { Json } from "@/integrations/supabase/types";
import {
  commercialActionSchema,
  commercialPayload,
  instrumentRegistrationSchema,
  resolveProposalStageId,
  verifyProposalStageDraftReceipt,
  verifyProposalStageSentReceipt,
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
    const request = getRequest();
    if (isProposalOwnerHost(request) !== isOwnerProposalAction(data.action)) {
      throw new Error("Canal comercial indisponível.");
    }
    const proposalId = resolveProposalStageId(data, {
      enabled:
        process.env["NEROXA_CUSTOM_COMMERCIAL_ENABLED"] === "true" &&
        process.env["NEROXA_PROPOSAL_ONLY_ENABLED"] === "true",
      proposalId: process.env["NEROXA_PROPOSAL_ONLY_ID"],
      clientId: process.env["NEROXA_PROPOSAL_ONLY_CLIENT_ID"],
    });
    const header = request.headers.get("authorization");
    const token = header?.startsWith("Bearer ") ? header.slice(7) : null;
    if (!token) throw new Error("Sessão comercial inválida.");
    const verified = await context.supabase.auth.getUser(token);
    if (verified.error || !verified.data.user) throw new Error("Sessão comercial inválida.");
    const claims = verifiedCommercialClaims(context.claims, context.userId, verified.data.user.id);
    if (
      (data.action === "create_proposal_draft" || data.action === "send_proposal") &&
      claims.aal !== "aal2"
    ) {
      throw new Error("Autenticação multifator necessária.");
    }
    const payload = commercialPayload(data);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const { data: result, error } = await supabaseAdmin.rpc(
      "neroxa_custom_commercial_dispatch_v1" as never,
      {
        p_claims: claims,
        p_action: data.action,
        p_id: proposalId,
        p_payload: payload,
      } as never,
    );
    if (error || result == null)
      throw new Error("Operação comercial não autorizada ou indisponível.");
    if (data.action === "create_proposal_draft") {
      return verifyProposalStageDraftReceipt(result, data.clientId, proposalId) as Json;
    }
    if (data.action === "send_proposal") {
      return verifyProposalStageSentReceipt(result, proposalId) as Json;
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
      process.env["NEROXA_PROPOSAL_ONLY_ENABLED"] === "true" ||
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
