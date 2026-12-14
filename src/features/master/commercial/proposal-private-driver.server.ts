import { Client } from "pg";
import {
  ownerProposalConnectionString,
  proposalConnectionString,
} from "./proposal-private-binding.server";

// Hyperdrive owns the pool. Create one client per request, never cache a client
// across Worker requests. Origin TLS and disabled caching are deployment gates.
async function query(connectionString: string, sql: string, values: string[]) {
  const client = new Client({
    connectionString,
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

export function privateProposalQuery(sql: string, values: string[]) {
  return query(proposalConnectionString(), sql, values);
}

export function privateOwnerProposalQuery(sql: string, values: string[]) {
  return query(ownerProposalConnectionString(), sql, values);
}
