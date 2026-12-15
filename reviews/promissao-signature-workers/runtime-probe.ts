// Disposable runtime probe. The built Master is tested independently.
import {
  withProposalRequestBinding,
  proposalConnectionString,
  ownerProposalConnectionString,
} from "../../src/features/master/commercial/proposal-private-binding.server";
import {
  privateProposalQuery,
  privateOwnerProposalQuery,
} from "../../src/features/master/commercial/proposal-private-driver.server";
import { executePrivateSignatureStage } from "../../src/features/master/commercial/contract-private-signature";
import { verifiedCommercialClaims } from "../../src/features/master/commercial/custom-commercial-transport";

const master = "https://master.neroxa.ia.br";
const owner = "https://propostas.neroxa.ia.br";
const cid = "70000000-0000-4000-8000-000000000099";
const pid = "60000000-0000-4000-8000-000000000001";
const org = "30000000-0000-4000-8000-000000000001";
const staff = "10000000-0000-4000-8000-000000000001";
const customer = "10000000-0000-4000-8000-000000000002";
const staffSession = "20000000-0000-4000-8000-000000000001";
const customerSession = "20000000-0000-4000-8000-000000000002";

async function denied(run: () => unknown) {
  try {
    await run();
    return false;
  } catch {
    return true;
  }
}

function call(origin: string, env: unknown) {
  // Use the trusted metadata shape used by Nitro without mutating a native
  // workerd Request (host objects may reject new properties).
  return {
    url: origin + "/_serverFn/local-probe",
    method: "POST",
    headers: new Headers({ origin }),
    runtime: { cloudflare: { env } },
  } as unknown as Request;
}

// Only the disposable synthetic probe uses this diagnostic. Never emit raw
// error messages, URLs, stack traces, SQL parameters, or binding contents.
function failure(stage: string, error: unknown) {
  const message = error instanceof Error ? error.message : "";
  const code =
    error && typeof error === "object" && "code" in error && typeof error.code === "string" &&
    /^(?:[0-9A-Z]{5}|E[A-Z0-9_]{2,30})$/.test(error.code)
      ? error.code
      : "NONE";
  const patterns: [RegExp, string][] = [
    [/not a function/i, "NOT_A_FUNCTION"],
    [/not a constructor/i, "NOT_A_CONSTRUCTOR"],
    [/cannot (?:read|set) propert/i, "PROPERTY_ACCESS"],
    [/read.only|not extensible|cannot add property/i, "HOST_OBJECT_MUTATION"],
    [/unsupported|not implemented/i, "UNSUPPORTED_API"],
    [/connection|connect|socket|timed out|timeout/i, "CONNECTION"],
    [/permission denied|insufficient privilege/i, "PERMISSION"],
    [/Transporte .*indisponível/i, "BINDING_UNAVAILABLE"],
    [/Etapa de assinatura indisponível/i, "STAGE_DENIED"],
    [/Instrumento contratual não autorizado/i, "PACKET_DENIED"],
  ];
  const category = patterns.find(([pattern]) => pattern.test(message))?.[1] ?? "OTHER";
  // A fixed identifier allowlist provides enough JS context without exposing values.
  const identifiers = [
    "crypto", "digest", "Headers", "Request", "runtime", "connectionString",
    "connect", "Client", "AsyncLocalStorage", "run", "getStore", "query",
    "createConnection", "setNoDelay", "setKeepAlive", "on", "once", "emit",
    "get", "write", "read", "end", "destroy", "subtle", "Buffer", "process",
    "nextTick", "createRequire", "require", "isIP", "resolve", "parse",
  ].filter((id) => new RegExp("\\b" + id + "\\b").test(message));
  const name = error instanceof TypeError ? "TypeError" : error instanceof Error ? "Error" : "Unknown";
  return { stage, name, code, category, identifiers };
}

async function permissionDenied(run: () => unknown) {
  try {
    await run();
    return false;
  } catch (error) {
    if (error && typeof error === "object" && "code" in error && error.code === "42501") {
      return true;
    }
    throw error;
  }
}

export default {
  async fetch(_request: Request, env: unknown) {
    let stage = "setup";
    let staffStage = "not-started";
    let ownerStage = "not-started";
    try {
      const now = Math.floor(Date.now() / 1000);
      const body = "Synthetic contract document. ".repeat(6);
      const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(body));
      const hash = Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join(
        "",
      );
      const config: Record<string, string> = {
        NEROXA_CUSTOM_COMMERCIAL_ENABLED: "true",
        NEROXA_PROPOSAL_ONLY_ENABLED: "true",
        NEROXA_PROMISSAO_TRANSPORT_ENABLED: "true",
        NEROXA_CONTRACT_DRAFT_ID: cid,
        NEROXA_PROPOSAL_ONLY_ID: pid,
        NEROXA_PROPOSAL_ONLY_CLIENT_ID: org,
        NEROXA_INSTRUMENT_SHA256: hash,
      };
      for (const stage of ["CUSTOMER", "PROVIDER"]) {
        const prefix = "NEROXA_SIGNATURE_" + stage + "_";
        const isCustomer = stage === "CUSTOMER";
        Object.assign(config, {
          [prefix + "ENABLED"]: "true",
          [prefix + "ACTOR_ID"]: isCustomer ? customer : staff,
          [prefix + "SESSION_ID"]: isCustomer ? customerSession : staffSession,
          [prefix + "STARTS_AT"]: String(now - 60),
          [prefix + "EXPIRES_AT"]: String(now + 600),
        });
      }
      function claims(isCustomer: boolean) {
        const actor = isCustomer ? customer : staff;
        return verifiedCommercialClaims(
          {
            sub: actor,
            session_id: isCustomer ? customerSession : staffSession,
            role: "authenticated",
            aud: "authenticated",
            iss: "https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1",
            aal: "aal2",
            exp: now + 600,
          },
          actor,
          actor,
          now,
        );
      }
      stage = "request-metadata";
      const staffRequest = call(master, env);
      const ownerRequest = call(owner, env);
      stage = "parallel-private-channels";
      const [staffCheck, ownerCheck] = await Promise.all([
        withProposalRequestBinding(staffRequest, async () => {
          await Promise.resolve();
          staffStage = "staff-binding";
          const onlyStaff = !!proposalConnectionString() && (await denied(ownerProposalConnectionString));
          staffStage = "staff-adapter-review";
          const receipt = await executePrivateSignatureStage(
            staffRequest,
            { action: "review_provider_contract", id: cid },
            claims(false),
            config,
            privateProposalQuery,
            now,
          );
          staffStage = "staff-cross-role";
          const crossRole = await permissionDenied(() =>
            privateProposalQuery(
              "select neroxa_promissao_transport.review_customer_signature($1::jsonb,$2::uuid,$3::uuid,$4::jsonb) as receipt",
              [JSON.stringify(claims(true)), cid, org, "{}"],
            ),
          );
          staffStage = "staff-done";
          return { onlyStaff, receipt, crossRole };
        }),
        withProposalRequestBinding(ownerRequest, async () => {
          await Promise.resolve();
          ownerStage = "owner-binding";
          const onlyOwner = !!ownerProposalConnectionString() && (await denied(proposalConnectionString));
          ownerStage = "owner-adapter-review";
          const receipt = await executePrivateSignatureStage(
            ownerRequest,
            { action: "review_contract", id: cid },
            claims(true),
            config,
            privateOwnerProposalQuery,
            now,
          );
          ownerStage = "owner-cross-role";
          const crossRole = await permissionDenied(() =>
            privateOwnerProposalQuery(
              "select neroxa_promissao_transport.review_provider_signature($1::jsonb,$2::uuid,$3::uuid,$4::jsonb) as receipt",
              [JSON.stringify(claims(false)), cid, org, "{}"],
            ),
          );
          ownerStage = "owner-wrong-session";
          let calls = 0;
          const wrongSession = await denied(() =>
            executePrivateSignatureStage(
              ownerRequest,
              { action: "review_contract", id: cid },
              { ...claims(true), session_id: staffSession },
              config,
              async (...args) => {
                calls++;
                return privateOwnerProposalQuery(...args);
              },
              now,
            ),
          );
          ownerStage = "owner-done";
          return { onlyOwner, receipt, crossRole, wrongSession: wrongSession && calls === 0 };
        }),
      ]);
      stage = "missing-and-unknown-bindings";
      const noBinding = await withProposalRequestBinding(call(owner, {}), () =>
        denied(ownerProposalConnectionString),
      );
      const unknownOrigin = await withProposalRequestBinding(call("https://invalid.example", env), async () =>
        (await denied(proposalConnectionString)) && (await denied(ownerProposalConnectionString)),
      );
      stage = "receipt-comparison";
      return Response.json({
        staffOnly: staffCheck.onlyStaff,
        ownerOnly: ownerCheck.onlyOwner,
        staffCannotReviewCustomer: staffCheck.crossRole,
        ownerCannotReviewProvider: ownerCheck.crossRole,
        wrongSession: ownerCheck.wrongSession,
        noBinding,
        unknownOrigin,
        sameSignedDocument:
          "document" in staffCheck.receipt &&
          "document" in ownerCheck.receipt &&
          JSON.stringify(staffCheck.receipt.document) === JSON.stringify(ownerCheck.receipt.document) &&
          staffCheck.receipt.signature_status === "SIGNED" &&
          ownerCheck.receipt.signature_status === "SIGNED" &&
          staffCheck.receipt.billing_started === false &&
          ownerCheck.receipt.billing_started === false,
      });
    } catch (error) {
      return Response.json({ ...failure(stage, error), staffStage, ownerStage }, { status: 500 });
    }
  },
};
