// No HTTP operation and no database connection before independent admission.
const role = "neroxa_commercial_billing_cron";
const host = "billing-cron.neroxa.invalid";
const project = "iefaoaqzltvpfabyeelj";
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const hex = /^[0-9a-f]{64}$/;
const count = (x) => Number.isInteger(x) && x >= 0 && x <= 25;

export function createBillingCron({ config, authorizeVersion, connect, now = Date.now }) {
  const c = Object.freeze({ ...config });
  return {
    fetch: () => new Response("Not found", { status: 404 }),
    async scheduled(controller, env) {
      const version = env?.WORKER_VERSION?.id;
      const live = () =>
        c.project === project &&
        c.role === role &&
        c.host === host &&
        hex.test(c.artifactId ?? "") &&
        uuid.test(version ?? "") &&
        env.WORKER_VERSION.id === version &&
        Number.isSafeInteger(c.deadline) &&
        c.deadline > now() &&
        c.deadline - now() <= 900000;
      if (
        !live() ||
        controller?.cron !== c.cron ||
        !Number.isSafeInteger(controller?.scheduledTime) ||
        Math.abs(now() - controller.scheduledTime) > 120000 ||
        !env.BILLING_HYPERDRIVE?.connectionString ||
        env.MASTER_HYPERDRIVE ||
        env.ADMIN_HYPERDRIVE ||
        env.COMMERCIAL_HYPERDRIVE
      )
        throw Error("CRON_CONFIG_DENIED");
      const admitted = () =>
        authorizeVersion(
          { project, artifactId: c.artifactId, version, host, deadline: c.deadline },
          env,
        );
      if ((await admitted()) !== true || !live()) throw Error("CRON_ADMISSION_DENIED");
      let db;
      let tx = false;
      try {
        db = await connect(env.BILLING_HYPERDRIVE);
        await db.query("BEGIN", []);
        tx = true;
        await db.query("SET LOCAL statement_timeout = '15s'", []);
        await db.query("SET LOCAL lock_timeout = '3s'", []);
        const identity = (
          await db.query(
            "SELECT current_user AS actor,session_user AS session_actor,current_database() AS db,(SELECT ssl FROM pg_stat_ssl WHERE pid=pg_backend_pid()) AS ssl",
            [],
          )
        ).rows;
        if (
          identity.length !== 1 ||
          identity[0].actor !== role ||
          identity[0].session_actor !== role ||
          identity[0].db !== "postgres" ||
          identity[0].ssl !== true
        )
          throw Error("CRON_DB_IDENTITY_DENIED");
        if (!live()) throw Error("CRON_ADMISSION_EXPIRED");
        const rows = (await db.query("SELECT private.neroxa_billing_cron_tick_v1() AS result", []))
          .rows;
        const r = rows[0]?.result;
        if (
          rows.length !== 1 ||
          r?.committed !== true ||
          !count(r.attempted) ||
          !count(r.changed) ||
          !count(r.blocked) ||
          r.changed + r.blocked > r.attempted
        )
          throw Error("CRON_RECEIPT_DENIED");
        if (!live() || (await admitted()) !== true || !live())
          throw Error("CRON_ADMISSION_EXPIRED");
        await db.query("COMMIT", []);
        tx = false;
        // Only aggregate counts, never customer identifiers or connection information.
        return { attempted: r.attempted, changed: r.changed, blocked: r.blocked };
      } catch {
        throw Error("CRON_EXECUTION_NOT_CONFIRMED");
      } finally {
        if (db) {
          if (tx) await db.query("ROLLBACK", []).catch(() => {});
          await db.release().catch(() => {});
        }
      }
    },
  };
}
