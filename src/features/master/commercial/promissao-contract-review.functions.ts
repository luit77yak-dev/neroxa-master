import { createServerFn } from "@tanstack/react-start";
import { getRequest, setResponseHeader } from "@tanstack/react-start/server";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { verifiedCommercialClaims } from "./custom-commercial-transport";
import { contractReviewInput, loadPromissaoContractReview } from "./promissao-contract-review";

export const promissaoContractReview = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator(contractReviewInput)
  .handler(async ({ context, data }) => {
    setResponseHeader("Cache-Control", "no-store");
    const request = getRequest();
    try {
      const token = request.headers.get("authorization");
      if (!token?.startsWith("Bearer ")) throw new Error();
      const verified = await context.supabase.auth.getUser(token.slice(7));
      if (verified.error || !verified.data.user) throw new Error();
      const claims = verifiedCommercialClaims(
        context.claims,
        context.userId,
        verified.data.user.id,
      );
      const { privateProposalQuery } = await import("./proposal-private-driver.server");
      return await loadPromissaoContractReview(
        request,
        data,
        claims,
        process.env,
        privateProposalQuery,
      );
    } catch {
      throw new Error("Revisão contratual indisponível.");
    }
  });
