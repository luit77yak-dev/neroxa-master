// Read-only adaptation of the V15.1 private Master protocol. No Data API fallback.
export type PlatformRole = "SUPER_ADMIN" | "ADMIN" | "FINANCE" | "SUPPORT";
export type PlatformAccess = { role: PlatformRole; active: true };
type Row = Record<string, unknown>;
type SessionReader = () => Promise<{
  data: { session: { access_token: string } | null };
  error: unknown;
}>;
type Context = {
  getSession: SessionReader;
  origin: () => string;
  fetcher: typeof fetch;
  nonce: () => string;
};
const ORIGIN = "https://master.neroxa.ia.br";
const PATHS = {
  access: "/api/commercial/master/catalog/access",
  sales: "/api/commercial/master/sales/overview",
  finance: "/api/commercial/master/finance/subscription-overview",
} as const;
const roles = new Set<string>(["SUPER_ADMIN", "ADMIN", "FINANCE", "SUPPORT"]);
const forbidden = [
  "public_token",
  "public_signature_token",
  "customer_signer_document",
  "neroxa_tax_id",
];
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
function record(x: unknown): x is Row {
  return x !== null && typeof x === "object" && !Array.isArray(x);
}
function rows(x: unknown, financial = false): Row[] {
  if (
    !Array.isArray(x) ||
    x.length > 1000 ||
    !x.every((r) => record(r) && typeof r.id === "string" && uuid.test(r.id))
  )
    throw new Error("Lista comercial inválida.");
  if (
    x.some(
      (r) => forbidden.some((k) => Object.hasOwn(r, k)) || (financial && r.checkout_url != null),
    )
  )
    throw new Error("Projeção comercial inválida.");
  return x;
}
export function createPrivateMasterReads(c: Context) {
  async function request(kind: keyof typeof PATHS, optionalSession = false): Promise<Row | null> {
    if (c.origin() !== ORIGIN) throw new Error("Origem comercial privada necessária.");
    const { data, error } = await c.getSession();
    if (error) throw new Error("Sessão administrativa não confirmada.");
    const token = data.session?.access_token;
    if (!token) {
      if (optionalSession) return null;
      throw new Error("Sessão administrativa necessária.");
    }
    if (!/^\S+$/.test(token)) throw new Error("Sessão administrativa inválida.");
    const nonce = c.nonce();
    if (!/^[a-f0-9]{64}$/.test(nonce)) throw new Error("Identificador de requisição inválido.");
    const response = await c.fetcher(PATHS[kind], {
      method: "POST",
      credentials: "same-origin",
      redirect: "error",
      cache: "no-store",
      referrerPolicy: "no-referrer",
      headers: {
        "Content-Type": "application/json",
        Authorization: "Bearer " + token,
        "X-Neroxa-Request-Nonce": nonce,
      },
      body: "{}",
      signal: AbortSignal.timeout(20000),
    });
    if (!response.ok || response.redirected)
      throw new Error("Leitura comercial não confirmada (HTTP " + response.status + ").");
    const value: unknown = await response.json();
    if (!record(value)) throw new Error("Resposta comercial inválida.");
    return value;
  }
  async function access(optionalSession = false): Promise<PlatformAccess | null> {
    const r = await request("access", optionalSession);
    if (!r) return null;
    if (
      typeof r.active !== "boolean" ||
      (r.role !== null && (typeof r.role !== "string" || !roles.has(r.role)))
    )
      throw new Error("Acesso administrativo inválido.");
    return r.active && r.role !== null ? { role: r.role as PlatformRole, active: true } : null;
  }
  return {
    access,
    async staff() {
      return (await access(true))?.active === true;
    },
    async sales() {
      const r = await request("sales");
      if (!r) throw new Error("Resposta comercial ausente.");
      return {
        proposals: rows(r.proposals),
        contracts: rows(r.contracts),
        clients: rows(r.clients),
      };
    },
    async finance() {
      const r = await request("finance");
      if (!r) throw new Error("Resposta financeira ausente.");
      return {
        plans: rows(r.plans, true),
        subscriptions: rows(r.subscriptions, true),
        clients: rows(r.clients, true),
        billing: rows(r.billing, true),
      };
    },
  };
}
export function browserPrivateMasterReads(getSession: SessionReader) {
  return createPrivateMasterReads({
    getSession,
    origin: () => (typeof window === "undefined" ? "" : window.location.origin),
    fetcher: (...args) => fetch(...args),
    nonce: () =>
      Array.from(crypto.getRandomValues(new Uint8Array(32)), (v) =>
        v.toString(16).padStart(2, "0"),
      ).join(""),
  });
}
