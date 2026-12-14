import { describe, expect, it } from "vitest";
import { resolvePreservedSelection, resolveReturnScrollPosition } from "./navigation-state";

describe("master navigation state", () => {
  it("preserves the selected support ticket across refreshed rows", () => {
    const refreshedRows = [{ id: "ticket-1" }, { id: "ticket-2" }];

    expect(resolvePreservedSelection("ticket-2", refreshedRows)).toBe("ticket-2");
  });

  it("chooses the first available ticket if the selected one was removed", () => {
    expect(resolvePreservedSelection("ticket-removed", [{ id: "ticket-1" }])).toBe("ticket-1");
    expect(resolvePreservedSelection("ticket-removed", [])).toBeNull();
  });

  it("restores the client's prior list position safely", () => {
    expect(resolveReturnScrollPosition(420)).toBe(420);
    expect(resolveReturnScrollPosition(-20)).toBe(0);
    expect(resolveReturnScrollPosition(Number.NaN)).toBe(0);
  });
});
