// Bundled only by the closed composer. Runtime configuration is deliberately unusable.
import { Client } from "pg";
import { createAccessVerifier } from "./access.mjs";
import { createVersionAuthorizer, d1PermitReader } from "./version-admission.mjs";
import { createOrdersBindingReview } from "./orders-live-binding-review.mjs";
import { createOrdersLiveHttpReview } from "./orders-live-http-review.mjs";
import config from "./orders-live-config.json";

const deny = () =>
  Response.json(
    {},
    {
      status: 503,
      headers: {
        "Cache-Control": "no-store",
        "Referrer-Policy": "no-referrer",
        "X-Content-Type-Options": "nosniff",
      },
    },
  );

async function connect(binding) {
  const client = new Client({
    connectionString: binding.connectionString,
    connectionTimeoutMillis: 5000,
    query_timeout: 7000,
    application_name: "neroxa-orders-commercial",
  });
  try {
    await client.connect();
    return { query: (sql, args) => client.query(sql, args), release: () => client.end() };
  } catch (error) {
    await client.end().catch(() => {});
    throw error;
  }
}

export default {
  async fetch(request, env) {
    try {
      if (
        config.mode !== "PRODUCTION" ||
        !["checkout", "webhook"].includes(config.surface) ||
        !/^[a-f0-9]{64}$/.test(config.artifactId) ||
        config.host === "unconfigured.invalid"
      )
        return deny();
      const url = new URL(request.url);
      const route = config.surface === "checkout" ? "/orders/checkout" : "/orders/webhook";
      if (url.protocol !== "https:" || url.host !== config.host || url.pathname !== route)
        return deny();
      if (request.method !== "POST" && !(config.surface === "checkout" && request.method === "GET"))
        return deny();
      const version = env?.WORKER_VERSION?.id;
      const readPermit = d1PermitReader(env?.RUNTIME_ADMISSIONS);
      const raw = await readPermit(version);
      if (typeof raw !== "string" || raw.length > 4096) return deny();
      const deadline = JSON.parse(raw)?.payload?.deadline;
      const authorizeVersion = createVersionAuthorizer({
        ...config.admission,
        readPermit,
      });
      if (
        !(await authorizeVersion({
          project: config.project,
          artifactId: config.artifactId,
          version,
          host: config.host,
          deadline,
        }))
      )
        return deny();
      const fetcher = (url, options) => globalThis.fetch(url, options);
      return await createOrdersLiveHttpReview({
        config: { ...config, deadline },
        authorizeVersion,
        verifyAccess: createAccessVerifier(config.access),
        verifyBinding: createOrdersBindingReview({ config, env, fetcher }),
        connect,
        fetcher,
      }).fetch(request, env);
    } catch {
      return deny();
    }
  },
};
