import { AsyncLocalStorage } from "node:async_hooks";

// Each HTTP request gets only the binding for its own surface.
const staffBinding = new AsyncLocalStorage<string | undefined>();
const ownerBinding = new AsyncLocalStorage<string | undefined>();

function connection(env: unknown, key: string): string | undefined {
  if (!env || typeof env !== "object") return undefined;
  const value = (env as Record<string, unknown>)[key];
  return value &&
    typeof value === "object" &&
    "connectionString" in value &&
    typeof value.connectionString === "string" &&
    value.connectionString.length > 0
    ? value.connectionString
    : undefined;
}

export function withProposalBinding<T>(env: unknown, run: () => T): T {
  return staffBinding.run(connection(env, "NEROXA_PROMISSAO_DB"), () =>
    ownerBinding.run(undefined, run),
  );
}

export function proposalConnectionString() {
  const value = staffBinding.getStore();
  if (!value) throw new Error("Transporte comercial indisponível.");
  return value;
}

export function ownerProposalConnectionString() {
  const value = ownerBinding.getStore();
  if (!value) throw new Error("Transporte do proprietário indisponível.");
  return value;
}

/** Nitro v3 attaches trusted runtime metadata to the Request. */
export function withProposalRequestBinding<T>(request: Request, run: () => T): T {
  const runtimeRequest = request as Request & {
    runtime?: { cloudflare?: { env?: unknown } };
  };
  const env = runtimeRequest.runtime?.cloudflare?.env;
  const origin = new URL(request.url).origin;
  return staffBinding.run(
    origin === "https://master.neroxa.ia.br" ? connection(env, "NEROXA_PROMISSAO_DB") : undefined,
    () =>
      ownerBinding.run(
        origin === "https://propostas.neroxa.ia.br"
          ? connection(env, "NEROXA_PROMISSAO_OWNER_DB")
          : undefined,
        run,
      ),
  );
}
