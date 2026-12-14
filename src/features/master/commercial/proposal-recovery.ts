import { z } from "zod";

const proposalIdSchema = z.string().uuid();

export function proposalRecoveryId(search: string) {
  const ids = new URLSearchParams(search).getAll("customId");
  if (!ids.length) return undefined;
  if (ids.length !== 1) return null;
  const parsed = proposalIdSchema.safeParse(ids[0]);
  return parsed.success ? parsed.data : null;
}

export function proposalRecoveryPath(id: string) {
  return "/master-recovery?customId=" + encodeURIComponent(proposalIdSchema.parse(id));
}

export function proposalAccessPath(id: string) {
  return "/proposta-publica?customId=" + encodeURIComponent(proposalIdSchema.parse(id));
}

export function contractAccessPath(id: string) {
  return "/assinar-contrato?customId=" + encodeURIComponent(proposalIdSchema.parse(id));
}
