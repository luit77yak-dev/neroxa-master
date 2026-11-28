import { supabase } from "@/integrations/supabase/client";

type Operation =
  | "list-clients"
  | "list-contacts"
  | "list-instances"
  | "list-domains"
  | "create-client"
  | "update-client"
  | "transition-client"
  | "create-contact"
  | "prepare-implementation";
type Row = Record<string, unknown>;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const row = (x: unknown): x is Row => !!x && typeof x === "object" && !Array.isArray(x);
const uuid = (x: unknown): x is string => typeof x === "string" && UUID.test(x);

export async function onboardingRequest(op: Operation, input: Row) {
  if (typeof window === "undefined" || window.location.protocol !== "https:")
    throw new Error("Origem privada necessária.");
  const { data, error } = await supabase.auth.getSession();
  if (error || !data.session?.access_token) throw new Error("Sessão administrativa necessária.");
  const nonce = Array.from(crypto.getRandomValues(new Uint8Array(32)), (x) =>
    x.toString(16).padStart(2, "0"),
  ).join("");
  const response = await fetch("/api/commercial/master/onboarding/" + op, {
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
  if (op.startsWith("list-")) {
    if (
      !Array.isArray(value.items) ||
      value.items.length > 1000 ||
      !value.items.every((x) => row(x) && uuid(x.id))
    )
      throw new Error("Lista inválida.");
    if (op === "list-contacts" && value.items.some((x) => x.client_id !== input.client_id))
      throw new Error("Escopo inválido.");
    if (
      op === "list-instances" &&
      value.items.some((x) => x.organization_id !== input.organization_id)
    )
      throw new Error("Escopo inválido.");
    if (
      op === "list-domains" &&
      value.items.some((x) => x.system_instance_id !== input.instance_id)
    )
      throw new Error("Escopo inválido.");
    return { items: value.items as Row[], id: null };
  }
  if (
    value.committed !== true ||
    !uuid(value.id) ||
    !uuid(value.audit_id) ||
    !uuid(value.organization_id)
  )
    throw new Error("Mutação não confirmada.");
  if (
    (op === "update-client" || op === "transition-client") &&
    (value.id !== input.client_id || value.organization_id !== input.client_id)
  )
    throw new Error("Escopo inválido.");
  if (op === "create-client" && value.id !== value.organization_id)
    throw new Error("Escopo inválido.");
  if (op === "create-contact" && value.organization_id !== input.client_id)
    throw new Error("Escopo inválido.");
  if (op === "prepare-implementation" && value.subscription_id !== input.subscription_id)
    throw new Error("Escopo inválido.");
  return { items: [] as Row[], id: value.id };
}
