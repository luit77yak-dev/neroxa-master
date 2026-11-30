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

## Sandbox Worker orchestration

The review-only worker now composes the test adapter and closed persistence boundary. Checkout is pinned to one synthetic billing ID, one Access subject and one merchant, with no browser payload; it reserves and claims before the external POST and attaches the preference before returning the sandbox URL. Webhook trusts only the signed notification and authoritative payment GET, and writes only the TEST ledger. Both surfaces require distinct TLS database identities, an uncached dedicated binding and independent version admission before every transaction and commit. No deployed configuration, URL, login or grant is included. The mock orchestration tests exercise ordering, failure/replay and revocation. Checkout and webhook require separate reviewed bundles; the short permit is supervised-test only. Actual provider retries, notification shapes, credential compatibility and isolated synthetic database connection remain unverified. Production adapter and refunds remain closed.

## Account onboarding and credential compatibility

The current Mercado Pago documentation states that the automatically generated Checkout Pro test seller can have an APP_USR access token. A token prefix is therefore not proof of environment. The current adapter deliberately rejects that prefix: this is a real compatibility blocker, not permission to loosen the guard. Before any POST, independently verify the test seller identity and credential provenance in the Test section of the application, bind the verified test merchant in the review, and validate the provider's actual response and URL semantics. Do not accept a production-account credential as a fallback. See [official test accounts documentation](https://www.mercadopago.com.br/developers/pt/docs/checkout-pro-preferences/test-accounts) and [integration tests](https://www.mercadopago.com.br/developers/pt/docs/checkout-pro-preferences/integration-test/introduction).

The operator may now create or reuse the NEROXA Checkout Pro application (Preferences API), identify its automatically generated test buyer and seller, and confirm creation without sharing tokens, passwords or screenshots of credentials. Do not configure a production webhook, make a purchase, grant a live database role or activate a Worker. Real sandbox test requires an isolated synthetic PostgreSQL target with TLS, two reviewed service identities, independent short permits and an explicit callback URL. No commercial database fallback. No LAB reactivation. Verify available no-cost infrastructure before provisioning. Keep the old commercial checkout closed until independent review.

## Orders API migration

The application uses Checkout Pro Orders, not legacy Preferences. Added a closed Orders protocol candidate using POST /v1/orders, GET /v1/orders/{id}, a durable intent UUID for idempotency, order-scoped HMAC and merchant/application binding. The documented test order prefix and BRL checkout redirect are checked. This is observation-only; the old preference worker is not a usable Orders worker. The private ledger still requires order/payment identifier and timestamp semantics migration. No deployment or provider call. Test-token provenance must be independently verified; current documentation has conflicting credential guidance. The new module rejects APP_USR and requires a SHA256 pin of the reviewed TEST token. Real response shapes and signature normalization need sandbox confirmation.

## Orders sandbox ledger and Worker

Added the closed Orders-specific TEST ledger and orchestration. Order and payment references have separate uniqueness constraints; observed_at is database observation time, never fabricated payment approval time. The service has distinct role names and a dedicated binding, no production mode or public finance writes. Existing Preferences implementation is retained as historical evidence, not deployed. Actual Orders credential, callback and response shape must be validated with an isolated test target and separately admitted artifacts. No live Orders payment confirmation or automatic commercial activation is implemented.

## Isolated target binding

The admission project remains the authority namespace; the Orders DB target is independently pinned to the sandbox and synthetic billing UUID. Before calling the service, the Worker must read the exact identity marker from the database, using the dedicated role over TLS. The marker is installed exclusively in the synthetic sandbox and grants no table access. The two Hyperdrives use separate service users and the same CA in verify-full mode, caching off, origin limit 5. Live Hyperdrive runtime testing is still required.

## Remote Hyperdrive receipt and credential guard

The reviewed commit 509c635437af3ae2253a5c0009076de7ac5c632e passed both sandbox Hyperdrives through a closed, expiring scheduled Worker on 2026-11-29 (GitHub Actions run 46318771414, job 141521750173). The receipt confirms TLS, target marker, separate identities, service-only ACL and read-only transactions. Cron and Worker were removed. No payment or business mutation occurred. Do not rerun this infrastructure gate for an adapter-only change.

The Orders adapter now accepts the documented APP_USR format only with an exact credential SHA-256 pin and a successful authenticated GET to the fixed Mercado Libre users/me endpoint: exact reviewed seller ID, site MLB and test_user tag. The checkout verifies this before reserving any sandbox intent; the webhook verifies the notification signature before any provider request. Application binding, order ID prefix, exact amount, sandbox target and version admission remain mandatory. The user reported a successful test-seller identity read; the full application ID and replacement of the previously exposed test credential still require confirmation before real sandbox execution. No real token, active entry configuration or admission is included.

## Reviewed closed staging — Orders sandbox

The test seller and application are pinned to 3889434290 and 3706809251080376; the renewed token's SHA-256 is pinned, not the token. The existing Access operator is isolated in a dedicated 15-minute Access application for the checkout hostname. The webhook will require its own HMAC secret, not an Access login. The two Worker names and their separate verified Hyperdrives are fixed. The staging job builds both bundles before any cloud write, verifies the archived authority modules, and creates only new closed Workers with no routes, previews, schedules, credentials or active permit. It refuses to overwrite an existing name; inspect partial staging rather than blindly rerunning. No commercial resource changes. No payment. No new paid product.

Dispatch orders-stage only as dev-luizt5 after exact PR #101 review, using a temporary scoped NEROXA_ORDERS_STAGE_TOKEN (Workers Scripts Edit, Account Settings Read, Access Apps and Policies Read; User Details Read only if required by Wrangler). Once closed staging passes, configure the test access token directly in the two Workers, configure the HMAC secret only in the webhook Worker, re-read the actual version IDs and verify the exact Access policy before enabling any URL. Secret changes create new version IDs. The authority must sign those exact version IDs and artifact IDs for the specific host and a maximum 15-minute window. No permit creation or route enablement occurs in this workflow. Revoke the temporary stage token after the closed staging. Remove both sandbox Workers and the temporary Access application after the supervised integration test.

The entry obtains a deadline from the D1 record but never trusts it without the original Ed25519 verifier. A private checkout landing page is available only after Access and admission. The public webhook route remains closed until explicitly enabled. Redirects from the provider are rejected without following them. The checkout does not require the webhook secret. All provider and database mutations remain confined to the synthetic ledger. Actual external response shape and webhook receipt are not yet proven.

## Replacement application (closed restaging)

The original closed staging passed in run 46339867119. The operator subsequently registered a replacement Checkout Pro test application and reported HTTP 200, the same Brazilian test seller, and a new credential fingerprint. The newly reviewed configuration pins application 441409778419861 and the new credential fingerprint. The restage accepts only the two observed closed baseline versions and the existing token secret names; it does not read secret values, create another Worker, or admit a version. Both builds must pass before any upload. Unexpected version, URL, or secret metadata stops the workflow. Inspect partial results instead of retrying. Existing token values are not proof of the new credential. After restaging, replace the Access Token in each Worker with the newly validated TEST credential and configure the webhook HMAC secret only in the webhook Worker. Then inspect both new exact version IDs, review admission and explicitly authorize the test window. No production, Master, Food, LAB or PostgreSQL changes. The original application receipt is historical, not a current credential authorization.
