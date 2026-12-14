import { createServerFn } from "@tanstack/react-start";
import { getRequest, setResponseHeader } from "@tanstack/react-start/server";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import type { Json } from "@/integrations/supabase/types";
import { verifiedCommercialClaims } from "./custom-commercial-transport";
import { deliveryInput, executePromissaoDelivery } from "./promissao-delivery";

export const promissaoDeliveryAction = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(deliveryInput)
  .handler(async ({ context, data }) => {
    setResponseHeader("Cache-Control", "no-store");
    const request = getRequest();
    try {
      const bearer = request.headers.get("authorization");
      if (!bearer?.startsWith("Bearer ")) throw new Error();
      const verified = await context.supabase.auth.getUser(bearer.slice(7));
      if (verified.error || !verified.data.user) throw new Error();
      const claims = verifiedCommercialClaims(
        context.claims,
        context.userId,
        verified.data.user.id,
      );
      const { privateProposalQuery, privateOwnerProposalQuery } =
        await import("./proposal-private-driver.server");
      return (await executePromissaoDelivery(request, data, claims, process.env, {
        staff: privateProposalQuery,
        owner: privateOwnerProposalQuery,
      })) as Json;
    } catch {
      throw new Error("Etapa contratual não confirmada. Confira o estado antes de repetir.");
    }
  });
