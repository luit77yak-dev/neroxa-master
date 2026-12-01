// Closed transaction review. No usable bindings, credentials or deployed entrypoint.
const surfaces = {
  webhook: {
    role: "neroxa_commercial_orders_webhook",
    operations: new Set(["read", "confirm-observed", "reverse"]),
    statement: "SELECT private.neroxa_orders_live_webhook_v1($1::text,$2::jsonb) AS result",
  },
  checkout: {
    role: "neroxa_commercial_orders_checkout",
    operations: new Set(["resolve", "reserve", "claim", "attach"]),
    statement: "SELECT private.neroxa_orders_live_checkout_v1($1::text,$2::jsonb) AS result",
  },
};
const project = "iefaoaqzltvpfabyeelj";

export function createOrdersLiveTransactionReview({
  binding,
  verifyBinding,
  connect,
  surface = "webhook",
  paymentToken,
}) {
  if (!Object.hasOwn(surfaces, surface)) throw Error("ORDERS_SURFACE_DENIED");
  const { role, operations, statement } = surfaces[surface];
  return async function transaction(operation, input, check, admission) {
    if (
      !operations.has(operation) ||
      (surface === "checkout" &&
        (typeof paymentToken !== "string" || !/^[a-f0-9]{64}$/.test(paymentToken))) ||
      !binding?.connectionString ||
      typeof check !== "function" ||
      typeof admission !== "function"
    )
      throw Error("ORDERS_TRANSACTION_DENIED");
    await admission();
    // A separately reviewed binding verifier must establish target and dedicated identity.
    // A caller-supplied project label or a PostgreSQL database name alone is insufficient.
    if ((await verifyBinding(binding, { project, role, cache: false })) !== true)
      throw Error("ORDERS_BINDING_DENIED");
    await admission();
    let db;
    let tx = false;
    try {
      db = await connect(binding);
      await db.query("BEGIN", []);
      tx = true;
      await db.query("SET LOCAL statement_timeout = '5s'", []);
      await db.query("SET LOCAL lock_timeout = '3s'", []);
      const identities = (
        await db.query(
          "SELECT current_user AS actor,session_user AS session_actor,current_database() AS db,(SELECT ssl FROM pg_stat_ssl WHERE pid=pg_backend_pid()) AS ssl",
          [],
        )
      ).rows;
      if (
        identities.length !== 1 ||
        identities[0].actor !== role ||
        identities[0].session_actor !== role ||
        identities[0].db !== "postgres" ||
        identities[0].ssl !== true
      )
        throw Error("ORDERS_DB_IDENTITY_DENIED");
      await admission();
      const scoped = surface === "checkout" ? { ...input, token: paymentToken } : input;
      const rows = (await db.query(statement, [operation, JSON.stringify(scoped)])).rows;
      if (rows.length !== 1 || !check(rows[0].result)) throw Error("ORDERS_RECEIPT_DENIED");
      await admission();
      await db.query("COMMIT", []);
      tx = false;
      return rows[0].result;
    } finally {
      if (db) {
        if (tx) await db.query("ROLLBACK", []).catch(() => {});
        await db.release().catch(() => {});
      }
    }
  };
}
