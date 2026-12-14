// Frozen vocabulary for the V1 negotiated scope. Never edit this list in place;
// a new vocabulary requires a new explicit version and migration.
const LABELS_V1 = {
  assist_textual: "NEROXA Assist textual",
  catalogo: "Catálogo editável",
  central: "Central de pedidos",
  clientes: "Clientes recorrentes",
  cozinha: "Painel de cozinha",
  historico: "Histórico de pedidos",
  loja: "Loja online",
  pdv: "PDV",
  registro_externo: "Registro manual de marketplaces",
  suporte: "Hospedagem, manutenção e suporte",
  tv: "TV de acompanhamento",
} as const;
type Key = keyof typeof LABELS_V1;
const DEPS: Partial<Record<Key, readonly Key[]>> = {
  assist_textual: ["pdv"],
  pdv: ["catalogo", "central"],
  cozinha: ["central"],
  historico: ["central"],
  loja: ["catalogo"],
  registro_externo: ["central"],
  tv: ["central"],
};
export type ScopePayload = { custom_scope?: unknown; custom_scope_version?: unknown };
export type ScopeReview =
  | { kind: "legacy" }
  | { kind: "invalid" }
  | { kind: "custom"; version: 1; keys: Key[]; labels: string[] };
export function reviewScope(payload: ScopePayload): ScopeReview {
  const keys = payload.custom_scope;
  const version = payload.custom_scope_version;
  if (keys == null && version == null) return { kind: "legacy" };
  if (version !== 1 || !Array.isArray(keys) || !keys.length || keys.length > 11)
    return { kind: "invalid" };
  if (
    !Array.from(keys).every(
      (k) => typeof k === "string" && Object.prototype.hasOwnProperty.call(LABELS_V1, k),
    )
  )
    return { kind: "invalid" };
  const ordered = [...new Set(keys as Key[])].sort();
  if (ordered.length !== keys.length || ordered.some((k, i) => k !== keys[i]))
    return { kind: "invalid" };
  if (ordered.some((k) => (DEPS[k] ?? []).some((d) => !ordered.includes(d))))
    return { kind: "invalid" };
  return { kind: "custom", version: 1, keys: ordered, labels: ordered.map((k) => LABELS_V1[k]) };
}
// During review, only the unchanged legacy flow may use existing response/signing RPCs.
export function mayUseLegacyAction(payload: ScopePayload): boolean {
  return reviewScope(payload).kind === "legacy";
}
export type CommercialTerms = ScopePayload & {
  client_id: string;
  plan_id: string;
  system_id: string;
  commercial_model: string;
  billing_period: string;
  currency: string;
  recurring_value: number;
  setup_value: number;
  maintenance_value: number | null;
};
export type AcceptedProposal = CommercialTerms & { id: string; status: string; version: number };
// Laboratory snapshot only; no authorization, signature, or database action.
export function buildContractReview(proposal: AcceptedProposal) {
  const scope = reviewScope(proposal);
  const money = (v: number, min: number) =>
    Number.isFinite(v) &&
    v >= min &&
    v <= 9999999.99 &&
    Math.abs(v * 100 - Math.round(v * 100)) < 0.000001;
  if (
    proposal.status !== "ACCEPTED" ||
    scope.kind !== "custom" ||
    !proposal.id ||
    !proposal.client_id ||
    !proposal.plan_id ||
    !proposal.system_id ||
    !Number.isSafeInteger(proposal.version) ||
    proposal.version < 1 ||
    proposal.commercial_model !== "SUBSCRIPTION" ||
    proposal.billing_period !== "MONTHLY" ||
    proposal.currency !== "BRL" ||
    !money(proposal.recurring_value, 0.01) ||
    !money(proposal.setup_value, 0) ||
    (proposal.maintenance_value !== null && !money(proposal.maintenance_value, 0))
  ) {
    throw new Error("Proposta personalizada inválida ou não aceita.");
  }
  return Object.freeze({
    proposal_id: proposal.id,
    proposal_version: proposal.version,
    client_id: proposal.client_id,
    plan_id: proposal.plan_id,
    system_id: proposal.system_id,
    commercial_model: proposal.commercial_model,
    billing_period: proposal.billing_period,
    currency: proposal.currency,
    recurring_value: proposal.recurring_value,
    setup_value: proposal.setup_value,
    maintenance_value: proposal.maintenance_value,
    custom_scope_version: 1 as const,
    custom_scope: Object.freeze([...scope.keys]),
    custom_scope_labels: Object.freeze([...scope.labels]),
  });
}
