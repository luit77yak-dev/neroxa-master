import { describe, expect, it } from "vitest";
import { parseTrainingAssist } from "./training-assist";

describe("training Assist", () => {
  it("interprets multiple known items with Portuguese quantities", () => {
    expect(parseTrainingAssist("duas pizzas de calabresa grande e uma pizza de frango")).toEqual([
      { product: "calabresa", quantity: 2 },
      { product: "frango", quantity: 1 },
    ]);
  });

  it("preserves the approved half combination as one line", () => {
    expect(parseTrainingAssist("2 pizzas meia calabresa e meia frango grande")).toEqual([
      { product: "meio-a-meio", quantity: 2 },
    ]);
  });

  it.each([
    "pizza de calabresa, coca",
    "pizza de frango com borda",
    "pizza de calabresa pequena",
    "11 pizzas de calabresa",
    "0 pizza de frango",
    "pizza sem cebola",
    "meia calabresa meia portuguesa",
    "",
  ])("rejects the whole ambiguous or unsupported draft: %s", (text) => {
    expect(parseTrainingAssist(text)).toBeNull();
  });
});
