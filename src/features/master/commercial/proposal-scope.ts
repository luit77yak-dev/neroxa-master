// Commercial scope identifiers, not runtime permissions. All entries are delivery targets.
export const SCOPE_MODULES = [
  { key: "catalogo", label: "Catálogo editável" },
  { key: "central", label: "Central de pedidos" },
  { key: "clientes", label: "Clientes recorrentes" },
  { key: "cozinha", label: "Painel de cozinha" },
  { key: "historico", label: "Histórico de pedidos" },
  { key: "loja", label: "Loja online" },
  { key: "pdv", label: "PDV" },
  { key: "registro_externo", label: "Registro manual de marketplaces" },
  { key: "assist_textual", label: "NEROXA Assist textual" },
  { key: "suporte", label: "Hospedagem, manutenção e suporte" },
  { key: "tv", label: "TV de acompanhamento" },
] as const;
export type ScopeKey = (typeof SCOPE_MODULES)[number]["key"];
const keys = new Set<string>(SCOPE_MODULES.map((x) => x.key));
const dependencies: Partial<Record<ScopeKey, readonly ScopeKey[]>> = {
  assist_textual: ["pdv"],
  pdv: ["catalogo", "central"],
  cozinha: ["central"],
  tv: ["central"],
  historico: ["central"],
  registro_externo: ["central"],
  loja: ["catalogo"],
};
export function resolveProposalScope(slug: string, input?: unknown): ScopeKey[] | null {
  if (slug !== "food-personalizado") {
    if (input !== undefined) throw new Error("Escopo negociado exclusivo do Personalizado.");
    return null;
  }
  if (!Array.isArray(input) || input.length === 0 || input.length > keys.size)
    throw new Error("Selecione os recursos negociados.");
  if (input.some((key) => typeof key !== "string" || !keys.has(key)))
    throw new Error("Recurso não disponível para negociação nesta versão.");
  const selection = new Set<ScopeKey>(input as ScopeKey[]);
  if (selection.size !== input.length) throw new Error("Recursos duplicados.");
  for (const key of selection) {
    for (const required of dependencies[key] ?? []) {
      if (!selection.has(required)) {
        const name = SCOPE_MODULES.find((m) => m.key === key)?.label ?? key;
        const requirement = SCOPE_MODULES.find((m) => m.key === required)?.label ?? required;
        throw new Error(`${name} requer ${requirement}.`);
      }
    }
  }
  return [...selection].sort();
}
