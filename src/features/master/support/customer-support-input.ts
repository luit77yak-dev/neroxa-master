import { z } from "zod";

// Candidate request contract only. Identity and permissions must be resolved on the server.
export const customerSupportCategories = [
  "GENERAL",
  "TECHNICAL",
  "BILLING",
  "SETUP",
  "ORDERS",
] as const;

export const customerTicketInput = z
  .object({
    subject: z.string().trim().min(5).max(120),
    description: z.string().trim().min(10).max(4000),
    category: z.enum(customerSupportCategories),
    operationBlocked: z.boolean(),
  })
  .strict();

export const customerReplyInput = z
  .object({
    body: z.string().trim().min(1).max(4000),
  })
  .strict();

export type CustomerTicketInput = z.infer<typeof customerTicketInput>;
export type CustomerReplyInput = z.infer<typeof customerReplyInput>;

// Customer-reported impact is not an authorization to set staff priority.
export function prepareCustomerTicket(input: unknown) {
  return customerTicketInput.parse(input);
}

export function prepareCustomerReply(input: unknown) {
  return customerReplyInput.parse(input);
}
