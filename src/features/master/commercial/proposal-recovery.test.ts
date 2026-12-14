import { describe, expect, it } from "vitest";
import { proposalAccessPath, proposalRecoveryId, proposalRecoveryPath } from "./proposal-recovery";

const id = "61000000-0000-4000-8000-000000000099";

describe("customer proposal recovery", () => {
  it("keeps the staff recovery route when no proposal is provided", () => {
    expect(proposalRecoveryId("")).toBeUndefined();
  });

  it("returns to the same proposal through fixed internal paths", () => {
    expect(proposalRecoveryId("?customId=" + id)).toBe(id);
    expect(proposalRecoveryPath(id)).toBe("/master-recovery?customId=" + id);
    expect(proposalAccessPath(id)).toBe("/proposta-publica?customId=" + id);
  });

  it("rejects malformed, duplicate or external destinations", () => {
    expect(proposalRecoveryId("?customId=")).toBeNull();
    expect(proposalRecoveryId("?customId=https://example.invalid")).toBeNull();
    expect(proposalRecoveryId("?customId=" + id + "&customId=" + id)).toBeNull();
    expect(() => proposalAccessPath("//example.invalid")).toThrow();
    expect(() => proposalRecoveryPath("/master")).toThrow();
  });
});
