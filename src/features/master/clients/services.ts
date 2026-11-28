import { commercialCatalogRequest } from "@/features/master/catalog/commercial-transport";
import { onboardingRequest } from "@/features/master/clients/onboarding-transport";
import { supabase } from "@/integrations/supabase/client";
import type { ClientStatus, NeroxaClient, NeroxaClientContact } from "./types";

export type NeroxaPlatformRole = "SUPER_ADMIN" | "ADMIN" | "FINANCE" | "SUPPORT";

export type NeroxaPlatformAccess = {
  role: NeroxaPlatformRole;
  active: boolean;
};

export async function getNeroxaPlatformAccess(): Promise<NeroxaPlatformAccess | null> {
  const access = await commercialCatalogRequest("access", {});
  return access.active && access.role ? { role: access.role, active: true } : null;
}

export async function recordNeroxaAudit(input: {
  action: string;
  resourceType: string;
  resourceId?: string | null;
  organizationId?: string | null;
  details?: Record<string, unknown>;
}) {
  const { data, error } = await supabase.rpc(
    "record_neroxa_audit" as never,
    {
      p_action: input.action,
      p_resource_type: input.resourceType,
      p_resource_id: input.resourceId ?? null,
      p_organization_id: input.organizationId ?? null,
      p_details: input.details ?? {},
    } as never,
  );
  if (error) throw new Error(error.message);
  return String(data);
}

export type NeroxaAuditLog = {
  id: string;
  actor_id: string | null;
  organization_id: string | null;
  action: string;
  resource_type: string;
  resource_id: string | null;
  details: Record<string, unknown>;
  created_at: string;
};

export async function listNeroxaAuditLogs(limit = 50): Promise<NeroxaAuditLog[]> {
  const { data, error } = await supabase
    .from("neroxa_audit_logs" as never)
    .select("id,actor_id,organization_id,action,resource_type,resource_id,details,created_at")
    .order("created_at", { ascending: false })
    .limit(limit);
  if (error) throw new Error(error.message);
  return (data ?? []) as unknown as NeroxaAuditLog[];
}

export async function isNeroxaStaff() {
  const { data, error } = await supabase.auth.getSession();
  if (error) throw new Error(error.message);
  if (!data.session) return false;
  return (await getNeroxaPlatformAccess())?.active === true;
}

export async function listNeroxaClients() {
  return (await onboardingRequest("list-clients", {})).items as unknown as NeroxaClient[];
}

export async function listNeroxaClientContacts(clientId: string) {
  return (await onboardingRequest("list-contacts", { client_id: clientId }))
    .items as unknown as NeroxaClientContact[];
}

export async function createNeroxaClient(input: {
  legalName?: string;
  tradeName?: string;
  taxId?: string;
  notes?: string;
}) {
  const result = await onboardingRequest("create-client", {
    legal_name: input.legalName || null,
    trade_name: input.tradeName || null,
    tax_id: input.taxId || null,
    notes: input.notes || null,
  });
  if (!result.id) throw new Error("Cadastro não confirmado.");
  return result.id;
}

export async function updateNeroxaClient(input: {
  clientId: string;
  legalName?: string;
  tradeName?: string;
  taxId?: string;
  notes?: string;
}) {
  await onboardingRequest("update-client", {
    client_id: input.clientId,
    legal_name: input.legalName || null,
    trade_name: input.tradeName || null,
    tax_id: input.taxId || null,
    notes: input.notes || null,
  });
  return true;
}

export async function transitionNeroxaClient(clientId: string, status: ClientStatus) {
  await onboardingRequest("transition-client", { client_id: clientId, status });
  return true;
}

export async function createNeroxaClientContact(input: {
  clientId: string;
  name: string;
  roleTitle?: string;
  email?: string;
  phone?: string;
  whatsapp?: string;
  isPrimary?: boolean;
  notes?: string;
}) {
  const result = await onboardingRequest("create-contact", {
    client_id: input.clientId,
    name: input.name,
    role_title: input.roleTitle || null,
    email: input.email || null,
    phone: input.phone || null,
    whatsapp: input.whatsapp || null,
    is_primary: Boolean(input.isPrimary),
    notes: input.notes || null,
  });
  if (!result.id) throw new Error("Contato não confirmado.");
  return result.id;
}

export type NeroxaSystemInstance = {
  id: string;
  organization_id: string;
  plan_id: string | null;
  subscription_id: string | null;
  name: string;
  system_type: string;
  slug: string;
  status: "PROVISIONING" | "ACTIVE" | "SUSPENDED" | "ARCHIVED";
};

export type NeroxaSystemDomain = {
  id: string;
  system_instance_id: string;
  domain: string;
  is_primary: boolean;
  status: "PENDING" | "VERIFYING" | "VERIFIED" | "FAILED" | "DISABLED";
  verified_at: string | null;
};

export async function listNeroxaClientInstances(organizationId: string) {
  return (await onboardingRequest("list-instances", { organization_id: organizationId }))
    .items as unknown as NeroxaSystemInstance[];
}

export async function listNeroxaInstanceDomains(instanceId: string) {
  return (await onboardingRequest("list-domains", { instance_id: instanceId }))
    .items as unknown as NeroxaSystemDomain[];
}
