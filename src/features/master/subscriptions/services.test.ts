import { beforeEach, describe, expect, it, vi } from "vitest";
import {
  calculateNextPeriodEnd,
  shouldMarkBillingOverdue,
  shouldMarkSubscriptionPastDue,
  canCreateRenewalBilling,
  isFinalSubscriptionStatus,
} from "@/features/master/subscriptions/services";

const { rpc, financeWrite } = vi.hoisted(() => ({ rpc: vi.fn(), financeWrite: vi.fn() }));

vi.mock("@/features/master/finance/private-finance-transport", () => ({
  financeWrite,
  financeRead: vi.fn(),
}));

vi.mock("@/integrations/supabase/client", () => ({
  supabase: { rpc },
}));

describe("billing engine pure rules", () => {
  it("calculates monthly renewal periods", () => {
    expect(calculateNextPeriodEnd("2026-10-02", "MONTHLY")).toBe("2026-11-02");
  });

  it("calculates yearly renewal periods", () => {
    expect(calculateNextPeriodEnd("2026-10-02", "YEARLY")).toBe("2027-10-02");
    expect(calculateNextPeriodEnd("2028-02-29", "YEARLY")).toBe("2029-02-28");
  });

  it("handles leap-day monthly renewal without timezone drift", () => {
    expect(calculateNextPeriodEnd("2028-01-31", "MONTHLY")).toBe("2028-02-29");
  });

  it("marks only pending billing before today as overdue", () => {
    expect(shouldMarkBillingOverdue("PENDING", "2026-10-02", "2026-10-02")).toBe(false);
    expect(shouldMarkBillingOverdue("PENDING", "2026-10-01", "2026-10-02")).toBe(true);
    expect(shouldMarkBillingOverdue("PENDING", "2026-10-03", "2026-10-02")).toBe(false);
    expect(shouldMarkBillingOverdue("PAID", "2026-10-01", "2026-10-02")).toBe(false);
  });

  it("marks an active subscription past due only when its billing is due", () => {
    expect(shouldMarkSubscriptionPastDue("ACTIVE", "2026-10-02", "2026-10-02")).toBe(false);
    expect(shouldMarkSubscriptionPastDue("ACTIVE", "2026-10-03", "2026-10-02")).toBe(false);
    expect(shouldMarkSubscriptionPastDue("PAUSED", "2026-10-01", "2026-10-02")).toBe(false);
  });

  it("allows renewal processing only for active subscriptions whose period ended", () => {
    expect(canCreateRenewalBilling("ACTIVE", "2026-10-01", "2026-10-02")).toBe(true);
    expect(canCreateRenewalBilling("ACTIVE", "2026-10-02", "2026-10-02")).toBe(true);
    expect(canCreateRenewalBilling("ACTIVE", "2026-10-03", "2026-10-02")).toBe(false);
    expect(canCreateRenewalBilling("PAST_DUE", "2026-10-01", "2026-10-02")).toBe(false);
    expect(canCreateRenewalBilling("ACTIVE", null, "2026-10-02")).toBe(false);
  });

  it("identifies final subscription states", () => {
    expect(isFinalSubscriptionStatus("CANCELLED")).toBe(true);
    expect(isFinalSubscriptionStatus("EXPIRED")).toBe(true);
    expect(isFinalSubscriptionStatus("ACTIVE")).toBe(false);
    expect(isFinalSubscriptionStatus("PAUSED")).toBe(false);
  });
});

describe("contract activation flow", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it("rejects an empty contract id before touching the backend", async () => {
    const { createSubscription } = await import("@/features/master/subscriptions/services");
    await expect(createSubscription({ contractId: "" })).rejects.toThrow("Contrato não informado.");
    expect(financeWrite).not.toHaveBeenCalled();
    expect(rpc).not.toHaveBeenCalled();
  });

  it("activates only a recurring contract through the fixed private transport", async () => {
    financeWrite.mockResolvedValueOnce({ subscription_id: "subscription-123" });
    const { createSubscription } = await import("@/features/master/subscriptions/services");
    await expect(createSubscription({ contractId: "contract-123" })).resolves.toBe(
      "subscription-123",
    );
    expect(financeWrite).toHaveBeenCalledWith("activate-subscription", { id: "contract-123" });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("propagates rejection without retry or fallback", async () => {
    financeWrite.mockRejectedValueOnce(new Error("Operação não confirmada."));
    const { createSubscription } = await import("@/features/master/subscriptions/services");
    await expect(createSubscription({ contractId: "contract-123" })).rejects.toThrow(
      "Operação não confirmada.",
    );
    expect(financeWrite).toHaveBeenCalledTimes(1);
    expect(rpc).not.toHaveBeenCalled();
  });
});
