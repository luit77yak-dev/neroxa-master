import { financeRead, financeWrite } from "./private-finance-transport";
import type { FinanceOverview, Invoice, InvoiceStatus, Payment } from "./types";

type BillingRow = {
  id: string;
  organization_id: string;
  subscription_id: string | null;
  reference_month: string;
  amount: number | null;
  due_date: string;
  paid_at: string | null;
  status: string;
  payment_method: string | null;
  external_id: string | null;
  created_at: string;
  updated_at: string;
  gateway_provider: string | null;
  gateway_payment_id: string | null;
  gateway_status: string | null;
  gateway_event_id: string | null;
};

export async function loadFinanceOverview(): Promise<FinanceOverview> {
  const snapshot = await financeRead("finance-overview", [
    "billing",
    "clients",
    "subscriptions",
    "plans",
    "contracts",
    "audits",
  ]);
  const rows = (snapshot.billing ?? []) as unknown as BillingRow[];
  const subscriptions = (snapshot.subscriptions ?? []) as unknown as {
    id: string;
    plan_id: string;
    contract_id: string | null;
  }[];
  const plansResult = { data: snapshot.plans ?? [] };
  const contractsResult = { data: snapshot.contracts ?? [] };
  const auditsResult = { data: snapshot.audits ?? [] };
  const clientsResult = { data: snapshot.clients ?? [] };

  const subscriptionMap = new Map(subscriptions.map((s) => [s.id, s]));
  const planMap = new Map(
    (plansResult.data ?? []).map((p) => [
      String((p as { id: string }).id),
      p as unknown as Invoice["plan"],
    ]),
  );
  const contractMap = new Map(
    (contractsResult.data ?? []).map((c) => [
      String((c as { id: string }).id),
      c as unknown as Invoice["contract"],
    ]),
  );
  const auditMap = new Map<string, Invoice["audits"]>();
  for (const audit of (auditsResult.data ?? []) as unknown as Invoice["audits"]) {
    if (!audit.resource_id) continue;
    auditMap.set(audit.resource_id, [...(auditMap.get(audit.resource_id) ?? []), audit]);
  }

  const statusMap: Record<string, InvoiceStatus> = {
    PENDING: "PENDING",
    PAID: "PAID",
    OVERDUE: "OVERDUE",
    CANCELLED: "CANCELLED",
    REFUNDED: "REFUNDED",
  };
  const invoices = rows.map((item) => {
    const subscription = item.subscription_id
      ? subscriptionMap.get(item.subscription_id)
      : undefined;
    return {
      id: String(item.id),
      client_id: String(item.organization_id),
      subscription_id: item.subscription_id ? String(item.subscription_id) : null,
      invoice_number: `NRX-${String(item.reference_month).slice(0, 7).replace("-", "")}-${String(item.id).slice(0, 6).toUpperCase()}`,
      status: statusMap[item.status] ?? "PENDING",
      issue_date: String(item.reference_month),
      due_date: String(item.due_date),
      paid_at: item.paid_at ?? null,
      subtotal: Number(item.amount ?? 0),
      discount_amount: 0,
      total_amount: Number(item.amount ?? 0),
      notes: item.external_id ? `Ref. ${item.external_id}` : null,
      updated_at: item.updated_at,
      payment_method: item.payment_method ?? null,
      external_id: item.external_id ?? null,
      gateway_provider: item.gateway_provider ?? null,
      gateway_payment_id: item.gateway_payment_id ?? null,
      gateway_status: item.gateway_status ?? null,
      gateway_event_id: item.gateway_event_id ?? null,
      contract: subscription?.contract_id
        ? (contractMap.get(subscription.contract_id) ?? null)
        : null,
      plan: subscription ? (planMap.get(subscription.plan_id) ?? null) : null,
      audits: auditMap.get(String(item.id)) ?? [],
    };
  });

  const payments: Payment[] = rows
    .filter((row) => row.status === "PAID" && row.paid_at)
    .map((row) => ({
      id: String(row.id),
      invoice_id: String(row.id),
      client_id: String(row.organization_id),
      status: "CONFIRMED",
      method: row.payment_method ?? "Não informado",
      amount: Number(row.amount ?? 0),
      paid_at: row.paid_at,
      external_reference: row.external_id ?? null,
      notes: "Pagamento conciliado a partir do registro financeiro.",
      created_at: row.created_at,
      gateway_provider: row.gateway_provider ?? null,
      gateway_payment_id: row.gateway_payment_id ?? null,
      gateway_status: row.gateway_status ?? null,
    }));

  return {
    invoices,
    payments,
    clients: (clientsResult.data ?? []) as unknown as FinanceOverview["clients"],
  };
}

export async function registerBillingPayment(
  id: string,
  paymentMethod: string,
  externalId?: string | null,
) {
  const method = paymentMethod.trim();
  const reference = externalId?.trim();
  if (!method || !reference) throw new Error("Informe método e referência do pagamento recebido.");
  await financeWrite("register-payment", { id, method, reference });
  return true;
}

export async function updateBillingStatus(id: string, status: "CANCELLED" | "REFUNDED") {
  if (status === "REFUNDED") {
    throw new Error("Estorno só pode ser realizado após a integração com o gateway de pagamentos.");
  }
  await financeWrite("cancel-billing", { id });
  return true;
}

export function canManuallyManageInvoice(invoice: Invoice) {
  return (
    ["PENDING", "OVERDUE"].includes(invoice.status) &&
    invoice.subscription_id !== null &&
    invoice.gateway_provider === null &&
    invoice.gateway_payment_id === null &&
    invoice.gateway_event_id === null
  );
}
