import test from "node:test";
import assert from "node:assert/strict";
import { createBillingCron } from "./handler.mjs";

const now = () => 1000000;
const config = {
  project: "iefaoaqzltvpfabyeelj",
  artifactId: "a".repeat(64),
  host: "billing-cron.neroxa.invalid",
  role: "neroxa_commercial_billing_cron",
  deadline: now() + 60000,
  cron: "*/5 * * * *",
};
const env = {
  WORKER_VERSION: { id: "00000000-0000-4000-8000-000000000001" },
  BILLING_HYPERDRIVE: { connectionString: "synthetic" },
};
const event = { cron: config.cron, scheduledTime: now() };
function fixture({ authorizeVersion = async () => true, identity = {}, result = {} } = {}) {
  const calls = [];
  const handler = createBillingCron({
    config,
    now,
    authorizeVersion,
    connect: async () => {
      calls.push("CONNECT");
      return {
        async query(sql) {
          calls.push(sql);
          if (sql.startsWith("SELECT current_user"))
            return {
              rows: [
                {
                  actor: config.role,
                  session_actor: config.role,
                  db: "postgres",
                  ssl: true,
                  ...identity,
                },
              ],
            };
          if (sql.startsWith("SELECT private."))
            return {
              rows: [
                { result: { committed: true, attempted: 1, changed: 1, blocked: 0, ...result } },
              ],
            };
          return { rows: [] };
        },
        async release() {
          calls.push("RELEASE");
        },
      };
    },
  });
  return { handler, calls };
}
test("HTTP always closed and missing admission never connects", async () => {
  const { handler, calls } = fixture({ authorizeVersion: async () => false });
  assert.equal(handler.fetch().status, 404);
  await assert.rejects(handler.scheduled(event, env), /ADMISSION_DENIED/);
  assert.deepEqual(calls, []);
});
test("rejects wrong schedule and mixed binding", async () => {
  const { handler, calls } = fixture();
  await assert.rejects(handler.scheduled({ ...event, cron: "wrong" }, env), /CONFIG_DENIED/);
  await assert.rejects(
    handler.scheduled(event, { ...env, MASTER_HYPERDRIVE: {} }),
    /CONFIG_DENIED/,
  );
  assert.deepEqual(calls, []);
});
test("exact dedicated role, fixed SQL, receipt and commit", async () => {
  const { handler, calls } = fixture();
  assert.deepEqual(await handler.scheduled(event, env), { attempted: 1, changed: 1, blocked: 0 });
  assert.equal(calls.filter((x) => x.startsWith("SELECT private.")).length, 1);
  assert.deepEqual(calls.slice(-2), ["COMMIT", "RELEASE"]);
});
test("wrong database identity never invokes the tick", async () => {
  const { handler, calls } = fixture({ identity: { ssl: false } });
  await assert.rejects(handler.scheduled(event, env), /NOT_CONFIRMED/);
  assert.equal(
    calls.some((x) => x.startsWith("SELECT private.")),
    false,
  );
  assert.deepEqual(calls.slice(-2), ["ROLLBACK", "RELEASE"]);
});
test("invalid receipt rolls back", async () => {
  const { handler, calls } = fixture({ result: { changed: 2 } });
  await assert.rejects(handler.scheduled(event, env), /NOT_CONFIRMED/);
  assert.deepEqual(calls.slice(-2), ["ROLLBACK", "RELEASE"]);
});
test("revoked admission before commit rolls back", async () => {
  let checks = 0;
  const { handler, calls } = fixture({ authorizeVersion: async () => ++checks === 1 });
  await assert.rejects(handler.scheduled(event, env), /NOT_CONFIRMED/);
  assert.deepEqual(calls.slice(-2), ["ROLLBACK", "RELEASE"]);
});
