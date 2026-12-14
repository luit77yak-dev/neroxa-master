import { createClient } from "@supabase/supabase-js";
import { z } from "zod";

const invoiceIdentity = z.object({
  id: z.string().uuid(),
  organization_id: z.string().uuid(),
});

type Config = {
  supabaseUrl: string;
  // Trusted server configuration: publishable/anon key only, never service_role.
  publishableKey: string;
  fetch?: typeof fetch;
};

// Staff-only candidate for the existing Master. No customer portal permission changes.
// Use the same verified caller token for Auth, role RPC and the RLS-scoped invoice read.
export function createStaffCheckoutIdentity(config: Config) {
  return async (request: Request, invoiceId: string) => {
    const match = request.headers.get("authorization")?.match(/^Bearer ([^\s,]+)$/i);
    if (!match || !z.string().uuid().safeParse(invoiceId).success) return null;
    const token = match[1]!;
    try {
      const client = createClient(config.supabaseUrl, config.publishableKey, {
        auth: {
          persistSession: false,
          autoRefreshToken: false,
          detectSessionInUrl: false,
        },
        global: {
          headers: { Authorization: `Bearer ${token}` },
          ...(config.fetch ? { fetch: config.fetch } : {}),
        },
      });
      const { data: identity, error: identityError } = await client.auth.getUser(token);
      if (identityError || !identity.user || identity.user.is_anonymous !== false) return null;

      // Installed RPC requires active platform membership AND aal2.
      // Financial roles match the installed billing/checkout RLS policies.
      const { data: allowed, error: roleError } = await client.rpc("neroxa_has_platform_role", {
        p_roles: ["SUPER_ADMIN", "ADMIN", "FINANCE"],
      });
      if (roleError || allowed !== true) return null;

      const { data, error } = await client
        .from("neroxa_billing_records")
        .select("id,organization_id")
        .eq("id", invoiceId)
        .maybeSingle();
      const parsed = invoiceIdentity.safeParse(data);
      if (error || !parsed.success || parsed.data.id !== invoiceId) return null;

      // The future transactional reservation must independently recheck actor,
      // role, session and invoice linkage. This read is not write authorization.
      return { organizationId: parsed.data.organization_id, userId: identity.user.id };
    } catch {
      return null;
    }
  };
}
