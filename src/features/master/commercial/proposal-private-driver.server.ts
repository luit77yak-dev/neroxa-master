import { Client } from "pg";
import { proposalConnectionString } from "./proposal-private-binding.server";

// Hyperdrive owns the pool. Create one client per request, never cache a client
// across Worker requests. Origin TLS and disabled caching are deployment gates.
export async function privateProposalQuery(sql: string, values: string[]) {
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
}
