import { describe, expect, it } from "vitest";
import { clearPending, readPending, savePending } from "./training-recovery";
import type { Command } from "./training-food-vendor/training-food-adapter";

const id = "00000000-0000-4000-8000-000000000001";
const requestId = "00000000-0000-4000-8000-000000000002";
const command: Extract<Command, { action: "training_create" }> = {
  id,
  action: "training_create",
  requestId,
  items: [{ product: "frango", quantity: 2 }],
};

function storage() {
  const rows = new Map<string, string>();
  return {
    getItem: (key: string) => rows.get(key) ?? null,
    setItem: (key: string, value: string) => void rows.set(key, value),
    removeItem: (key: string) => void rows.delete(key),
  };
}

describe("training registration recovery", () => {
  it("preserves the same command across a reload until confirmation", () => {
    const port = storage();
    savePending(port, command);
    expect(readPending(port, id)).toEqual(command);
    savePending(port, command);
    clearPending(port, id, id);
    expect(readPending(port, id)).toEqual(command);
    clearPending(port, id, requestId);
    expect(readPending(port, id)).toBeNull();
  });

  it("refuses a different request or changed cart while one is uncertain", () => {
    const port = storage();
    savePending(port, command);
    expect(() => savePending(port, { ...command, requestId: id })).toThrow();
    expect(() =>
      savePending(port, { ...command, items: [{ product: "frango", quantity: 1 }] }),
    ).toThrow();
    expect(readPending(port, id)).toEqual(command);
    expect(readPending(port, requestId)).toBeNull();
  });
});
