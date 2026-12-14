import { describe, expect, it } from "vitest";
import { renderContractV1Draft } from "./contract-v1-preview";
import { promissaoProposalNotes } from "./custom-commercial-transport";

const terms = {
  client_id: "org-a",
  plan_id: "plan-a",
  system_id: "food",
  commercial_model: "SUBSCRIPTION",
  billing_period: "MONTHLY",
  currency: "BRL",
  maintenance_value: null,
  setup_value: 149.9,
  recurring_value: 79.9,
} as const;
const proposal = { ...terms, id: "proposal-a", status: "ACCEPTED" } as const;
const contract = {
  ...terms,
  proposal_id: proposal.id,
  status: "DRAFT",
  signature_status: "NOT_SENT",
  contract_number: "NRX-001",
  title: "Food Essencial",
  public_signature_token: "SECRET_TEST_TOKEN",
} as const;
const client = { id: "org-a", legal_name: "Cliente fictício", trade_name: null };

describe("V1 internal contract preview", () => {
  it("renders the five review sections and frozen values", () => {
    const html = renderContractV1Draft(contract, proposal, client);
    expect(html.match(/<section class="page">/g)).toHaveLength(5);
    expect(html).toContain("229,80");
    expect(html).toContain("149,90");
    expect(html).toContain("79,90");
    expect(html).toContain("7. Proteção de dados e confidencialidade");
    expect(html).toContain("11. Condições específicas");
    expect(html).toContain("MINUTA INTERNA");
    expect(html).toContain("[PENDENTE]");
    expect(html).not.toContain("SECRET_TEST_TOKEN");
  });

  it("escapes dynamic text and disallows active content", () => {
    const injected = '<script>alert("x")</script>';
    const html = renderContractV1Draft({ ...contract, title: injected }, proposal, {
      ...client,
      legal_name: "<img src=x onerror=alert(1)>",
    });
    expect(html).not.toContain("<script>");
    expect(html).not.toContain("<img");
    expect(html).toContain("&lt;script&gt;");
    expect(html).toContain("default-src 'none'");
  });

  it("rejects mismatched client, prices and signed records", () => {
    expect(() => renderContractV1Draft(contract, proposal, { ...client, id: "org-b" })).toThrow();
    expect(() =>
      renderContractV1Draft({ ...contract, setup_value: 1 }, proposal, client),
    ).toThrow();
    expect(() =>
      renderContractV1Draft({ ...contract, signature_status: "SIGNED" }, proposal, client),
    ).toThrow();
  });
});

describe("V1.1 deferred commercial draft", () => {
  const scope = { custom_scope: ["catalogo", "central", "pdv"], custom_scope_version: 1 };
  const accepted = { ...proposal, ...scope, recurring_value: 99.9, notes: promissaoProposalNotes };
  const draft = { ...contract, ...scope, recurring_value: 99.9 };

  it("preserves negotiated modules and never bundles the first monthly charge", () => {
    const html = renderContractV1Draft(draft, accepted, client);
    expect(html).toContain("149,90");
    expect(html).toContain("99,90");
    expect(html).toContain("Catálogo editável");
    expect(html).toContain("Mensalidade somente após aceite operacional");
    expect(html).toContain("confirmação expressa documentada");
    expect(html).toContain("Vencimento inicial: implantação na entrega documentada");
    expect(html).toContain("aceite operacional expresso e documentado");
    expect(html).not.toContain("vencimento a definir");
    expect(html).not.toContain("249,80");
    expect(html).not.toContain("Na ausência de manifestação");
    expect(html).not.toContain("primeiro pagamento será uma cobrança única");
  });

  it("does not infer delivery terms for another deferred agreement", () => {
    const html = renderContractV1Draft(draft, { ...accepted, notes: "Outro acordo" }, client);
    expect(html).toContain("vencimento a definir");
    expect(html).not.toContain("Vencimento inicial: implantação na entrega documentada");
    expect(html).not.toContain("249,80");
  });

  it("rejects missing or divergent scope", () => {
    expect(() => renderContractV1Draft(draft, proposal, client)).toThrow();
    const changed = { ...draft, custom_scope: ["catalogo", "central"] };
    expect(() => renderContractV1Draft(changed, accepted, client)).toThrow();
  });
});
