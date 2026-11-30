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
