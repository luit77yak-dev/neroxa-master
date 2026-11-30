# Commercial Orders protocol — CLOSED

Reviewed sources (2026-11-30):

- https://www.mercadopago.com.br/developers/pt/reference/online-payments/checkout-pro/get-order/get
- https://www.mercadopago.com.br/developers/pt/docs/checkout-pro-orders/payment-management/status/order-status?scope=prod
- https://www.mercadopago.com.br/developers/pt/docs/checkout-api-orders/payment-management/status/transaction-status

Separate review adapter, synthetic fetcher tests only. No production entrypoint, database grant, credentials or deployment. Sandbox adapter unchanged. Merchant/application and token fingerprint must be independently enrolled; non-test account tags are necessary but not sufficient to authorize production.

The documented order response has created_date and last_updated_date, but no documented immutable payment approval timestamp. Accredited proof deliberately emits ACCREDITED_TIMESTAMP_UNVERIFIED, never a confirmation accepted by SQL. Resolve timestamp via authoritative provider evidence or explicitly reviewed accounting semantics before admission. No invented timestamp, no mapping of last_updated_date to approval. Refund and chargeback shapes are conservative synthetic review fixtures; exact real event payloads and retry/reconciliation policy still require verification. Separate optional chargeback topic not yet wired. Reversals before confirmation and escalation from partial refund to full refund remain manual reconciliation blockers. The live SQL read receipt now exposes the committed payment ID; CI passed for the isolated readback correction (`e79c4e4f84ffd240c6119ca9e63d97ba88268e54`). Master route stays unavailable.

No sandbox E2E replay required. No real payment, provider call, public route, commercial SQL or merge.

## Approval evidence candidate (closed)

- Account money report fields: https://www.mercadopago.com.br/developers/pt/docs/checkout-api-orders/resources/reports/account-money/report-fields
- Report generation: https://www.mercadopago.com.br/developers/pt/docs/checkout-api-orders/resources/reports/account-money/generate

The provider documents SETTLEMENT_DATE as the transaction approval timestamp. Review-only matching requires the exact Orders payment and order identifiers, external reference, merchant, application, currency, gross amount, and SETTLEMENT transaction type. It returns REPORT_APPROVAL_MATCH_REVIEW, never SQL confirmation. A matching synthetic row does not establish report authenticity, completeness, timeliness or identifier compatibility. Authenticated report retrieval, bounded parsing, duplicate/conflict handling, freshness, timestamp bounds and atomic reconciliation remain required before admission. Do not generate a new purchase merely to obtain evidence. A report can lag a webhook; a distinct, independently reviewed operational access policy is needed if immediate access must precede financial timestamp reconciliation. No browser-submitted report proof, report API call, credential, grant or deployment in this change.

## Decision proposal: operational confirmation separate from financial reconciliation

Official Checkout Pro Orders status guidance: https://www.mercadopago.com.br/developers/pt/docs/checkout-pro-orders/payment-management/status/order-status?scope=prod

Official report limitations: https://www.mercadopago.com.br/developers/pt/docs/reports/account-money/introduction

The provider documents processed/accredited as approved and credited and recommends waiting for the Orders webhook before granting access. The account-money report documents SETTLEMENT_DATE as approval time but explicitly states that test-account reports contain no transaction data. Report generation is asynchronous. Therefore, repeating sandbox purchases cannot validate real report-row identity or report latency.

Proposed policy for independent product/finance review (not implemented or admitted): distinguish an authoritative authenticated Orders observation and the local atomic operational confirmation time from the provider's historical approval timestamp. Do not populate approved_at with local time. Entitlement decisions must be serialized with billing, contract, period and reversal checks; do not introduce a second independent activation mechanism. A later authenticated report may reconcile provider approval time without advancing the paid period again. Unknown/mismatched/reversed evidence must remain closed or enter financial review. Define paid_at semantics, migration compatibility, delayed/absent report handling, and receipt/audit invariants explicitly before changing the SQL contract. Existing manual finance and refund controls remain unchanged. No production credential, payment, deployment, grant or new sandbox authorized.

## Operational confirmation SQL candidate (closed)

The owner-only focal SQL now accepts a distinct confirm-observed operation with the explicit ORDERS_PROCESSED_ACCREDITED evidence kind. Existing identity/amount/order/payment checks, shared paid-period transition, locks, audit and hold guards remain. For this path billing paid_at means the local booking time, not the provider's historical approval. The ledger stores observed_at and recorded_paid_at separately from the nullable approved_at; the billing gateway status explicitly indicates reconciliation pending. The UI detail labels the recorded payment date, not provider approval. An authenticated, exact report match may later supply reconcile-approval (ACCOUNT_MONEY_SETTLEMENT_DATE); only the ledger approval metadata, a separate audit and gateway status change. The booking date and paid period do not change. Reversal checks bind to the immutable recorded_paid_at, including before reconciliation. The existing timestamp-bearing synthetic confirmation path is preserved. No runtime grant, new public entry, report retrieval, provider calls, production SQL or deployment. The new evidence kinds are contracts for trusted service orchestration only; strings alone do not authenticate provider evidence. Independent product/finance review of booking semantics, authoritative report authentication, UI/reporting consumer review, concurrency and actual runtime composition remain admission gates.

## Webhook orchestration review (closed)

The review-only handler now composes the existing live protocol proof with fixed read, confirm-observed and reverse operations. No body claims are consumed, no report evidence is accepted from the webhook, no provider approval timestamp is manufactured. Only an exact confirmation or reversal receipt is acknowledged. Unknown or unconfirmed states currently fail closed; distinguish terminal non-payment statuses and provider retry policy before enabling the endpoint. The transaction dependency must verify database identity, role, TLS, scope, receipt and admission before commit; no production transaction implementation, binding, service grant or runtime entry is supplied here. The handler tests use mocked transactions and the real review adapter with synthetic HTTP. Pre-confirmation reversals, stale-read races, durable notification reconciliation and actual provider event shape remain explicit gates. No sandbox replay, production access or deployment.

## Closed PostgreSQL transaction adapter

The review adapter now has a concrete parameterized transaction implementation for the webhook operations only, with a separately authenticated binding verifier dependency, exact current/session role, TLS, bounded timeouts, receipt predicate before commit, admission recheck and rollback/release. The SQL service is SECURITY DEFINER with a fixed search path, session identity and TLS checks and a three-operation allowlist; its ACL remains closed. CI tests the mocked adapter and the isolated SQL denial/ACL boundary, not a remote commercial connection. The binding verifier must be implemented against independently verified Cloudflare configuration before admission; a caller label is not identity evidence. Role creation, least-privilege grant, actual target proof, checkout orchestration, deployment, concurrency and provider retry/reconciliation remain outside this delta. No new role, grant, payment, live SQL or sandbox replay.
