// REVIEW ONLY. Materialize exact pinned access/version modules only in a reviewed bundle.
import { Client } from "pg";
import { createOrdersSandboxWorker } from "./orders-worker.mjs";
import { createVersionAuthorizer, d1PermitReader } from "./version-admission.mjs";
import { createAccessVerifier } from "./access.mjs";

// Produce two distinct reviewed artifacts (checkout and webhook). Never share role credentials.
const config = Object.freeze({
  project: "iefaoaqzltvpfabyeelj",
  target: "ectpwklbhgxysccjhbhe",
  mode: "TEST",
  surface: "NOT_CONFIGURED",
  role: "NOT_CONFIGURED",
  host: "unconfigured.invalid",
  billingId: "NOT_CONFIGURED",
  merchantId: "NOT_CONFIGURED",
  applicationId: "NOT_CONFIGURED",
  credentialSha256: "NOT_CONFIGURED",
  artifactId: "NOT_CONFIGURED",
  deadline: 0,
  accessSubject: "NOT_CONFIGURED",
  access: { issuer: "NOT_CONFIGURED", audience: "NOT_CONFIGURED", keys: [] },
  admission: { publicKey: "NOT_CONFIGURED", keyId: "NOT_CONFIGURED" },
});

export default createOrdersSandboxWorker({
  config,
  authorizeVersion: (input, env) =>
    createVersionAuthorizer({
      publicKey: config.admission.publicKey,
      keyId: config.admission.keyId,
      readPermit: d1PermitReader(env.RUNTIME_ADMISSIONS),
    })(input),
  verifyAccess: createAccessVerifier(config.access),
  fetcher: (url, options) => fetch(url, options),
  connect: async (binding) => {
    const client = new Client({
      connectionString: binding.connectionString,
      connectionTimeoutMillis: 5000,
      query_timeout: 7000,
      application_name: "neroxa-orders-test",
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
