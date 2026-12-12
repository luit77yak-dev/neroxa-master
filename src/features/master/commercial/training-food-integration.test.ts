import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { makeLine } from "./training-food-vendor/promissao-cart-model";
import { makeHalfLine } from "./training-food-vendor/promissao-half-model";
import { parseFoodAssist } from "./training-food-vendor/promissao-assist-model";
import {
  products,
  pairs,
  trainingItem,
  trainingRegister,
  trainingQuote,
  type Command,
} from "./training-food-vendor/training-food-adapter";
import { commercialActionSchema, commercialPayload } from "./custom-commercial-transport";

const hashes = {
  "promissao-assist-model.ts": "e17b0d975f2fa683b8787250d49439b49509cd859bcda2e643f626072faa4ce7",
  "promissao-cart-model.ts": "e0593f68e12c9854dbbf1075c9687c2aa6299fb69bd6024b39301a93db4d57eb",
  "promissao-half-model.ts": "3ec8d4f18ae7f908b565bfbfcef81af5f1402d9741aace7ac541f6d968fe0618",
  "training-food-adapter.ts": "637ae68aae087028227dca141b4817b5162d84e6194559ec93118f9b217b0d66",
  "training-food.tsx": "5eda6a87d597521f4241447d51606587b35fb60229dafb193bc84f4625778af1",
  "promissao-training-cart.tsx": "c439f903fba489f26be055b84826e25ed42f47f10edaefa0c2b6cbc6e4335bde",
};

describe("pinned Food training integration", () => {
  it("preserves the six imported files byte for byte", () => {
    for (const [name, expected] of Object.entries(hashes)) {
      const content = readFileSync(new URL("./training-food-vendor/" + name, import.meta.url));
      expect(createHash("sha256").update(content).digest("hex")).toBe(expected);
    }
  });

  it("uses the authenticated Master command schema without live order fields", async () => {
    const id = "00000000-0000-4000-8000-000000000001";
    const requestId = "00000000-0000-4000-8000-000000000002";
    const draft = parseFoodAssist(
      "2 pizzas calabresa grande e meia frango meia calabresa grande",
      products,
      pairs,
      makeLine,
      makeHalfLine,
    );
    expect(draft.ok).toBe(true);
    const inputs = draft.lines.map((line) => line.input);
    expect(inputs.map(trainingItem)).toEqual([
      { product: "calabresa", quantity: 2 },
      { product: "meio-a-meio", quantity: 1 },
    ]);
    const payloads: unknown[] = [];
    const call = async (command: Command) => {
      payloads.push(commercialPayload(commercialActionSchema.parse(command)));
      return command.action === "training_quote"
        ? { unit_price: 40, line_total: 80 }
        : { mode: "TRAINING_ONLY", contract_id: id, billing: false, orders: [] };
    };
    await trainingQuote(call, id, inputs[0]);
    await trainingRegister(call, id, requestId, inputs);
    expect(payloads).toEqual([
      { items: [{ product: "calabresa", quantity: 2 }] },
      {
        request_id: requestId,
        items: [
          { product: "calabresa", quantity: 2 },
          { product: "meio-a-meio", quantity: 1 },
        ],
      },
    ]);
  });
});
