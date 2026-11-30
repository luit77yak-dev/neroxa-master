// Closed verifier; reads Cloudflare metadata, never changes it.
const ACCOUNT = "8c26d033e8893cf22a84d11c629d9b42";
const PROJECT = "iefaoaqzltvpfabyeelj";
const D1 = "d617b518-eb23-47b0-bcf2-9c60665cf44f";
const HEX = /^[a-f0-9]{32}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function createOrdersBindingReview({ config, env, fetcher }) {
  const c = Object.freeze({ ...config });
  const surface = c.surface;
  const name = surface === "checkout" ? "ORDERS_CHECKOUT_HYPERDRIVE" : "ORDERS_WEBHOOK_HYPERDRIVE";
  const role = "neroxa_commercial_orders_" + surface;
  const version = env?.WORKER_VERSION?.id;
  const bound = env?.[name];
  const token = env?.ORDERS_CF_READ_TOKEN;
  const base = "https://api.cloudflare.com/client/v4/accounts/" + ACCOUNT;
  async function read(path) {
    const response = await fetcher(base + path, {
      method: "GET",
      redirect: "manual",
      cache: "no-store",
      headers: { Authorization: "Bearer " + token, Accept: "application/json" },
      signal: AbortSignal.timeout(5000),
    });
    if (!response.ok) throw Error("CF_READ_DENIED");
    const data = await response.json();
    if (data?.success !== true || !data.result) throw Error("CF_READ_DENIED");
    return data.result;
  }

  return async function verify(binding, scope) {
    try {
      if (
        !["checkout", "webhook"].includes(surface) ||
        c.project !== PROJECT ||
        c.mode !== "PRODUCTION" ||
        c.script !== "neroxa-orders-" + surface + "-commercial" ||
        !HEX.test(c.hyperdriveId ?? "") ||
        typeof c.caCertificateId !== "string" ||
        !c.caCertificateId ||
        !UUID.test(version ?? "") ||
        env.WORKER_VERSION.id !== version ||
        typeof token !== "string" ||
        token.length < 20 ||
        !bound?.connectionString ||
        binding !== bound ||
        scope?.project !== PROJECT ||
        scope?.role !== role ||
        scope?.cache !== false
      )
        return false;
      const metadata = await read("/workers/scripts/" + c.script + "/versions/" + version);
      const bindings = metadata.resources?.bindings;
      if (metadata.id !== version || !Array.isArray(bindings)) return false;
      const exact = (type, key, id) => {
        const entries = bindings.filter((b) => b.name === key);
        return entries.length === 1 && entries[0].type === type && entries[0].id === id;
      };
      if (
        bindings.filter((b) => b.type === "hyperdrive").length !== 1 ||
        bindings.filter((b) => b.type === "d1").length !== 1 ||
        !exact("hyperdrive", name, c.hyperdriveId) ||
        !exact("d1", "RUNTIME_ADMISSIONS", D1) ||
        !exact("version_metadata", "WORKER_VERSION", undefined)
      )
        return false;
      const h = await read("/hyperdrive/configs/" + c.hyperdriveId);
      return (
        h.id === c.hyperdriveId &&
        h.origin?.host === "db." + PROJECT + ".supabase.co" &&
        h.origin?.database === "postgres" &&
        h.origin?.user === role &&
        h.origin?.port === 5432 &&
        ["postgres", "postgresql"].includes(h.origin?.scheme) &&
        h.caching?.disabled === true &&
        h.mtls?.sslmode === "verify-full" &&
        h.mtls?.ca_certificate_id === c.caCertificateId &&
        env.WORKER_VERSION.id === version
      );
    } catch {
      return false;
    }
  };
}
