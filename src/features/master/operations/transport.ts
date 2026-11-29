import { supabase } from "@/integrations/supabase/client";

type Row = Record<string, unknown>;
type Operation =
  | "overview"
  | "legal-profile"
  | "settings-snapshot"
  | "settings-audit"
  | "save-settings"
  | "list-support-tickets"
  | "list-support-messages"
  | "support-create"
  | "support-status"
  | "support-priority"
  | "support-assign"
  | "support-reply"
  | "list-systems"
  | "list-jobs"
  | "list-instances"
  | "job-status"
  | "retry-job"
  | "instance-status"
  | "edit-instance"
  | "delete-instance";
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[a-f0-9]{12}$/i;
const uuid = (x: unknown): x is string => typeof x === "string" && UUID.test(x);
const row = (x: unknown): x is Row => x !== null && typeof x === "object" && !Array.isArray(x);

export async function operationsRequest(operation: Operation, input: Row = {}): Promise<Row> {
  if (typeof window === "undefined" || window.location.protocol !== "https:")
    throw new Error("Origem privada necessária.");
  const { data, error } = await supabase.auth.getSession();
  if (error || !data.session?.access_token) throw new Error("Sessão administrativa necessária.");
  const nonce = Array.from(crypto.getRandomValues(new Uint8Array(32)), (x) =>
    x.toString(16).padStart(2, "0"),
  ).join("");
  const response = await fetch("/api/commercial/master/operations/" + operation, {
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
  const result: unknown = await response.json();
  if (!row(result)) throw new Error("Resposta inválida.");
  if (operation === "settings-snapshot") {
    if (
      typeof result.revision !== "string" ||
      !/^[a-f0-9]{32}$/.test(result.revision) ||
      !row(result.platform) ||
      !row(result.security) ||
      !row(result.legal_profile)
    )
      throw new Error("Configurações não confirmadas.");
  } else if (operation === "support-create") {
    if (
      !uuid(result.id) ||
      result.organization_id !== input.organization_id ||
      !uuid(result.audit_id) ||
      result.committed !== true
    )
      throw new Error("Chamado não confirmado. Atualize antes de repetir.");
  } else if (operation === "save-settings") {
    if (
      result.committed !== true ||
      !uuid(result.audit_id) ||
      typeof result.revision !== "string" ||
      !/^[a-f0-9]{32}$/.test(result.revision)
    )
      throw new Error("Configurações não confirmadas. Atualize antes de repetir.");
  } else if (operation.startsWith("list-") || operation === "settings-audit") {
    if (
      !Array.isArray(result.items) ||
      result.items.length > (operation === "settings-audit" ? 100 : 1000) ||
      !result.items.every(
        (x) =>
          row(x) &&
          uuid(x.id) &&
          (operation !== "list-support-messages" || x.ticket_id === input.id),
      )
    )
      throw new Error("Lista inválida.");
  } else if (operation !== "overview" && operation !== "legal-profile") {
    if (
      result.id !== input.id ||
      result.committed !== true ||
      !uuid(result.audit_id) ||
      !uuid(result.organization_id)
    )
      throw new Error("Mutação não confirmada.");
  }
  return result;
}
