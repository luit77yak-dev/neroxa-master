import { supabase } from "@/integrations/supabase/client";
import type { CommercialOverview } from "./types";

type Row = Record<string, unknown>;
type Operation =
  | "create-proposal"
  | "transition-proposal"
  | "create-contract"
  | "update-contract-draft"
  | "send-contract"
  | "sign-contract-neroxa"
  | "activate-contract";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const uuid = (value: unknown): value is string =>
  typeof value === "string" && UUID.test(value);
const row = (value: unknown): value is Row =>
  value !== null && typeof value === "object" && !Array.isArray(value);

async function request(operation: Operation | "overview", input: Row): Promise<Row> {
  if (typeof window === "undefined" || window.location.protocol !== "https:")
    throw new Error("Origem privada necessária.");
  const { data, error } = await supabase.auth.getSession();
  if (error || !data.session?.access_token) throw new Error("Sessão administrativa necessária.");
  const nonce = Array.from(crypto.getRandomValues(new Uint8Array(32)), (x) =>
    x.toString(16).padStart(2, "0"),
  ).join("");
  const response = await fetch("/api/commercial/master/sales/" + operation, {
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

export async function salesRequest(operation: Operation, input: Row) {
  const result = await request(operation, input);
  if (
    result.committed !== true ||
    !uuid(result.id) ||
    !uuid(result.audit_id) ||
    !uuid(result.organization_id)
  )
    throw new Error("Mutação não confirmada.");
  if (input.id && result.id !== input.id) throw new Error("Escopo inválido.");
  if (operation === "create-proposal" && result.organization_id !== input.client_id)
    throw new Error("Escopo inválido.");
  if (operation === "create-contract" && result.proposal_id !== input.proposal_id)
    throw new Error("Escopo inválido.");
  if (
    operation === "activate-contract" &&
    result.subscription_id !== null &&
    !uuid(result.subscription_id)
  )
    throw new Error("Assinatura inválida.");
  return { id: result.id, subscription_id: uuid(result.subscription_id) ? result.subscription_id : null };
}

function rows(value: unknown): Row[] {
  if (
    !Array.isArray(value) ||
    value.length > 1000 ||
    !value.every((x) => row(x) && uuid(x.id))
  )
    throw new Error("Lista inválida.");
  return value;
}

export async function salesOverview(): Promise<CommercialOverview> {
  const result = await request("overview", {});
  const proposals = rows(result.proposals);
  const contracts = rows(result.contracts);
  const clients = rows(result.clients);
  const forbidden = [
    "public_token",
    "public_signature_token",
    "customer_signer_document",
    "neroxa_tax_id",
  ];
  if ([...proposals, ...contracts].some((x) => forbidden.some((key) => Object.hasOwn(x, key))))
    throw new Error("Projeção comercial inválida.");
  return { proposals, contracts, clients } as unknown as CommercialOverview;
}
