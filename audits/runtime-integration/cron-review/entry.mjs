// REVIEW ONLY. This entry is intentionally not deployable from the repository.
import { Client } from "pg";
import { createBillingCron } from "./handler.mjs";
// Materialize exact pinned worker/version-admission.mjs from sources.ndjson only in a reviewed bundle.
import { createVersionAuthorizer, d1PermitReader } from "./version-admission.mjs";

const config = Object.freeze({
  project: "iefaoaqzltvpfabyeelj",
  role: "neroxa_commercial_billing_cron",
  host: "billing-cron.neroxa.invalid",
  artifactId: "NOT_CONFIGURED",
  deadline: 0,
  cron: "NOT_CONFIGURED",
  publicKey: "NOT_CONFIGURED",
  keyId: "NOT_CONFIGURED",
});

const handler = createBillingCron({
  config,
  authorizeVersion: (input, env) =>
    createVersionAuthorizer({
      publicKey: config.publicKey,
      keyId: config.keyId,
      readPermit: d1PermitReader(env.RUNTIME_ADMISSIONS),
    })(input),
  connect: async (binding) => {
    const client = new Client({
      connectionString: binding.connectionString,
      connectionTimeoutMillis: 5000,
      query_timeout: 20000,
      application_name: "neroxa-billing-cron",
    });
    try {
      await client.connect();
    } catch (e) {
      await client.end().catch(() => {});
      throw e;
    }
    return { query: (sql, args) => client.query(sql, args), release: () => client.end() };
  },
});

export default {
  fetch: handler.fetch,
  async scheduled(controller, env) {
    const result = await handler.scheduled(controller, env);
    console.log(JSON.stringify({ event: "BILLING_CRON_RECEIPT", ...result }));
  },
};
