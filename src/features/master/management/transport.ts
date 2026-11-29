import { supabase } from "@/integrations/supabase/client";
import type { NeroxaProduct, NeroxaProductPlan } from "@/features/master/products/types";
import type { NeroxaSystem } from "@/features/master/systems/services";
import type { NeroxaPlanFeature } from "@/features/master/subscriptions/services";

type RawPlan = {
  id: string;
  name: string;
  slug: string;
  description: string | null;
  system_id: string | null;
  price_monthly: number;
  setup_price: number;
  billing_period: "MONTHLY" | "YEARLY" | "ONE_TIME";
  commercial_model: "SUBSCRIPTION" | "PERMANENT";
  maintenance_price: number | null;
  active: boolean;
};
type Snapshot = {
  plans: RawPlan[];
  products: NeroxaProduct[];
  systems: NeroxaSystem[];
  links: NeroxaProductPlan[];
  features: NeroxaPlanFeature[];
};
type Operation =
  | "snapshot"
  | "save-plan"
  | "save-product"
  | "save-system"
  | "delete-plan"
  | "delete-product"
  | "delete-system";
const uuid = (x: unknown): x is string =>
  typeof x === "string" &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[a-f0-9]{12}$/i.test(x);
const row = (x: unknown): x is Record<string, unknown> =>
  x !== null && typeof x === "object" && !Array.isArray(x);
async function request(operation: Operation, input: Record<string, unknown> = {}) {
  if (typeof window === "undefined" || window.location.protocol !== "https:")
    throw new Error("Origem privada necessária.");
  const { data, error } = await supabase.auth.getSession();
  if (error || !data.session?.access_token) throw new Error("Sessão administrativa necessária.");
  const nonce = Array.from(crypto.getRandomValues(new Uint8Array(32)), (x) =>
    x.toString(16).padStart(2, "0"),
  ).join("");
  const response = await fetch("/api/commercial/master/management/" + operation, {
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
  if (!response.ok)
    throw new Error(
      "Catálogo comercial não confirmado (HTTP " +
        response.status +
        "). Atualize antes de repetir.",
    );
  const result: unknown = await response.json();
  if (!row(result)) throw new Error("Resposta inválida.");
  if (operation === "snapshot") {
    for (const key of ["plans", "products", "systems", "links", "features"]) {
      const items = result[key];
      if (!Array.isArray(items) || items.length > 1000 || !items.every((x) => row(x) && uuid(x.id)))
        throw new Error("Catálogo incompleto.");
    }
  } else if (
    !uuid(result.id) ||
    !uuid(result.audit_id) ||
    result.committed !== true ||
    (input.id != null && result.id !== input.id)
  ) {
    throw new Error("Mutação não confirmada. Atualize antes de repetir.");
  }
  return result;
}
export async function loadManagementSnapshot() {
  return (await request("snapshot")) as unknown as Snapshot;
}
export async function saveManagementPlan(input: Record<string, unknown>) {
  return request("save-plan", input);
}
export async function saveManagementProduct(input: Record<string, unknown>) {
  return request("save-product", input);
}
export async function saveManagementSystem(input: Record<string, unknown>) {
  return request("save-system", input);
}
export async function deleteManagement(kind: "plan" | "product" | "system", id: string) {
  return request(("delete-" + kind) as Operation, { id });
}
