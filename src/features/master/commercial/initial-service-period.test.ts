import { describe, expect, it } from "vitest";
import { initialMonthlyServicePeriod } from "./initial-service-period";

describe("initial monthly service period", () => {
  it.each([
    ["2026-12-15", "2027-01-15"],
    ["2026-12-31", "2027-01-31"],
    ["2027-01-31", "2027-02-28"],
    ["2028-01-31", "2028-02-29"],
    ["2027-03-31", "2027-04-30"],
    ["2028-02-29", "2028-03-29"],
  ])("starts at delivery %s and renews at %s", (delivery, renewal) => {
    expect(initialMonthlyServicePeriod(delivery)).toEqual({
      periodStart: delivery,
      periodEnd: renewal,
    });
  });

  it.each(["2026-02-29", "2026-04-31", "2026-13-01", "2026-1-01", "", "2026-01-01T00:00:00Z"])(
    "rejects invalid or ambiguous dates: %s",
    (delivery) => {
      expect(() => initialMonthlyServicePeriod(delivery)).toThrow();
    },
  );
});
