import { describe, expect, it } from "vitest";
import { prepareCustomerReply, prepareCustomerTicket } from "./customer-support-input";

const ticket = {
  subject: "  Erro ao receber pedidos  ",
  description: "  O painel não está recebendo novos pedidos.  ",
  category: "ORDERS",
  operationBlocked: true,
};

describe("customer support input", () => {
  it("normalizes customer text and retains reported impact", () => {
    expect(prepareCustomerTicket(ticket)).toEqual({
      subject: "Erro ao receber pedidos",
      description: "O painel não está recebendo novos pedidos.",
      category: "ORDERS",
      operationBlocked: true,
    });
  });

  it.each([
    { organizationId: "other-org" },
    { organization_id: "other-org" },
    { priority: "URGENT" },
    { status: "RESOLVED" },
    { assignee_user_id: "staff" },
    { created_by_user_id: "other-user" },
    { internal: true },
  ])("rejects privileged fields: %j", (extra) => {
    expect(() => prepareCustomerTicket({ ...ticket, ...extra })).toThrow();
  });

  it.each([
    { subject: "   " },
    { subject: "x".repeat(121) },
    { description: "short" },
    { description: "x".repeat(4001) },
    { category: "UNKNOWN" },
    { operationBlocked: "true" },
  ])("rejects invalid ticket values: %j", (extra) => {
    expect(() => prepareCustomerTicket({ ...ticket, ...extra })).toThrow();
  });

  it("accepts only reply text, not identity or visibility flags", () => {
    expect(prepareCustomerReply({ body: "  Obrigado!  " })).toEqual({ body: "Obrigado!" });
    expect(() => prepareCustomerReply({ body: "Olá", internal: true })).toThrow();
    expect(() => prepareCustomerReply({ body: "Olá", author_user_id: "staff" })).toThrow();
    expect(() => prepareCustomerReply({ body: "Olá", ticket_id: "other" })).toThrow();
    expect(() => prepareCustomerReply({ body: " " })).toThrow();
    expect(() => prepareCustomerReply({ body: "x".repeat(4001) })).toThrow();
  });
});
