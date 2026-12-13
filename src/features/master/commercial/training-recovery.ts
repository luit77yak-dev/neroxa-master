import { commercialActionSchema } from "./custom-commercial-transport";
import type { Command } from "./training-food-vendor/training-food-adapter";

type Pending = Extract<Command, { action: "training_create" }>;
type StoragePort = Pick<Storage, "getItem" | "setItem" | "removeItem">;
const key = (id: string) => "neroxa:training:pending:" + id;

// Only synthetic product IDs, quantities and the idempotency key. No text or credentials.
export function readPending(storage: StoragePort, id: string): Pending | null {
  const raw = storage.getItem(key(id));
  if (raw === null) return null;
  const result = commercialActionSchema.safeParse(JSON.parse(raw));
  if (!result.success || result.data.action !== "training_create" || result.data.id !== id) {
    throw new Error("Registro pendente inválido.");
  }
  return result.data;
}

export function savePending(storage: StoragePort, command: Pending) {
  const parsed = commercialActionSchema.parse(command);
  const previous = readPending(storage, command.id);
  if (previous && JSON.stringify(previous) !== JSON.stringify(parsed)) {
    throw new Error("Confira o pedido anterior.");
  }
  storage.setItem(key(command.id), JSON.stringify(parsed));
}

export function clearPending(storage: StoragePort, id: string, requestId: string) {
  const previous = readPending(storage, id);
  if (previous?.requestId === requestId) storage.removeItem(key(id));
}
