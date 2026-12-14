# Promissao private staff transport — HOLD

Base d0032e7f13fc3b458a4e54d295d47f1d307d376c. The SQL candidate and its R5
witnesses are unchanged. Transport fixture evidence: custody run 49208347888,
commit b7fcca0d54f1a64bfe625940a6c950518dd47651, artifact 16714888543.

This candidate changes only staff draft and send transport in Master. It uses
the server-verified identity and a request-scoped Hyperdrive binding
NEROXA_PROMISSAO_DB, not a global pg pool. The binding must be separately
authorized, dedicated to the restricted login, cache disabled, TLS origin
verify-full, with nodejs_compat and no public previews. No binding or secret
is created here. All runtime flags remain disabled. Lease start/expiry are
integer Unix seconds; operator/session/organization/proposal are exact IDs.

The lockfile must be regenerated using npm before CI; pg 8.16.3 (lab version)
and @types/pg 8.15.5 are exact pins. Review the lockfile diff and run the
existing CI; no merge/deploy. A Workers runtime binding test remains required.
The owner review/decision channel remains closed and is not covered by the
staff transport. SENT is not confirmation of customer delivery. No billing,
contracts, subscription or provisioning.

Production ACL preimage and legacy consumers, reversible transport opening,
real TLS and separately approved live readback remain mandatory. The
composite R5 legacy coverage has not been approved by an independent reviewer.

## Workers binding correction

Private diagnostic run 49215134525 proved the operator guard and scoped
binding logic but the raw TanStack fetch environment lacked the binding.
Read the native Cloudflare Workers env inside the server-only pg adapter and
retain per-operation AsyncLocalStorage scope. No process.env connection URL,
no alternate credential or dispatcher fallback, no database or hosted change.
The local Workers runtime and hosted Hyperdrive must still be verified.

## Nitro request context correction

Run 49215984857: 204 tests passed; Vite rejected the native module import in
the instrumented SSR build. The pinned Nitro v3.0.260603-beta source at
src/presets/cloudflare/runtime/_module-handler.ts (augmentReq) attaches
Cloudflare env to request.runtime.cloudflare.env and calls nitroApp.fetch(request).
Use that request-local metadata at the Master entry and restore the original
pg driver; no native module import, global environment, or URL fallback.
No dependency version changes. The private local runtime test remains required.
