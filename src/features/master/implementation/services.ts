import { operationsRequest } from "@/features/master/operations/transport";
import { onboardingRequest } from "@/features/master/clients/onboarding-transport";

export type ProvisioningStatus = "PENDING" | "RUNNING" | "COMPLETED" | "FAILED" | "CANCELLED";
export type InstanceStatus = "PROVISIONING" | "ACTIVE" | "SUSPENDED" | "ARCHIVED";

export type ProvisioningJob = {
  id: string;
  organization_id: string;
  system_instance_id: string | null;
  action: string;
  status: ProvisioningStatus;
  payload: Record<string, unknown>;
  error_message: string | null;
  started_at: string | null;
  completed_at: string | null;
  created_at: string;
};

export type ImplementationInstance = {
  id: string;
  organization_id: string;
  system_id: string | null;
  plan_id: string | null;
  subscription_id: string | null;
  name: string;
  slug: string;
  system_type: string;
  status: InstanceStatus;
  created_at: string;
  updated_at: string;
};

export async function listProvisioningJobs() {
  const result = await operationsRequest("list-jobs");
  return result.items as ProvisioningJob[];
}

export async function listImplementationInstances() {
  const result = await operationsRequest("list-instances");
  return result.items as ImplementationInstance[];
}

export async function createImplementationInstance(input: {
  organizationId: string;
  name: string;
  slug: string;
  systemType: string;
  planId?: string | null;
  systemId?: string | null;
  subscriptionId?: string | null;
}) {
  void input;
  throw new Error("Use a preparação vinculada à assinatura ativa.");
}

export async function updateImplementationInstance(input: {
  id: string;
  name: string;
  slug: string;
  systemType: string;
}) {
  const result = await operationsRequest("edit-instance", {
    id: input.id,
    name: input.name.trim(),
    slug: input.slug.trim().toLowerCase(),
    system_type: input.systemType,
  });
  return result.item as ImplementationInstance;
}

export async function deleteImplementationInstance(id: string) {
  const result = await operationsRequest("delete-instance", { id });
  return result.item as { deleted: boolean; instance_id: string; status: InstanceStatus };
}

export async function createProvisioningJob(input: {
  organizationId: string;
  systemInstanceId?: string | null;
  action: string;
  payload?: Record<string, unknown>;
}) {
  void input;
  throw new Error("O job é criado pelo fluxo oficial da assinatura.");
}

export async function updateProvisioningJob(input: {
  id: string;
  status: ProvisioningStatus;
  errorMessage?: string | null;
  verificationReference?: string;
}) {
  await operationsRequest("job-status", {
    id: input.id,
    status: input.status,
    reference: input.verificationReference?.trim() || input.errorMessage?.trim() || "",
  });
}

export async function updateImplementationInstanceStatus(input: {
  id: string;
  status: InstanceStatus;
}) {
  await operationsRequest("instance-status", { id: input.id, status: input.status });
}

export async function retryProvisioningJob(job: ProvisioningJob) {
  const result = await operationsRequest("retry-job", { id: job.id });
  if (typeof result.related_id !== "string") throw new Error("Nova tentativa não confirmada.");
  return result.related_id;
}

export async function cancelProvisioningJob(jobId: string) {
  return updateProvisioningJob({ id: jobId, status: "CANCELLED" });
}

export async function prepareImplementationFromSubscription(input: {
  subscriptionId: string;
  name: string;
  slug: string;
}) {
  const result = await onboardingRequest("prepare-implementation", {
    subscription_id: input.subscriptionId,
    name: input.name.trim(),
    slug: input.slug.trim().toLowerCase(),
  });
  if (!result.id) throw new Error("Implantação não confirmada.");
  return result.id;
}
