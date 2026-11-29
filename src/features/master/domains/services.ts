import { supabase } from "@/integrations/supabase/client";

export type DomainStatus = "PENDING" | "VERIFYING" | "VERIFIED" | "FAILED" | "DISABLED";

export type DomainDnsValidation = {
  ok: boolean;
  domain: string;
  status?: string;
  reason?: string;
  message?: string;
  records?: { a: string[]; cname: string[]; nameservers: string[] };
};

export type DomainDnsCheck = {
  ok: boolean;
  hostname: string;
  recordType: "A" | "CNAME";
  expected: string;
  observed: string[];
  message: string;
};

const uuid = (x: unknown): x is string =>
  typeof x === "string" &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[a-f0-9]{12}$/i.test(x);
type Operation = "create" | "update" | "disable" | "delete" | "verify";

async function domainRequest(operation: Operation, input: Record<string, unknown>) {
  if (typeof window === "undefined" || window.location.protocol !== "https:")
    throw new Error("Origem privada necessária.");
  const { data, error } = await supabase.auth.getSession();
  if (error || !data.session?.access_token) throw new Error("Sessão administrativa necessária.");
  const nonce = Array.from(crypto.getRandomValues(new Uint8Array(32)), (x) =>
    x.toString(16).padStart(2, "0"),
  ).join("");
  const response = await fetch("/api/commercial/master/domains/" + operation, {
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
  if (!response.ok)
    throw new Error(
      "Domínio não confirmado (HTTP " + response.status + "). Atualize antes de repetir.",
    );
  const result: unknown = await response.json();
  if (result === null || typeof result !== "object" || Array.isArray(result))
    throw new Error("Resposta inválida.");
  const row = result as Record<string, unknown>;
  if (
    row.committed !== true ||
    !uuid(row.id) ||
    !uuid(row.organization_id) ||
    !uuid(row.audit_id) ||
    (operation === "create" ? row.instance_id !== input.instance_id : row.id !== input.id)
  )
    throw new Error("Mutação não confirmada.");
  return row;
}

export function normalizeDomain(input: string) {
  const normalized = input.trim().toLowerCase().replace(/\.$/, "");
  if (
    normalized.length > 253 ||
    !/^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$/.test(normalized)
  )
    throw new Error("Informe um domínio válido, sem protocolo ou caminhos.");
  return normalized;
}

export async function checkDomainDns(domain: string): Promise<DomainDnsCheck> {
  void domain;
  throw new Error("Use a validação protegida do domínio cadastrado.");
}

export async function transitionDomainStatus(domainId: string, status: DomainStatus) {
  if (status !== "DISABLED") throw new Error("Use a validação protegida para confirmar o domínio.");
  const result = await domainRequest("disable", { id: domainId });
  if (result.status !== "DISABLED") throw new Error("Desativação não confirmada.");
  return "DISABLED" as DomainStatus;
}

export async function validateDomainDns(
  domainId: string,
  domain: string,
): Promise<DomainDnsValidation> {
  const normalized = normalizeDomain(domain);
  if (normalized !== "food.neroxa.ia.br")
    throw new Error("Validação de domínios externos ainda não admitida.");
  const result = await domainRequest("verify", { id: domainId, domain: normalized });
  if (result.status !== "VERIFIED") throw new Error("Roteamento não confirmado.");
  return {
    ok: true,
    domain: normalized,
    status: "VERIFIED",
    message: "Roteamento do Worker e certificado emitido confirmados pela Cloudflare.",
  };
}

export async function createDomain(input: {
  instanceId: string;
  domain: string;
  isPrimary?: boolean;
}) {
  const result = await domainRequest("create", {
    instance_id: input.instanceId,
    domain: normalizeDomain(input.domain),
    is_primary: Boolean(input.isPrimary),
  });
  if (typeof result.id !== "string" || result.status !== "PENDING")
    throw new Error("Cadastro não confirmado.");
  return result.id;
}

export async function updateDomain(input: {
  domainId: string;
  domain: string;
  isPrimary?: boolean;
}) {
  await domainRequest("update", {
    id: input.domainId,
    domain: normalizeDomain(input.domain),
    is_primary: Boolean(input.isPrimary),
  });
}

export async function deleteDomain(domainId: string) {
  const result = await domainRequest("delete", { id: domainId });
  if (result.deleted !== true) throw new Error("Exclusão não confirmada.");
  return { deleted: true, domain_id: domainId };
}
