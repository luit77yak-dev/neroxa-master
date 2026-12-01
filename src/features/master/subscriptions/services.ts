import { financeRead, financeWrite } from "@/features/master/finance/private-finance-transport";
import type { BillingInterval, SubscriptionOverview, SubscriptionStatus } from "./types";

type PlanRow = {
  id: string;
  name: string;
  slug: string;
  description: string | null;
  active: boolean;
  system_id: string | null;
  billing_period: BillingInterval;
  price_monthly: number | null;
  setup_price: number | null;
  commercial_model: "SUBSCRIPTION" | "PERMANENT" | null;
  maintenance_price: number | null;
  gateway_provider: string | null;
  gateway_plan_id: string | null;
  gateway_status: string | null;
  gateway_synced_at: string | null;
};

type SubscriptionRow = {
  id: string;
  contract_id: string | null;
  organization_id: string;
  plan_id: string;
  status: string;
  price: number | null;
  started_at: string | null;
  current_period_end: string | null;
  updated_at: string;
  gateway_provider: string | null;
  gateway_subscription_id: string | null;
  gateway_status: string | null;
  checkout_url: string | null;
  gateway_synced_at: string | null;
};

export async function loadSubscriptionOverview(): Promise<SubscriptionOverview> {
  const snapshot = await financeRead("subscription-overview", [
    "plans",
    "subscriptions",
    "clients",
    "billing",
  ]);
  const plansResult = { data: snapshot.plans ?? [] };
  const subscriptionsResult = { data: snapshot.subscriptions ?? [] };
  const clientsResult = { data: snapshot.clients ?? [] };
  const billingResult = { data: snapshot.billing ?? [] };

  const plans = ((plansResult.data ?? []) as unknown as PlanRow[]).map((p) => ({
    id: String(p.id),
    name: String(p.name),
    slug: String(p.slug),
    description: p.description ?? null,
    active: Boolean(p.active),
    system_id: p.system_id ?? null,
    billing_interval: (p.billing_period === "ONE_TIME"
      ? "ONE_TIME"
      : p.billing_period) as BillingInterval,
    base_price: Number(p.price_monthly ?? 0),
    setup_price: Number(p.setup_price ?? 0),
    commercial_model: p.commercial_model === "PERMANENT" ? "PERMANENT" : "SUBSCRIPTION",
    maintenance_price: p.maintenance_price == null ? null : Number(p.maintenance_price),
    gateway_provider: p.gateway_provider ?? null,
    gateway_plan_id: p.gateway_plan_id ?? null,
    gateway_status: String(p.gateway_status ?? "NOT_CONFIGURED"),
    gateway_synced_at: p.gateway_synced_at ?? null,
  }));

  const planMap = new Map(plans.map((plan) => [plan.id, plan]));
  const statusMap: Record<string, SubscriptionStatus> = {
    TRIAL: "PENDING",
    ACTIVE: "ACTIVE",
    PAST_DUE: "DELINQUENT",
    PAUSED: "PAUSED",
    CANCELLED: "CANCELLED",
    EXPIRED: "EXPIRED",
  };

  const subscriptions = ((subscriptionsResult.data ?? []) as unknown as SubscriptionRow[]).map(
    (s) => {
      const plan = planMap.get(String(s.plan_id));
      return {
        id: String(s.id),
        client_id: String(s.organization_id),
        contract_id: s.contract_id ?? null,
        contract_version_id: null,
        plan_id: String(s.plan_id),
        status: statusMap[s.status] ?? "PENDING",
        billing_interval: plan?.billing_interval ?? "MONTHLY",
        contracted_recurring_value: Number(s.price ?? 0),
        contracted_setup_value: Number(plan?.setup_price ?? 0),
        started_at: s.started_at ?? null,
        next_billing_date: s.current_period_end ?? null,
        updated_at: s.updated_at,
        gateway_provider: s.gateway_provider ?? plan?.gateway_provider ?? null,
        gateway_subscription_id: s.gateway_subscription_id ?? null,
        gateway_status: s.gateway_status ?? null,
        checkout_url: s.checkout_url ?? null,
        gateway_synced_at: s.gateway_synced_at ?? null,
      };
    },
  );

  return {
    plans,
    subscriptions,
    clients: (clientsResult.data ?? []) as unknown as SubscriptionOverview["clients"],
    billing: (billingResult.data ?? []).map((row) => ({
      id: String((row as { id: string }).id),
      subscription_id: String((row as { subscription_id: string }).subscription_id),
      organization_id: String((row as { organization_id: string }).organization_id),
      reference_month: String((row as { reference_month: string }).reference_month),
      amount: Number((row as { amount: number }).amount ?? 0),
      due_date: String((row as { due_date: string }).due_date),
      status: String((row as { status: string }).status),
      paid_at: (row as { paid_at: string | null }).paid_at ?? null,
      payment_method: (row as { payment_method: string | null }).payment_method ?? null,
      gateway_status: (row as { gateway_status: string | null }).gateway_status ?? null,
      gateway_payment_id: (row as { gateway_payment_id: string | null }).gateway_payment_id ?? null,
      created_at: String((row as { created_at: string }).created_at),
    })),
  };
}

export type SubscriptionContractOption = {
  id: string;
  client_id: string;
  title: string;
  contract_number: string | null;
  plan_id: string | null;
  commercial_model: "SUBSCRIPTION" | "PERMANENT";
  billing_period: BillingInterval | null;
  recurring_value: number | null;
  status: string;
};

export async function listActivatableSubscriptionContracts(): Promise<
  SubscriptionContractOption[]
> {
  const snapshot = await financeRead("activatable-contracts", ["contracts"]);
  return (snapshot.contracts ?? []) as unknown as SubscriptionContractOption[];
}

export async function createSubscription(input: { contractId: string }) {
  if (!input.contractId) throw new Error("Contrato não informado.");
  const result = await financeWrite("activate-subscription", { id: input.contractId });
  return result.subscription_id;
}

export async function updateSubscriptionStatus(
  subscriptionId: string,
  status: "ACTIVE" | "PAUSED" | "CANCELLED",
) {
  await financeWrite("subscription-status", { id: subscriptionId, status });
  return true;
}

export async function processSubscriptionRenewal(subscriptionId: string) {
  await financeWrite("process-renewal", { id: subscriptionId });
  return true;
}

export function calculateNextPeriodEnd(periodStart: string, billingPeriod: BillingInterval) {
  const start = new Date(`${periodStart}T00:00:00.000Z`);
  const originalDay = start.getUTCDate();

  if (billingPeriod === "YEARLY") {
    const month = start.getUTCMonth();
    start.setUTCDate(1);
    start.setUTCFullYear(start.getUTCFullYear() + 1);
    const lastDay = new Date(Date.UTC(start.getUTCFullYear(), month + 1, 0)).getUTCDate();
    start.setUTCDate(Math.min(originalDay, lastDay));
    return start.toISOString().slice(0, 10);
  }

  start.setUTCDate(1);
  start.setUTCMonth(start.getUTCMonth() + 1);
  const lastDayOfTargetMonth = new Date(
    Date.UTC(start.getUTCFullYear(), start.getUTCMonth() + 1, 0),
  ).getUTCDate();
  start.setUTCDate(Math.min(originalDay, lastDayOfTargetMonth));

  return start.toISOString().slice(0, 10);
}

export function shouldMarkBillingOverdue(status: string, dueDate: string, today: string) {
  return status === "PENDING" && dueDate < today;
}

export function shouldMarkSubscriptionPastDue(
  subscriptionStatus: string,
  billingDueDate: string,
  today: string,
) {
  return subscriptionStatus === "ACTIVE" && billingDueDate < today;
}

export function canCreateRenewalBilling(
  subscriptionStatus: string,
  periodEnd: string | null,
  today: string,
) {
  return subscriptionStatus === "ACTIVE" && !!periodEnd && periodEnd <= today;
}

export function isFinalSubscriptionStatus(status: string) {
  return status === "CANCELLED" || status === "EXPIRED";
}

export type NeroxaPlanFeature = {
  id: string;
  plan_id: string;
  feature_key: string;
  enabled: boolean;
  limit_value: number | null;
};
