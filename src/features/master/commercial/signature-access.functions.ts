import { createServerFn } from "@tanstack/react-start";
import { getRequest, setResponseHeader } from "@tanstack/react-start/server";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { checkStaffAccess } from "./signature-access";

// This endpoint deliberately has no write capability and accepts no user-supplied identity.
// Keep existing global CSRF middleware. Never replace context.supabase with supabaseAdmin.
export const checkSignatureStaffSession = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    setResponseHeader("Cache-Control", "no-store");
    const header = getRequest().headers.get("authorization");
    const token = header?.startsWith("Bearer ") ? header.slice(7) : null;
    return checkStaffAccess(context.userId, {
      verifyUser: async () => {
        if (!token) return null;
        const { data, error } = await context.supabase.auth.getUser(token);
        if (error || !data.user) return null;
        return data.user.id;
      },
      checkAdminRole: async () => {
        const { data, error } = await context.supabase.rpc("neroxa_has_platform_role", {
          p_roles: ["SUPER_ADMIN", "ADMIN"],
        });
        if (error) return null;
        return data;
      },
    });
  });
