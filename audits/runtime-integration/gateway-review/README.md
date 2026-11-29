# Mercado Pago protocol candidate — CLOSED

Official references:

- https://www.mercadopago.com.br/developers/pt/reference/online-payments/checkout-pro-preferences/create-preference/post
- https://www.mercadopago.com.br/developers/pt/docs/checkout-pro-preferences/payment-notifications
- https://www.mercadopago.com.br/developers/pt/docs/checkout-pro-preferences/integration-test/test-purchases

This is a server-only, TEST-credential protocol adapter with synthetic CI tests, not
a deployed checkout or webhook endpoint. It never marks a billing record paid.
Only explicitly reserved billing intents can be used; no browser-provided price.
The provider's sandbox URL is required; the production URL is never substituted.
The narrow signature parser requires all documented manifest fields, a payment
notification and a fresh timestamp (five minutes, seconds or milliseconds).
Real notification shapes and test credential/collector compatibility need sandbox
homologation. Delayed deliveries need an admitted reconciliation process.

Remaining integration work (must not be bypassed):

1. Closed SQL intent reservation bound to signed contract, subscription, invoice,
   currency, frozen amount, merchant and test/production environment; persistent
   idempotency and unique provider payment binding.
2. Separate administrative create-preference and server webhook identities, exact
   SQL/ACL review, admission, fixed callback origin, redacted audit.
3. Persist preference only after authoritative reservation. Ambiguous POST result
   requires provider lookup/reconciliation, never an unconditional retry.
4. Atomic payment confirmation and billing period advancement through shared
   financial rules. Replays/out-of-order events, refunds and chargebacks must not
   reactivate or double-credit a subscription. No simulated proof in production.
5. Independently verify sandbox credentials and end-to-end test before real money.
   Legacy deployed Edge Function status is not known; do not invoke or enable it.

The old browser route now displays an unavailable message instead of invoking the
unreviewed Edge Function. It remains outside the protected SSR allowlist.

## Persistence follow-up

The closed SQL in `sql-focal/gateway-intent-boundary.sql` now reserves one intent per billing record and mode, derives the amount from the signed contract, claims preference creation exactly once, attaches the provider preference, and stores a unique payment reference per environment. Sandbox confirmation updates only the private test ledger. A separate production-only synthetic fixture exercises atomic public billing/subscription update and audit, then rolls it back. No production transport, credentials or role grants exist. The SQL functions implement matching payment-period predicates; consolidation with the manual payment core, concurrency and legacy ACL validation remain necessary before admission. Ambiguous preference recovery and refund handling remain closed.
