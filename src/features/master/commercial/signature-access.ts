// Read-only preflight. Not authorization to sign, issue contracts or activate billing.
export type StaffAccessResult = {
  authorized: boolean;
  signingEnabled: false;
  reason: "OK" | "INVALID_SESSION" | "FORBIDDEN" | "UNAVAILABLE";
};
export type StaffAccessDependencies = {
  verifyUser: () => Promise<string | null>;
  checkAdminRole: () => Promise<unknown>;
};
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export async function checkStaffAccess(
  authenticatedSubject: unknown,
  deps: StaffAccessDependencies,
): Promise<StaffAccessResult> {
  const denied = (reason: StaffAccessResult["reason"]): StaffAccessResult => ({
    authorized: false,
    signingEnabled: false,
    reason,
  });
  if (typeof authenticatedSubject !== "string" || !uuid.test(authenticatedSubject)) {
    return denied("INVALID_SESSION");
  }
  try {
    const verified = await deps.verifyUser();
    if (verified !== authenticatedSubject) return denied("INVALID_SESSION");
    const role = await deps.checkAdminRole();
    if (role !== true) return denied(role === false ? "FORBIDDEN" : "UNAVAILABLE");
    return { authorized: true, signingEnabled: false, reason: "OK" };
  } catch {
    return denied("UNAVAILABLE");
  }
}
