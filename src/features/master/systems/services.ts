import { operationsRequest } from "@/features/master/operations/transport";
import { saveManagementSystem, deleteManagement } from "@/features/master/management/transport";
import { supabase } from "@/integrations/supabase/client";

export const SYSTEM_TYPES = [
  "DELIVERY",
  "FOOD",
  "CLINIC",
  "BEAUTY",
  "BARBER",
  "FITNESS",
  "CUSTOM",
] as const;

export type SystemType = (typeof SYSTEM_TYPES)[number];

export type NeroxaSystem = {
  id: string;
  name: string;
  slug: string;
  system_type: SystemType;
  description: string | null;
  version: string;
  active: boolean;
  created_at: string;
  updated_at: string;
};

export type NeroxaSystemInstance = {
  id: string;
  organization_id: string;
  system_id: string | null;
  name: string;
  slug: string;
  status: "PROVISIONING" | "ACTIVE" | "SUSPENDED" | "ARCHIVED";
};

export const SYSTEM_TYPE_LABELS: Record<SystemType, string> = {
  DELIVERY: "Delivery",
  FOOD: "Food",
  CLINIC: "Clínica",
  BEAUTY: "Beleza",
  BARBER: "Barbearia",
  FITNESS: "Academia",
  CUSTOM: "Personalizado",
};

export async function listNeroxaSystems() {
  const result = await operationsRequest("list-systems");
  return result.items as NeroxaSystem[];
}

export async function createNeroxaSystem(input: {
  name: string;
  slug: string;
  systemType: SystemType;
  description?: string;
  version?: string;
}) {
  return saveManagementSystem({ id: null, name: input.name.trim(), slug: input.slug.trim().toLowerCase(), system_type: input.systemType, description: input.description?.trim() || null, version: input.version?.trim() || "1.0.0", active: true });
}

export async function deleteNeroxaSystem(id: string) {
  await deleteManagement("system", id);
}

export async function updateNeroxaSystem(input: {
  id: string;
  name: string;
  slug: string;
  systemType: SystemType;
  description?: string;
  version?: string;
  active: boolean;
}) {
  return saveManagementSystem({ id: input.id, name: input.name.trim(), slug: input.slug.trim().toLowerCase(), system_type: input.systemType, description: input.description?.trim() || null, version: input.version?.trim() || "1.0.0", active: input.active });
}

export async function createNeroxaSystemInstance(input: {
  organizationId: string;
  systemId: string;
  systemType: SystemType;
  planId: string;
  subscriptionId?: string | null;
  name: string;
  slug: string;
}) {
  const name = input.name.trim();
  const slug = input.slug.trim().toLowerCase();

  if (!input.organizationId || !input.systemId || !input.planId || !name || !slug) {
    throw new Error("Informe sistema, plano, nome e slug da instância.");
  }

  const { data: subscription, error: subscriptionError } = input.subscriptionId
    ? await supabase
        .from("neroxa_subscriptions" as never)
        .select("id, organization_id, plan_id, status")
        .eq("id", input.subscriptionId)
        .eq("organization_id", input.organizationId)
        .maybeSingle()
    : { data: null, error: null };

  if (subscriptionError) throw new Error(subscriptionError.message);
  if (input.subscriptionId && !subscription) {
    throw new Error("A assinatura selecionada não pertence a este cliente.");
  }
  if (subscription && String((subscription as { plan_id: string }).plan_id) !== input.planId) {
    throw new Error("A assinatura selecionada não corresponde ao plano.");
  }

  const { data, error } = await supabase
    .from("neroxa_system_instances" as never)
    .insert({
      organization_id: input.organizationId,
      system_id: input.systemId,
      plan_id: input.planId,
      subscription_id: input.subscriptionId || null,
      name,
      slug,
      system_type: input.systemType,
      status: "PROVISIONING",
    } as never)
    .select(
      "id, organization_id, system_id, plan_id, subscription_id, name, slug, status, system_type",
    )
    .single();

  if (error) throw new Error(error.message);
  return data as unknown as NeroxaSystemInstance;
}

export async function listSystemInstances(systemId?: string) {
  let query = supabase
    .from("neroxa_system_instances" as never)
    .select("id, organization_id, system_id, name, slug, status")
    .order("created_at", { ascending: false });

  if (systemId) query = query.eq("system_id", systemId);

  const { data, error } = await query;
  if (error) throw new Error(error.message);
  return (data ?? []) as unknown as NeroxaSystemInstance[];
}
