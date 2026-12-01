import { operationsRequest } from "@/features/master/operations/transport";
import { saveManagementSystem, deleteManagement } from "@/features/master/management/transport";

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
  return saveManagementSystem({
    id: null,
    name: input.name.trim(),
    slug: input.slug.trim().toLowerCase(),
    system_type: input.systemType,
    description: input.description?.trim() || null,
    version: input.version?.trim() || "1.0.0",
    active: true,
  });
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
  return saveManagementSystem({
    id: input.id,
    name: input.name.trim(),
    slug: input.slug.trim().toLowerCase(),
    system_type: input.systemType,
    description: input.description?.trim() || null,
    version: input.version?.trim() || "1.0.0",
    active: input.active,
  });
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
  void input;
  throw new Error("Use a preparação vinculada à assinatura ativa.");
}

export async function listSystemInstances(systemId?: string) {
  const result = await operationsRequest("list-instances");
  const items = result.items as NeroxaSystemInstance[];
  return systemId ? items.filter((item) => item.system_id === systemId) : items;
}
