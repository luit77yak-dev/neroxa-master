import { createServerFn } from "@tanstack/react-start";
import { getRequest, setResponseHeader } from "@tanstack/react-start/server";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { isOwnerProposalAction, isProposalOwnerHost } from "./proposal-owner-surface";
import { isCustomerSignatureAction, isPrivateSignatureAction } from "./signature-portal-surface";
import type { Json } from "@/integrations/supabase/types";
import { contractDraftActionSchema } from "./contract-private-draft";
import { assertInstrumentRegistrationStage } from "./instrument-registration-stage";
import {
  commercialActionSchema,
  instrumentRegistrationSchema,
  resolveProposalStageId,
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
    resolveProposalStageId(data, {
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
    if (data.action === "create_proposal_draft" || data.action === "send_proposal") {
      try {
        const { executePrivateProposalAction } = await import("./proposal-private-transport");
        const { privateProposalQuery } = await import("./proposal-private-driver.server");
        return (await executePrivateProposalAction(
          request,
          data,
          claims,
          process.env,
          privateProposalQuery,
        )) as Json;
      } catch {
        // Never expose DB errors, connection strings, claims or credentials.
        // No legacy fallback and no implicit retry after an ambiguous response.
        throw new Error("Operação não confirmada. Confira o estado antes de repetir.");
      }
    }
    try {
      const { executePrivateOwnerProposalAction } =
        await import("./proposal-private-owner-transport");
      const { privateOwnerProposalQuery } = await import("./proposal-private-driver.server");
      return (await executePrivateOwnerProposalAction(
        request,
        data,
        claims,
        process.env,
        privateOwnerProposalQuery,
      )) as Json;
    } catch {
      throw new Error("Operação não confirmada. Confira o estado antes de repetir.");
    }
  });

// HOLD: separate native-user RPC; never use the service-role commercial dispatcher.
export const registerReviewedInstrument = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(instrumentRegistrationSchema)
  .handler(async ({ context, data }) => {
    setResponseHeader("Cache-Control", "no-store");
    const request = getRequest();
    if (
      new URL(request.url).origin !== "https://master.neroxa.ia.br" ||
      request.headers.get("origin") !== "https://master.neroxa.ia.br" ||
      process.env["NEROXA_INSTRUMENT_REGISTRATION_ENABLED"] !== "true"
    ) {
      throw new Error("Registro do instrumento ainda indisponível.");
    }
    const header = request.headers.get("authorization");
    const token = header?.startsWith("Bearer ") ? header.slice(7) : null;
    if (!token) throw new Error("Sessão comercial inválida.");
    const verified = await context.supabase.auth.getUser(token);
    if (verified.error || !verified.data.user) throw new Error("Sessão comercial inválida.");
    const claims = verifiedCommercialClaims(context.claims, context.userId, verified.data.user.id);
    if (claims.aal !== "aal2") throw new Error("Autenticação multifator necessária.");
    try {
      assertInstrumentRegistrationStage(request, data, claims, process.env);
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

// HOLD: independent staff-only draft stage; proposal-only dispatcher remains closed.
export const createReviewedContractDraft = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(contractDraftActionSchema)
  .handler(async ({ context, data }) => {
    setResponseHeader("Cache-Control", "no-store");
    const request = getRequest();
    if (
      new URL(request.url).origin !== "https://master.neroxa.ia.br" ||
      request.headers.get("origin") !== "https://master.neroxa.ia.br" ||
      process.env["NEROXA_CONTRACT_DRAFT_ENABLED"] !== "true"
    ) {
      throw new Error("Rascunho contratual indisponível.");
    }
    const header = request.headers.get("authorization");
    const token = header?.startsWith("Bearer ") ? header.slice(7) : null;
    if (!token) throw new Error("Sessão comercial inválida.");
    const verified = await context.supabase.auth.getUser(token);
    if (verified.error || !verified.data.user) throw new Error("Sessão comercial inválida.");
    const claims = verifiedCommercialClaims(context.claims, context.userId, verified.data.user.id);
    if (claims.aal !== "aal2") throw new Error("Autenticação multifator necessária.");
    try {
      const { executePrivateContractDraft } = await import("./contract-private-draft");
      const { privateProposalQuery } = await import("./proposal-private-driver.server");
      return await executePrivateContractDraft(
        request,
        data,
        claims,
        process.env,
        privateProposalQuery,
      );
    } catch {
      throw new Error("Rascunho não confirmado. Confira o estado antes de repetir.");
    }
  });

// Separate endpoint: proposal-only dispatch never admits contract operations.
export const reviewedSignatureAction = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(commercialActionSchema)
  .handler(async ({ context, data }) => {
    setResponseHeader("Cache-Control", "no-store");
    const request = getRequest();
    const customer = isCustomerSignatureAction(data.action);
    if (
      !isPrivateSignatureAction(data.action) ||
      isProposalOwnerHost(request) !== customer ||
      (customer && process.env["NEROXA_OWNER_SIGNATURE_ENABLED"] !== "true")
    ) {
      throw new Error("Canal de assinatura indisponível.");
    }
    const header = request.headers.get("authorization");
    const token = header?.startsWith("Bearer ") ? header.slice(7) : null;
    if (!token) throw new Error("Sessão comercial inválida.");
    const verified = await context.supabase.auth.getUser(token);
    if (verified.error || !verified.data.user) throw new Error("Sessão comercial inválida.");
    const claims = verifiedCommercialClaims(context.claims, context.userId, verified.data.user.id);
    if (claims.aal !== "aal2") throw new Error("Autenticação multifator necessária.");
    try {
      const { executePrivateSignatureStage } = await import("./contract-private-signature");
      const { privateProposalQuery, privateOwnerProposalQuery } =
        await import("./proposal-private-driver.server");
      return (await executePrivateSignatureStage(
        request,
        data,
        claims,
        process.env,
        customer ? privateOwnerProposalQuery : privateProposalQuery,
      )) as Json;
    } catch {
      throw new Error("Operação não confirmada. Consulte o contrato antes de repetir.");
    }
  });
