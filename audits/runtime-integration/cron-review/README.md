# Closed billing Cron candidate

No trigger, deployable configuration, secret, role creation or grant is included.
The historical Hyperdrive probe is evidence of connectivity only.

- The same private renewal core serves interactive finance and the internal batch.
- The batch attempts at most 25 eligible subscriptions, uses row locks with SKIP LOCKED,
  and omits completed cycles. Expected data conflicts are audited and cooled down
  for one hour; unexpected SQL errors roll back the batch. A separate concurrency
  and throughput check is required before scheduled operation.
- A distinct future login, `neroxa_commercial_billing_cron`, and uncached Hyperdrive
  binding `BILLING_HYPERDRIVE` are required. Only the tick function and minimal schema
  access may be granted after independent review. No JWT or human identity is fabricated.
- An independent version permit is required before connecting and before commit.
  The current 15-minute private-homologation permit is only suitable for a bounded
  supervised test, not unattended permanent production. A durable revocable
  scheduled-operation admission policy is still required.
- The entry must be bundled with pg 8.16.3 and the exact existing version authorizer
  (manifest SHA256 ac7eee9cfe004f8ca083c3fc11953451043573fbed80768b9841f512de3c82b2). Pin all source hashes and independently
  review before staging. No public hostname or fetch operation.
- Proposed cadence for later review: five minutes; no real schedule is enabled.
  Backlog, blocked subscriptions and failures need aggregate monitoring. No gateway
  payments, first-period arrears or contract/instance lifecycle changes are added.
