export const MERCADO_PAGO_PROVIDER = "MERCADO_PAGO" as const;

// Browser contract only. No secrets, provider invocation or payment confirmation.
export type GatewayEvent = {
  provider: string;
  eventId: string;
  eventType: string;
  resourceId: string | null;
  payload: Record<string, unknown>;
};

// Reserved for the admitted private billing boundary; not implemented in the browser.
export type GatewayAdapter = {
  provider: typeof MERCADO_PAGO_PROVIDER;
  createCheckout: (input: { subscriptionId: string }) => Promise<{ checkoutUrl: string }>;
  syncSubscription: (externalId: string) => Promise<void>;
};
