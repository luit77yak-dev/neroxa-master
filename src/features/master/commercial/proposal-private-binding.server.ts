import { AsyncLocalStorage } from "node:async_hooks";

// Request-scoped binding. No process-global connection or credential fallback.
const binding = new AsyncLocalStorage<string | undefined>();

export function withProposalBinding<T>(env: unknown, run: () => T): T {
  const value =
    env && typeof env === "object" && "NEROXA_PROMISSAO_DB" in env
      ? env.NEROXA_PROMISSAO_DB
      : undefined;
  const connectionString =
    value &&
    typeof value === "object" &&
    "connectionString" in value &&
    typeof value.connectionString === "string" &&
    value.connectionString.length > 0
      ? value.connectionString
      : undefined;
  return binding.run(connectionString, run);
}

export function proposalConnectionString() {
  const value = binding.getStore();
  if (!value) throw new Error("Transporte comercial indisponível.");
  return value;
}
