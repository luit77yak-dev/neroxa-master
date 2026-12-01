import { operationsRequest } from "@/features/master/operations/transport";

export type SupportTicketStatus = "OPEN" | "IN_PROGRESS" | "WAITING_CLIENT" | "RESOLVED" | "CLOSED";
export type SupportTicketPriority = "LOW" | "NORMAL" | "HIGH" | "URGENT";

export type SupportTicket = {
  id: string;
  organization_id: string;
  subject: string;
  description: string;
  category: string;
  priority: SupportTicketPriority;
  status: SupportTicketStatus;
  assignee_user_id: string | null;
  created_by_user_id: string | null;
  last_response_at: string | null;
  resolved_at: string | null;
  closed_at: string | null;
  created_at: string;
  updated_at: string;
  organization?: { id: string; trade_name: string | null; legal_name: string | null } | null;
};

export type SupportMessage = {
  id: string;
  ticket_id: string;
  author_user_id: string | null;
  body: string;
  internal: boolean;
  created_at: string;
};

export async function listSupportTickets(): Promise<SupportTicket[]> {
  return (await operationsRequest("list-support-tickets")).items as SupportTicket[];
}

export async function listSupportMessages(ticketId: string): Promise<SupportMessage[]> {
  return (await operationsRequest("list-support-messages", { id: ticketId }))
    .items as SupportMessage[];
}

export async function createSupportTicket(input: {
  organizationId: string;
  subject: string;
  description: string;
  category: string;
  priority: SupportTicketPriority;
}) {
  const result = await operationsRequest("support-create", {
    organization_id: input.organizationId,
    subject: input.subject.trim(),
    description: input.description.trim(),
    category: input.category.trim() || "GENERAL",
    priority: input.priority,
  });
  return result.id as string;
}

export async function updateSupportTicket(input: {
  id: string;
  status?: SupportTicketStatus;
  priority?: SupportTicketPriority;
}) {
  if (input.status && !input.priority) {
    await operationsRequest("support-status", { id: input.id, status: input.status });
  } else if (input.priority && !input.status) {
    await operationsRequest("support-priority", { id: input.id, priority: input.priority });
  } else {
    throw new Error("Informe uma alteração por vez.");
  }
}

export async function addSupportMessage(input: {
  ticketId: string;
  body: string;
  internal?: boolean;
}) {
  await operationsRequest("support-reply", {
    id: input.ticketId,
    body: input.body.trim(),
    internal: Boolean(input.internal),
  });
}

export async function assignSupportTicket(ticketId: string) {
  await operationsRequest("support-assign", { id: ticketId });
}
