import { salesRequest, salesOverview } from "./private-sales-transport";
import type {
  CommercialOverview,
  ProposalStatus,
  ContractStatus,
} from "./types";

const PROPOSAL_TRANSITIONS: Record<ProposalStatus, ProposalStatus[]> = {
  DRAFT: ["SENT", "CANCELLED"],
  SENT: ["NEGOTIATION", "ACCEPTED", "REJECTED", "EXPIRED", "CANCELLED"],
  NEGOTIATION: ["SENT", "ACCEPTED", "REJECTED", "EXPIRED", "CANCELLED"],
  ACCEPTED: [],
  REJECTED: [],
  EXPIRED: [],
  CANCELLED: [],
};

const CONTRACT_TRANSITIONS: Record<ContractStatus, ContractStatus[]> = {
  DRAFT: ["ACTIVE"],
  ACTIVE: ["SUSPENDED", "TERMINATED", "EXPIRED"],
  SUSPENDED: ["ACTIVE", "TERMINATED", "EXPIRED"],
  TERMINATED: [],
  EXPIRED: [],
};

export function isAllowedProposalTransition(current: ProposalStatus, next: ProposalStatus) {
  return current === next || PROPOSAL_TRANSITIONS[current].includes(next);
}

export function isAllowedContractTransition(current: ContractStatus, next: ContractStatus) {
  return current === next || CONTRACT_TRANSITIONS[current].includes(next);
}

export async function loadCommercialOverview(): Promise<CommercialOverview> {
  return salesOverview();
}

export async function createProposal(input: {
  clientId: string;
  planId: string;
  title: string;
  notes?: string | null;
  validUntil?: string | null;
}) {
  const result = await salesRequest("create-proposal", {
    client_id: input.clientId,
    plan_id: input.planId,
    title: input.title.trim(),
    notes: input.notes?.trim() || null,
    valid_until: input.validUntil || null,
  });
  return result.id;
}

export async function updateProposalStatus(id: string, status: ProposalStatus) {
  await salesRequest("transition-proposal", { id, status });
  return true;
}

export async function createContractFromProposal(proposalId: string) {
  const result = await salesRequest("create-contract", { proposal_id: proposalId });
  return result.id;
}

export async function updateContractDraft(input: {
  id: string;
  title: string;
  contractNumber: string | null;
}) {
  await salesRequest("update-contract-draft", {
    id: input.id,
    title: input.title.trim(),
    contract_number: input.contractNumber?.trim() || null,
  });
  return true;
}

export async function sendContractForSignature(id: string) {
  const result = await salesRequest("send-contract", { id });
  return result.id;
}

export async function signContractAsNeroxa(input: { id: string; name: string; role: string }) {
  await salesRequest("sign-contract-neroxa", {
    id: input.id,
    name: input.name.trim(),
    role: input.role.trim(),
  });
  return true;
}

export async function updateContractStatus(id: string, status: ContractStatus) {
  if (status !== "ACTIVE")
    throw new Error("Transição contratual ainda não admitida no canal privado.");
  await salesRequest("activate-contract", { id });
  return true;
}
