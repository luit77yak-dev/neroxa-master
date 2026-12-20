// Gateway de revisão. Nenhum entry point normal do Master importa este arquivo.
// Monte apenas atrás de ingresso privado autenticado em homologação.
import { createHash, timingSafeEqual } from "node:crypto";

export type MasterReleaseTarget = { organization_id: string; instance_id: string };
type ServicesSegment = "barber" | "tattoo" | "auto" | "beauty";
type MasterRelease =
  | { ready: false; receipt_pending: boolean }
  | (MasterReleaseTarget & {
      ready: true;
      receipt_pending: false;
      event_id: string;
      revision: number;
      segment: ServicesSegment;
    });

const path = "/v1/services/release";
const maxBodyBytes = 1024;
const segmentNames = new Set<ServicesSegment>(["barber", "tattoo", "auto", "beauty"]);
const tokenPattern = /^[a-zA-Z0-9_~.+/-]{32,4096}={0,2}$/;
const uuid = (value: unknown): value is string =>
  typeof value === "string" && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(value);
const digest = (value: string) => createHash("sha256").update(value, "utf8").digest();
const record = (raw: unknown): Record<string, unknown> | undefined =>
  raw !== null && typeof raw === "object" && !Array.isArray(raw)
    ? (raw as Record<string, unknown>)
    : undefined;

function readTarget(raw: unknown): MasterReleaseTarget | undefined {
  const row = record(raw);
  if (
    !row ||
    Object.keys(row).length !== 2 ||
    !uuid(row["organization_id"]) ||
    !uuid(row["instance_id"])
  ) {
    return;
  }
  return { organization_id: row["organization_id"], instance_id: row["instance_id"] };
}

const keyOf = (target: MasterReleaseTarget) => target.organization_id + ":" + target.instance_id;
const closed: MasterRelease = { ready: false, receipt_pending: false };

function normalizeRelease(raw: unknown, target: MasterReleaseTarget): MasterRelease {
  const row = record(raw);
  if (row?.["ready"] === false && typeof row["receipt_pending"] === "boolean") {
    return { ready: false, receipt_pending: row["receipt_pending"] };
  }
  if (
    row?.["ready"] !== true ||
    row["receipt_pending"] !== false ||
    row["organization_id"] !== target.organization_id ||
    row["instance_id"] !== target.instance_id ||
    !uuid(row["event_id"]) ||
    typeof row["revision"] !== "number" ||
    !Number.isSafeInteger(row["revision"]) ||
    row["revision"] < 1 ||
    !segmentNames.has(row["segment"] as ServicesSegment)
  ) {
    throw new Error("Resposta inválida da autoridade Master.");
  }
  return {
    ...target,
    ready: true,
    receipt_pending: false,
    event_id: row["event_id"],
    revision: row["revision"],
    segment: row["segment"] as ServicesSegment,
  };
}

const json = (value: object, status = 200) =>
  new Response(JSON.stringify(value), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
      "Referrer-Policy": "no-referrer",
      "Content-Security-Policy": "default-src 'none'; frame-ancestors 'none'",
    },
  });

async function body(request: Request): Promise<MasterReleaseTarget | "too-large" | undefined> {
  const length = request.headers.get("content-length");
  if (length !== null && !/^\d{1,16}$/.test(length)) return;
  if (length !== null && Number(length) > maxBodyBytes) return "too-large";
  if (!request.body) return;
  const reader = request.body.getReader();
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let payload = "";
  let total = 0;
  try {
    while (true) {
      const chunk = await reader.read();
      if (chunk.done) break;
      total += chunk.value.byteLength;
      if (total > maxBodyBytes) {
        void reader.cancel().catch(() => undefined);
        return "too-large";
      }
      payload += decoder.decode(chunk.value, { stream: true });
    }
    payload += decoder.decode();
    return readTarget(JSON.parse(payload) as unknown);
  } catch {
    return;
  } finally {
    reader.releaseLock();
  }
}

export type ReleaseLookup = (target: MasterReleaseTarget) => Promise<unknown>;

/** Uses only the dedicated read identity. Pass a QA pool with TLS and query deadlines. */
export function createMasterReleasePgReader(db: {
  query(sql: string, values: [string, string]): Promise<{ rows: unknown[] }>;
}): ReleaseLookup {
  return async ({ organization_id, instance_id }) => {
    const { rows } = await db.query(
      "select public.get_neroxa_services_release($1::uuid,$2::uuid) as release",
      [organization_id, instance_id],
    );
    const row = rows.length === 1 ? record(rows[0]) : undefined;
    if (!row || !Object.hasOwn(row, "release")) throw new Error("Leitura do Master indisponível.");
    return row["release"];
  };
}

export function createMasterReleaseGateway({
  enabled,
  origin,
  transportToken,
  allowedTargets,
  readRelease,
}: {
  enabled: "private-review-v1";
  origin: string;
  transportToken: string;
  allowedTargets: readonly MasterReleaseTarget[];
  readRelease: ReleaseLookup;
}) {
  const url = new URL(origin);
  if (
    enabled !== "private-review-v1" ||
    url.protocol !== "https:" ||
    url.origin !== origin ||
    (!url.hostname.endsWith(".test") &&
      !/(?:^|[-.])(?:qa|homologacao|staging|lab)(?:$|[-.])/.test(url.hostname)) ||
    !tokenPattern.test(transportToken) ||
    !Array.isArray(allowedTargets) ||
    allowedTargets.length < 1 ||
    allowedTargets.length > 32
  ) {
    throw new Error("O gateway Master exige configuração privada de homologação.");
  }
  const allowed = new Set(
    allowedTargets.map((raw) => {
      const target = readTarget(raw);
      if (!target) throw new Error("Escopo de QA inválido.");
      return keyOf(target);
    }),
  );
  if (allowed.size !== allowedTargets.length) throw new Error("Escopo de QA duplicado.");
  const expected = digest(transportToken);

  return async (request: Request): Promise<Response> => {
    const location = new URL(request.url);
    if (
      location.origin !== origin ||
      location.pathname !== path ||
      location.search ||
      location.hash ||
      request.method !== "POST"
    ) {
      return json({ error: "indisponivel" }, 404);
    }
    if (request.headers.has("origin")) return json({ error: "indisponivel" }, 403);
    const authorized = request.headers.get("authorization");
    const bearer = authorized?.startsWith("Bearer ") ? authorized.slice(7) : "";
    if (!tokenPattern.test(bearer) || !timingSafeEqual(expected, digest(bearer))) {
      return json({ error: "indisponivel" }, 403);
    }
    const media = request.headers.get("content-type")?.split(";")[0]?.trim().toLowerCase();
    if (media !== "application/json") return json({ error: "envio_invalido" }, 415);
    const target = await body(request);
    if (target === "too-large") return json({ error: "envio_invalido" }, 413);
    if (!target) return json({ error: "envio_invalido" }, 400);
    if (!allowed.has(keyOf(target))) return json(closed);
    try {
      return json(normalizeRelease(await readRelease(target), target));
    } catch {
      // Never serialize backend exceptions, role/receipt claims, keys or URLs.
      return json({ error: "indisponivel" }, 503);
    }
  };
}
