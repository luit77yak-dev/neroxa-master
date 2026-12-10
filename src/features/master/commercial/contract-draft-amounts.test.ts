import { describe, expect, it } from "vitest";
import { prepareMonthlyDraftAmounts } from "./contract-draft-amounts";

const terms = {
  client_id: "org-a",
  plan_id: "plan-a",
  system_id: "food",
  commercial_model: "SUBSCRIPTION",
  billing_period: "MONTHLY",
  currency: "BRL",
  maintenance_value: null,
  setup_value: 149.9,
  recurring_value: 79.9,
} as const;
const proposal = { ...terms, id: "proposal-a", status: "ACCEPTED" } as const;
const contract = {
  ...terms,
  proposal_id: proposal.id,
  status: "DRAFT",
  signature_status: "NOT_SENT",
} as const;

describe("monthly contract draft amounts", () => {
  it.each([
    [149.9, 79.9, 22980],
    [249.9, 149.9, 39980],
    [499.9, 249.9, 74980],
    [0.1, 0.2, 30],
  ])("adds %s and %s in integer cents", (setup, monthly, total) => {
    const values = { setup_value: setup, recurring_value: monthly };
    expect(
      prepareMonthlyDraftAmounts({ ...contract, ...values }, { ...proposal, ...values }),
    ).toEqual({
      setupCents: Math.round(setup * 100),
      monthlyCents: Math.round(monthly * 100),
      firstPaymentCents: total,
      currency: "BRL",
    });
  });

  it("rejects an unaccepted proposal or mismatched ownership and linkage", () => {
    expect(() => prepareMonthlyDraftAmounts(contract, { ...proposal, status: "SENT" })).toThrow();
    expect(() =>
      prepareMonthlyDraftAmounts({ ...contract, client_id: "org-b" }, proposal),
    ).toThrow();
    expect(() =>
      prepareMonthlyDraftAmounts({ ...contract, proposal_id: "other" }, proposal),
    ).toThrow();
    expect(() => prepareMonthlyDraftAmounts({ ...contract, plan_id: "other" }, proposal)).toThrow();
  });

  it("rejects changed prices rather than repricing the proposal", () => {
    expect(() =>
      prepareMonthlyDraftAmounts({ ...contract, recurring_value: 99.9 }, proposal),
    ).toThrow();
  });

  it("rejects incompatible commercial models and additional maintenance charges", () => {
    expect(() =>
      prepareMonthlyDraftAmounts({ ...contract, commercial_model: "PERMANENT" }, proposal),
    ).toThrow();
    expect(() =>
      prepareMonthlyDraftAmounts(contract, { ...proposal, billing_period: "YEARLY" }),
    ).toThrow();
    expect(() =>
      prepareMonthlyDraftAmounts({ ...contract, maintenance_value: 20 }, proposal),
    ).toThrow();
  });

  it("rejects already sent or active documents", () => {
    expect(() =>
      prepareMonthlyDraftAmounts({ ...contract, signature_status: "SIGNED" }, proposal),
    ).toThrow();
    expect(() => prepareMonthlyDraftAmounts({ ...contract, status: "ACTIVE" }, proposal)).toThrow();
  });

  it.each([null, NaN, Infinity, -1, 1.001])("rejects invalid money: %s", (amount) => {
    expect(() =>
      prepareMonthlyDraftAmounts(
        { ...contract, recurring_value: amount },
        { ...proposal, recurring_value: amount },
      ),
    ).toThrow();
  });
});
