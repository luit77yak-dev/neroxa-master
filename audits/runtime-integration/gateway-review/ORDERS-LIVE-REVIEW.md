# Commercial Orders protocol — CLOSED

Reviewed sources (2026-11-30):

- https://www.mercadopago.com.br/developers/pt/reference/online-payments/checkout-pro/get-order/get
- https://www.mercadopago.com.br/developers/pt/docs/checkout-pro-orders/payment-management/status/order-status?scope=prod
- https://www.mercadopago.com.br/developers/pt/docs/checkout-api-orders/payment-management/status/transaction-status

Separate review adapter, synthetic fetcher tests only. No production entrypoint, database grant, credentials or deployment. Sandbox adapter unchanged. Merchant/application and token fingerprint must be independently enrolled; non-test account tags are necessary but not sufficient to authorize production.

The documented order response has created_date and last_updated_date, but no documented immutable payment approval timestamp. Accredited proof deliberately emits ACCREDITED_TIMESTAMP_UNVERIFIED, never a confirmation accepted by SQL. Resolve timestamp via authoritative provider evidence or explicitly reviewed accounting semantics before admission. No invented timestamp, no mapping of last_updated_date to approval. Refund and chargeback shapes are conservative synthetic review fixtures; exact real event payloads and retry/reconciliation policy still require verification. Separate optional chargeback topic not yet wired. Reversals before confirmation and escalation from partial refund to full refund remain manual reconciliation blockers. Existing live SQL read receipt must expose committed payment ID before orchestration is wired. Master route stays unavailable.

No sandbox E2E replay required. No real payment, provider call, public route, commercial SQL or merge.
