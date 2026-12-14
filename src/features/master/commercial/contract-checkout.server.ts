import { z } from "zod";

const inputSchema = z.object({ invoiceId: z.string().uuid() }).strict();
const preferenceSchema = z.object({
  id: z.string().min(1),
  external_reference: z.string(),
  sandbox_init_point: z.string().url(),
});

type Claim = {
  reference: string;
  invoiceId: string;
  organizationId: string;
  setupCents: number;
  monthlyCents: number;
  amountCents: number;
  issuedAt: number;
  expiresAt: number;
};

type Reservation =
  | { state: "CLAIMED"; claim: Claim }
  | { state: "READY"; checkoutUrl: string; expiresAt: number }
  | { state: "BLOCKED" };

type Dependencies = {
  accessToken: string;
  notificationUrl: string;
  returnUrl: string;
  allowedCheckoutHosts: readonly string[];
  now: () => number;
  fetchPreference: typeof fetch;
  authenticate: (request: Request, invoiceId: string) => Promise<{ organizationId: string } | null>;
  // Atomically authorize invoice ownership and reserve ONE provider creation.
  // Pending/uncertain reservations must never grant another claim automatically.
  reserve: (invoiceId: string, organizationId: string) => Promise<Reservation>;
  savePreference: (reference: string, providerId: string, checkoutUrl: string) => Promise<void>;
  markUncertain: (reference: string) => Promise<void>;
};

const reply = (status: number, result: string, checkoutUrl?: string) =>
  Response.json(checkoutUrl ? { result, checkoutUrl } : { result }, {
    status,
    headers: { "Cache-Control": "no-store" },
  });

function trustedHttps(value: string, hosts?: readonly string[]) {
  try {
    const url = new URL(value);
    return (
      url.protocol === "https:" &&
      !url.username &&
      !url.password &&
      !url.port &&
      (!hosts || hosts.includes(url.hostname))
    );
  } catch {
    return false;
  }
}

const validCents = (value: number) =>
  Number.isSafeInteger(value) && value >= 0 && value <= 999_999_999_999;

// Unmounted TEST-only candidate. Never deploy with fixture ports or browser credentials.
export function createContractCheckout(deps: Dependencies) {
  return async (request: Request): Promise<Response> => {
    if (request.method !== "POST") return reply(405, "METHOD_NOT_ALLOWED");
    if (
      !deps.accessToken.startsWith("TEST-") ||
      !trustedHttps(deps.notificationUrl) ||
      !trustedHttps(deps.returnUrl) ||
      !deps.allowedCheckoutHosts.length
    ) {
      return reply(503, "NOT_CONFIGURED");
    }

    let reference: string | null = null;
    try {
      const parsed = inputSchema.safeParse(await request.json().catch(() => null));
      if (!parsed.success) return reply(400, "INVALID_REQUEST");
      const actor = await deps.authenticate(request, parsed.data.invoiceId);
      if (!actor?.organizationId) return reply(401, "UNAUTHORIZED");

      const reservation = await deps.reserve(parsed.data.invoiceId, actor.organizationId);
      const now = deps.now();
      if (!Number.isSafeInteger(now)) return reply(503, "INVALID_CLOCK");
      if (reservation.state === "BLOCKED") return reply(409, "REVIEW_REQUIRED");
      if (reservation.state === "READY") {
        if (
          !Number.isSafeInteger(reservation.expiresAt) ||
          reservation.expiresAt <= now ||
          !trustedHttps(reservation.checkoutUrl, deps.allowedCheckoutHosts)
        ) {
          return reply(409, "REVIEW_REQUIRED");
        }
        return reply(200, "READY", reservation.checkoutUrl);
      }

      const claim = reservation.claim;
      reference = claim.reference;
      if (
        claim.invoiceId !== parsed.data.invoiceId ||
        claim.organizationId !== actor.organizationId ||
        !reference.startsWith("neroxa_contract_v1:") ||
        !z.string().uuid().safeParse(reference.slice("neroxa_contract_v1:".length)).success ||
        !validCents(claim.setupCents) ||
        !validCents(claim.monthlyCents) ||
        !validCents(claim.amountCents) ||
        claim.monthlyCents === 0 ||
        claim.setupCents + claim.monthlyCents !== claim.amountCents ||
        !Number.isSafeInteger(claim.issuedAt) ||
        !Number.isSafeInteger(claim.expiresAt) ||
        claim.issuedAt > now ||
        claim.expiresAt <= now
      ) {
        throw new Error("Invalid reservation");
      }
      const items = [
        { title: "Implantação NEROXA", unit_price: claim.setupCents / 100 },
        { title: "Primeira mensalidade NEROXA", unit_price: claim.monthlyCents / 100 },
      ]
        .filter((item) => item.unit_price > 0)
        .map((item) => ({ ...item, quantity: 1, currency_id: "BRL" }));

      // One attempt only. A timeout may hide a successful provider creation.
      const endpoint = "https://api.mercadopago.com/checkout/preferences";
      const response = await deps.fetchPreference(endpoint, {
        method: "POST",
        redirect: "error",
        headers: {
          Authorization: `Bearer ${deps.accessToken}`,
          "Content-Type": "application/json",
        },
        signal: AbortSignal.timeout(8000),
        body: JSON.stringify({
          items,
          external_reference: reference,
          notification_url: deps.notificationUrl,
          back_urls: {
            success: deps.returnUrl,
            failure: deps.returnUrl,
            pending: deps.returnUrl,
          },
          expires: true,
          expiration_date_from: new Date(claim.issuedAt).toISOString(),
          expiration_date_to: new Date(claim.expiresAt).toISOString(),
        }),
      });
      if (!response.ok) throw new Error("Provider creation uncertain");
      const preference = preferenceSchema.parse(await response.json());
      if (
        preference.external_reference !== reference ||
        !trustedHttps(preference.sandbox_init_point, deps.allowedCheckoutHosts)
      ) {
        throw new Error("Invalid provider response");
      }
      await deps.savePreference(reference, preference.id, preference.sandbox_init_point);
      return reply(200, "READY", preference.sandbox_init_point);
    } catch {
      if (reference !== null) {
        // Port must be monotonic: never overwrite a successfully persisted READY.
        await deps.markUncertain(reference).catch(() => undefined);
      }
      return reply(503, "REVIEW_REQUIRED");
    }
  };
}
