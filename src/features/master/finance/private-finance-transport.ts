import { supabase } from "@/integrations/supabase/client";

type Row = Record<string, unknown>;
type Read = "finance-overview" | "subscription-overview" | "activatable-contracts";
type Write =
  | "activate-subscription"
  | "register-payment"
  | "cancel-billing"
  | "subscription-status"
  | "process-renewal";
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[a-f0-9]{12}$/i;
const uuid = (x: unknown): x is string => typeof x === "string" && UUID.test(x);
const row = (x: unknown): x is Row => x !== null && typeof x === "object" && !Array.isArray(x);

async function request(operation: Read | Write, input: Row) {
  if (typeof window === "undefined" || window.location.protocol !== "https:")
    throw new Error("Origem privada necessária.");
  const { data, error } = await supabase.auth.getSession();
  if (error || !data.session?.access_token) throw new Error("Sessão administrativa necessária.");
  const nonce = Array.from(crypto.getRandomValues(new Uint8Array(32)), (x) =>
    x.toString(16).padStart(2, "0"),
  ).join("");
  const response = await fetch("/api/commercial/master/finance/" + operation, {
    method: "POST",
    credentials: "same-origin",
    redirect: "error",
    cache: "no-store",
    headers: {
      "Content-Type": "application/json",
      Authorization: "Bearer " + data.session.access_token,
      "X-Neroxa-Request-Nonce": nonce,
    },
    body: JSON.stringify(input),
    signal: AbortSignal.timeout(20000),
  });
  if (!response.ok) throw new Error("Operação não confirmada. Atualize antes de repetir.");
  const value: unknown = await response.json();
  if (!row(value)) throw new Error("Resposta inválida.");
  return value;
}

export async function financeRead(operation: Read, keys: string[]) {
  const result = await request(operation, {});
  const snapshot: Record<string, Row[]> = {};
  for (const key of keys) {
    const value = result[key];
    if (!Array.isArray(value) || value.length > 1000 || !value.every((x) => row(x) && uuid(x.id)))
      throw new Error("Lista inválida.");
    snapshot[key] = value;
  }
  return snapshot;
}

export async function financeWrite(operation: Write, input: Row) {
  const result = await request(operation, input);
  if (
    result.committed !== true ||
    !uuid(result.id) ||
    result.id !== input.id ||
    !uuid(result.audit_id) ||
    !uuid(result.organization_id) ||
    !uuid(result.subscription_id)
  )
    throw new Error("Mutação não confirmada.");
  if (operation === "process-renewal") {
    if (
      result.subscription_id !== input.id ||
      !uuid(result.billing_id) ||
      typeof result.changed !== "boolean" ||
      (result.status !== "ACTIVE" && result.status !== "PAST_DUE")
    )
      throw new Error("Renovação não confirmada.");
  }
  return { id: result.id, subscription_id: result.subscription_id };
}
