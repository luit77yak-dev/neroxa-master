# Orders commercial install candidate — not admitted

Read-only metadata on the commercial PostgreSQL 17 project (2026-11-30) confirmed:

- Current finance function MD5: ac83133c9dd4bf8e7d5d5e9a624ffeb2. Owner postgres; only owner and existing Master runtime have EXECUTE.
- Exact existing audit and activation dependency MD5 pins match the approved archive.
- Renewal core, Orders tables, Orders roles and Cron entry/batch are absent.
- No PUBLIC direct relation grants or PUBLIC SECURITY DEFINER execute privileges were observed in public/private. Private schema has no PUBLIC usage. No postgres global/private default ACL override was observed.
- The two test Hyperdrives are not commercial identities. No application rows were read and no commercial writes occurred.

The generator assembles the approved exact archived renewal core (not the Cron entry/batch), the three reviewed Orders/finance SQL bodies, and the previously rehearsed NOLOGIN role bodies. It strips only the outer transaction boundaries, uses a single transaction, verifies the observed baseline and restores only the previously existing Master finance EXECUTE ACL. The new roles stay closed; no connection credentials or service grants, schedules, provider calls, D1 permits or deployments. The initial connection limit of two is a review proposal. No legacy gateway TEST or Preferences ledger is included. Existing finance behavior will change upon actual installation; independent review and a maintenance window are mandatory.

Before any execution: inspect exact generated digest and delta, review effective inherited privileges including system schemas, capture the old finance definition/ACL and an appropriate private recovery point, verify the direct commercial hostname and CA in the supervised Termux custody session, exclude concurrent finance activity, agree on the recovery and financial timestamp semantics, and approve the exact artifact. The SQL deliberately denies a changed baseline and is not a replay or repair script. The generator never connects or executes SQL. Existing focal CI tests cover constituent SQL, not this exact assembled transaction on the real catalog. A separate rollback-only structural rehearsal and exact independently signed authorization are required before commit. After installation, verify readback; only then separately review scoped grants, login, Hyperdrives and runtime admission. No commercial GO.
