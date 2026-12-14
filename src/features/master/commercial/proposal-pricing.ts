export const CUSTOM_FOOD_PLAN_SLUG = "food-personalizado";
export type CustomProposalPricing = { recurring: string; setup: string };
export function parseMoneyBRL(value: string, allowZero: boolean): number {
  const normalized = value.trim();
  if (!/^\d{1,7}(?:[,.]\d{1,2})?$/.test(normalized)) {
    throw new Error(
      "Informe um valor em reais com até duas casas decimais, sem separador de milhar.",
    );
  }
  const [whole, fraction = ""] = normalized.replace(",", ".").split(".");
  const cents = Number(whole) * 100 + Number(fraction.padEnd(2, "0"));
  if (!Number.isSafeInteger(cents) || cents < (allowZero ? 0 : 1)) {
    throw new Error("Valor comercial inválido.");
  }
  return cents / 100;
}
export function resolveCustomPricing(
  plan: {
    slug: string;
    commercial_model: string;
    billing_period: string;
    price_monthly: number | null;
    setup_price: number | null;
  },
  custom?: CustomProposalPricing,
) {
  const personalized = plan.slug === CUSTOM_FOOD_PLAN_SLUG;
  if (personalized && !custom)
    throw new Error("Defina os valores exclusivos do plano Personalizado.");
  if (!personalized && custom)
    throw new Error("Selecione o plano Personalizado para negociar valores.");
  if (!custom)
    return {
      recurringValue:
        plan.commercial_model === "SUBSCRIPTION" ? Number(plan.price_monthly ?? 0) : null,
      setupValue: Number(plan.setup_price ?? 0),
    };
  if (plan.commercial_model !== "SUBSCRIPTION" || plan.billing_period !== "MONTHLY") {
    throw new Error(
      "Condições personalizadas nesta candidata são exclusivas de assinaturas mensais.",
    );
  }
  return {
    recurringValue: parseMoneyBRL(custom.recurring, false),
    setupValue: parseMoneyBRL(custom.setup, true),
  };
}
