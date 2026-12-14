import { describe, expect, it } from "vitest";
import { filterContracts, scopeContracts, summarizeContracts } from "./contract-overview";

const rows = [
  {
    client_id: "org-a",
    title: "Implantação",
    contract_number: "NRX-001",
    status: "DRAFT",
    signature_status: "PENDING_CUSTOMER",
  },
  {
    client_id: "org-a",
    title: "Food",
    contract_number: null,
    status: "ACTIVE",
    signature_status: "SIGNED",
  },
  {
    client_id: "org-b",
    title: "Food",
    contract_number: "NRX-003",
    status: "DRAFT",
    signature_status: "PENDING_NEROXA",
  },
  {
    client_id: "org-b",
    title: "Legado",
    contract_number: null,
    status: "ACTIVE",
    signature_status: "NOT_SENT",
  },
] as const;

const clients = new Map([
  ["org-a", { trade_name: "Pizzaria São João", legal_name: "Empresa A" }],
  ["org-b", { trade_name: null, legal_name: "Empresa B" }],
]);
const all = { search: "", status: "ALL", signature: "ALL" } as const;

describe("contract overview", () => {
  it("prioritizes organization context over client context", () => {
    expect(scopeContracts(rows, "org-a", "org-b")).toEqual(rows.slice(0, 2));
  });

  it("falls back to client context and returns no unrelated rows", () => {
    expect(scopeContracts(rows, null, "org-b")).toEqual(rows.slice(2));
    expect(scopeContracts(rows, "missing", null)).toEqual([]);
    expect(scopeContracts(rows, null, null)).toEqual(rows);
  });

  it("searches customer names, titles and numbers without accents or case", () => {
    expect(filterContracts(rows, clients, { ...all, search: " SAO JOAO " })).toEqual(
      rows.slice(0, 2),
    );
    expect(filterContracts(rows, clients, { ...all, search: "implantacao" })).toEqual([rows[0]]);
    expect(filterContracts(rows, clients, { ...all, search: "nrx-003" })).toEqual([rows[2]]);
    expect(filterContracts(rows, clients, { ...all, search: "empresa b" })).toEqual(rows.slice(2));
  });

  it("combines independent filters without expanding the current scope", () => {
    const scoped = scopeContracts(rows, "org-a", null);
    expect(
      filterContracts(scoped, clients, {
        search: "food",
        status: "ACTIVE",
        signature: "SIGNED",
      }),
    ).toEqual([rows[1]]);
    expect(filterContracts(scoped, clients, { ...all, signature: "PENDING_NEROXA" })).toEqual([]);
  });

  it("keeps active and signed counts independent, including legacy records", () => {
    expect(summarizeContracts(rows)).toEqual({ total: 4, pending: 2, signed: 1, active: 2 });
    expect(summarizeContracts([])).toEqual({ total: 0, pending: 0, signed: 0, active: 0 });
  });

  it("handles missing client metadata", () => {
    expect(filterContracts(rows, new Map(), all)).toEqual(rows);
    expect(filterContracts(rows, new Map(), { ...all, search: "inexistente" })).toEqual([]);
  });
});
