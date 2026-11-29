import { supabase } from "@/integrations/supabase/client";

type Row = Record<string, unknown>;
type Kind = "proposal" | "contract";
type Operation = Kind | "respond" | "sign";
const TOKEN = /^[a-f0-9]{64}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

async function request(path: string, payload: Row, authorization?: string): Promise<Row> {
  if (typeof window === "undefined" || window.location.protocol !== "https:")
    throw new Error("Origem protegida necessária.");
  const nonce = Array.from(crypto.getRandomValues(new Uint8Array(32)), (x) =>
    x.toString(16).padStart(2, "0"),
  ).join("");
  const response = await fetch(path, {
    method: "POST",
    credentials: "same-origin",
    redirect: "error",
    cache: "no-store",
    referrerPolicy: "no-referrer",
    headers: {
      "Content-Type": "application/json",
      "X-Neroxa-Request-Nonce": nonce,
      ...(authorization ? { Authorization: "Bearer " + authorization } : {}),
    },
    body: JSON.stringify(payload),
    signal: AbortSignal.timeout(20000),
  });
  if (!response.ok) throw new Error("Link indisponível ou operação não confirmada.");
  const result: unknown = await response.json();
  if (result === null || typeof result !== "object" || Array.isArray(result))
    throw new Error("Resposta inválida.");
  const row = result as Row;
  if (typeof row.id !== "string" || !UUID.test(row.id)) throw new Error("Resposta inválida.");
  return row;
}

export async function issueCustomerLink(kind: Kind, id: string) {
  const { data, error } = await supabase.auth.getSession();
  if (error || !data.session?.access_token) throw new Error("Sessão administrativa necessária.");
  const result = await request(
    "/api/commercial/master/links/" + kind,
    { id },
    data.session.access_token,
  );
  if (
    result.id !== id ||
    result.committed !== true ||
    typeof result.audit_id !== "string" ||
    !UUID.test(result.audit_id) ||
    typeof result.token !== "string" ||
    !TOKEN.test(result.token) ||
    typeof result.expires_at !== "string" ||
    !(Date.parse(result.expires_at) > Date.now())
  )
    throw new Error("Emissão não confirmada.");
  return (
    window.location.origin +
    (kind === "proposal" ? "/proposta-publica" : "/assinar-contrato") +
    "#token=" +
    result.token
  );
}

export function customerToken() {
  if (typeof window === "undefined") return null;
  const value = new URLSearchParams(window.location.hash.slice(1)).get("token");
  return value && TOKEN.test(value) ? value : null;
}

export async function customerRequest(operation: Operation, token: string, fields: Row = {}) {
  if (!TOKEN.test(token)) throw new Error("Link inválido.");
  const result = await request("/api/commercial/customer/links/" + operation, {
    ...fields,
    token,
  });
  if (["token", "public_token", "public_signature_token"].some((key) => Object.hasOwn(result, key)))
    throw new Error("Resposta inválida.");
  return result;
}
