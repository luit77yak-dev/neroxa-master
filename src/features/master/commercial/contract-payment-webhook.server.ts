import { z } from "zod";
import { reviewInvoicePayment } from "./invoice-payment-review";

type Invoice = Parameters<typeof reviewInvoicePayment>[0];
type Intent = Parameters<typeof reviewInvoicePayment>[1];
type Payment = Parameters<typeof reviewInvoicePayment>[2];

const referencePrefix = "neroxa_contract_v1:";
const providerId = z.union([z.string().regex(/^\d{1,30}$/), z.number().int().positive().safe()]);
const providerResponse = z.object({
  id: providerId,
  collector_id: providerId,
  live_mode: z.boolean(),
  external_reference: z.string(),
  currency_id: z.string(),
  transaction_amount: z.number().finite().positive(),
  transaction_amount_refunded: z.number().finite().nonnegative(),
  status: z.string(),
  status_detail: z.string(),
  date_approved: z.string().datetime({ offset: true }).nullable(),
});

type Dependencies = {
  secret: string;
  accessToken: string;
  environment: "TEST" | "LIVE";
  collectorId: string;
  now: () => number;
  fetchPayment: typeof fetch;
  loadBinding: (reference: string) => Promise<{ invoice: Invoice; intent: Intent } | null>;
  // Implementation must lock and revalidate all inputs in the same transaction.
  reconcile: (reference: string, payment: Payment) => Promise<"RECORDED" | "ALREADY_RECORDED">;
};

const reply = (status: number, result: string) =>
  new Response(JSON.stringify({ result }), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });

async function verifyNotification(request: Request, secret: string, now: number) {
  const ids = new URL(request.url).searchParams.getAll("data.id");
  const requestId = request.headers.get("x-request-id") ?? "";
  const signature = request.headers.get("x-signature") ?? "";
  const match = signature.match(/^ts=(\d{10}|\d{13}),\s*v1=([a-fA-F0-9]{64})$/);
  if (
    ids.length !== 1 ||
    !/^\d{1,30}$/.test(ids[0]) ||
    !/^[a-zA-Z0-9_-]{1,128}$/.test(requestId) ||
    !match ||
    !Number.isSafeInteger(now)
  ) {
    return null;
  }
  const [, ts, hex] = match;
  const timestamp = Number(ts) * (ts.length === 10 ? 1000 : 1);
  // Candidate policy: five-minute skew; must be checked against provider retries.
  if (Math.abs(now - timestamp) > 300_000) return null;
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey(
    "raw",
    encoder.encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["verify"],
  );
  const bytes = Uint8Array.from(hex.match(/../g)!, (part) => parseInt(part, 16));
  const manifest = `id:${ids[0]};request-id:${requestId};ts:${ts};`;
  const valid = await crypto.subtle.verify("HMAC", key, bytes, encoder.encode(manifest));
  return valid ? ids[0] : null;
}

// Unmounted server handler candidate. Never invoke from browser code.
// Does not create a payment, mutate a legacy checkout, or expose provider data.
export function createContractPaymentWebhook(deps: Dependencies) {
  return async (request: Request): Promise<Response> => {
    if (request.method !== "POST") return reply(405, "METHOD_NOT_ALLOWED");
    if (!deps.secret.trim() || !deps.accessToken.trim() || !deps.collectorId.trim()) {
      return reply(503, "NOT_CONFIGURED");
    }

    try {
      const paymentId = await verifyNotification(request, deps.secret, deps.now());
      if (!paymentId) return reply(401, "INVALID_NOTIFICATION");

      // Never trust status, amount or organization from the notification body.
      const response = await deps.fetchPayment(
        `https://api.mercadopago.com/v1/payments/${paymentId}`,
        {
          method: "GET",
          headers: { Authorization: `Bearer ${deps.accessToken}` },
          redirect: "error",
          signal: AbortSignal.timeout(8000),
        },
      );
      if (!response.ok) return reply(503, "PROVIDER_UNAVAILABLE");
      const raw = providerResponse.parse(await response.json());
      if (
        String(raw.id) !== paymentId ||
        String(raw.collector_id) !== deps.collectorId ||
        raw.live_mode !== (deps.environment === "LIVE")
      ) {
        return reply(422, "PROVIDER_BINDING_MISMATCH");
      }
      if (!raw.external_reference.startsWith(referencePrefix)) {
        return reply(200, "IGNORED_NON_CONTRACT_PAYMENT");
      }
      const referenceId = raw.external_reference.slice(referencePrefix.length);
      if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(referenceId)) {
        return reply(422, "INVALID_CONTRACT_REFERENCE");
      }
      const amountCents = Math.round(raw.transaction_amount * 100);
      if (!Number.isSafeInteger(amountCents) || amountCents / 100 !== raw.transaction_amount) {
        return reply(422, "INVALID_AMOUNT");
      }
      const payment: Payment = {
        id: paymentId,
        externalReference: raw.external_reference,
        currency: raw.currency_id,
        amountCents,
        status: raw.status.toUpperCase(),
        environment: deps.environment,
        collectorId: String(raw.collector_id),
        approvedAt: raw.date_approved === null ? null : Date.parse(raw.date_approved),
      };
      const binding = await deps.loadBinding(payment.externalReference);
      if (!binding) return reply(409, "BINDING_NOT_AVAILABLE");
      if (raw.transaction_amount_refunded !== 0 || raw.status_detail !== "accredited") {
        return reply(409, "MANUAL_REVIEW_REQUIRED");
      }
      const review = reviewInvoicePayment(binding.invoice, binding.intent, payment);
      if (review === "REVIEW_NON_APPROVED") return reply(409, "MANUAL_REVIEW_REQUIRED");
      // Even replay must be confirmed by the transactional repository.
      const result = await deps.reconcile(payment.externalReference, payment);
      return reply(200, result);
    } catch {
      // No raw error, secret, payment payload or customer details in HTTP responses.
      return reply(503, "RETRY_OR_REVIEW");
    }
  };
}
