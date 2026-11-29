import { supabase } from "@/integrations/supabase/client";
import type { NeroxaPlatformRole } from "@/features/master/clients/services";

type Row = Record<string, unknown>;
type Operation =
  | "access"
  | "instances"
  | "read"
  | "theme"
  | "save-category"
  | "delete-category"
  | "save-product"
  | "delete-product"
  | "save-group";

type Result = {
  active: boolean;
  role: NeroxaPlatformRole | null;
  instances: Row[];
  categories: Row[];
  products: Row[];
  addon_groups: Row[];
  addons: Row[];
  product_addon_groups: Row[];
  storefront_theme: string | null;
};
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function record(value: unknown): Row {
  if (!value || typeof value !== "object" || Array.isArray(value))
    throw new Error("Resposta comercial inválida.");
  return value as Row;
}

function rows(value: unknown): Row[] {
  if (!Array.isArray(value) || value.length > 1000) throw new Error("Lista comercial inválida.");
  return value.map(record);
}

/**
 * No generic SQL/table/RPC proxy. The Worker must verify Auth, Access and store scope.
 * All mutations must commit the database audit atomically before returning a receipt.
 */
export async function commercialCatalogRequest(operation: Operation, input: Row): Promise<Result> {
  if (typeof window === "undefined" || window.location.protocol !== "https:")
    throw new Error("Origem comercial privada necessária.");
  const scoped = operation !== "access" && operation !== "instances";
  if (scoped && !UUID.test(String(input.instance_id))) throw new Error("Loja inválida.");
  const { data, error } = await supabase.auth.getSession();
  if (error || !data.session?.access_token) throw new Error("Sessão administrativa necessária.");
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  const nonce = Array.from(bytes, (v) => v.toString(16).padStart(2, "0")).join("");
  const response = await fetch("/api/commercial/master/catalog/" + operation, {
    method: "POST",
    credentials: "same-origin",
    redirect: "error",
    cache: "no-store",
    headers: {
      "Content-Type": "application/json",
      Authorization: "Bearer " + data.session.access_token,
      "X-Neroxa-Request-Nonce": nonce,
    },
    body: JSON.stringify(input),
    signal: AbortSignal.timeout(20000),
  });
  if (!response.ok) {
    if (operation === "access") {
      const code = response.headers.get("X-Neroxa-Diagnostic") ?? "";
      const diagnostic = /^[A-Z][A-Z0-9_]{2,40}$/.test(code) ? ` / ${code}` : "";
      throw new Error(
        `Acesso administrativo não confirmado (HTTP ${response.status}${diagnostic}).`,
      );
    }
    throw new Error("Operação comercial não confirmada. Atualize antes de repetir.");
  }
  const result = record(await response.json());
  const empty: Result = {
    active: false,
    role: null,
    instances: [],
    categories: [],
    products: [],
    addon_groups: [],
    addons: [],
    product_addon_groups: [],
    storefront_theme: null,
  };
  if (operation === "access") {
    const role = result.role;
    const knownRoles = ["SUPER_ADMIN", "ADMIN", "FINANCE", "SUPPORT"];
    if (typeof result.active !== "boolean") throw new Error("Acesso inválido.");
    if (role !== null && !knownRoles.includes(String(role))) throw new Error("Acesso inválido.");
    return { ...empty, active: result.active, role: role as NeroxaPlatformRole | null };
  }
  if (operation === "instances") {
    const instances = rows(result.instances);
    const invalid = instances.some(
      (row) => !UUID.test(String(row.id)) || row.status === "ARCHIVED",
    );
    if (invalid) throw new Error("Instâncias inválidas.");
    return { ...empty, instances };
  }
  if (result.instance_id !== input.instance_id) throw new Error("Resposta fora da loja.");
  if (operation === "read") {
    const categories = rows(result.categories);
    const products = rows(result.products);
    if ([...categories, ...products].some((row) => row.instance_id !== input.instance_id))
      throw new Error("Catálogo fora da loja.");
    const theme = result.storefront_theme;
    if (theme !== null && typeof theme !== "string") throw new Error("Tema inválido.");
    const addon_groups = rows(result.addon_groups);
    const addons = rows(result.addons);
    const product_addon_groups = rows(result.product_addon_groups);
    const groups = new Set(addon_groups.map((g) => g.id));
    const productIds = new Set(products.map((p) => p.id));
    if (
      addon_groups.some((g) => g.instance_id !== input.instance_id) ||
      addons.some((a) => !groups.has(a.group_id)) ||
      product_addon_groups.some((l) => !groups.has(l.group_id) || !productIds.has(l.product_id))
    )
      throw new Error("Grupo ou vínculo fora da loja.");
    return {
      ...empty,
      categories,
      products,
      addon_groups,
      addons,
      product_addon_groups,
      storefront_theme: theme,
    };
  }
  if (result.committed !== true || !UUID.test(String(result.audit_id)))
    throw new Error("Mutação não confirmada.");
  return empty;
}
