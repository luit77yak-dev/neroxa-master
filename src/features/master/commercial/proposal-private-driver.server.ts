import { env } from "cloudflare:workers";
import { Client } from "pg";
import { proposalConnectionString, withProposalBinding } from "./proposal-private-binding.server";

// Read the native Worker capability at execution time, not TanStack's second
// fetch argument. Hyperdrive owns the pool; never reuse a request's pg client.
export async function privateProposalQuery(sql: string, values: string[]) {
  return withProposalBinding(env, async () => {
    const client = new Client({
      connectionString: proposalConnectionString(),
      connectionTimeoutMillis: 5000,
    });
    try {
      await client.connect();
      const result = await client.query<{ receipt: unknown }>(sql, values);
      return { rows: result.rows };
    } finally {
      // A lost response may be ambiguous. Do not retry or fall back here.
      await client.end().catch(() => undefined);
    }
  });
}
