import type { CommercialContract, ContractSignatureStatus, ContractStatus } from "./types";

type ContractRow = Pick<
  CommercialContract,
  "client_id" | "title" | "contract_number" | "status" | "signature_status"
>;
type ClientName = { trade_name: string | null; legal_name: string | null };

function normalize(value: string) {
  return value
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLocaleLowerCase("pt-BR");
}

export function scopeContracts<T extends ContractRow>(
  contracts: readonly T[],
  organizationId: string | null,
  clientId: string | null,
) {
  const contextId = organizationId ?? clientId;
  return contracts.filter((contract) => contextId === null || contract.client_id === contextId);
}

export function filterContracts<T extends ContractRow>(
  contracts: readonly T[],
  clients: ReadonlyMap<string, ClientName>,
  filters: {
    search: string;
    status: "ALL" | ContractStatus;
    signature: "ALL" | ContractSignatureStatus;
  },
) {
  const query = normalize(filters.search.trim());
  return contracts.filter((contract) => {
    const client = clients.get(contract.client_id);
    const matchesSearch = [
      contract.title,
      contract.contract_number,
      client?.trade_name,
      client?.legal_name,
    ].some((value) => normalize(value ?? "").includes(query));
    return (
      matchesSearch &&
      (filters.status === "ALL" || contract.status === filters.status) &&
      (filters.signature === "ALL" || contract.signature_status === filters.signature)
    );
  });
}

export function summarizeContracts(contracts: readonly ContractRow[]) {
  return {
    total: contracts.length,
    pending: contracts.filter(
      (item) =>
        item.signature_status === "PENDING_CUSTOMER" || item.signature_status === "PENDING_NEROXA",
    ).length,
    signed: contracts.filter((item) => item.signature_status === "SIGNED").length,
    active: contracts.filter((item) => item.status === "ACTIVE").length,
  };
}
