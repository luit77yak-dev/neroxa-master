import "./lib/error-capture";

import { withProposalRequestBinding } from "./features/master/commercial/proposal-private-binding.server";

import { consumeLastCapturedError } from "./lib/error-capture";
import { renderErrorPage } from "./lib/error-page";
import {
  allowOwnerDeliveryRequest,
  allowOwnerProposalRequest,
  isProposalOwnerHost,
} from "./features/master/commercial/proposal-owner-surface";

type ServerEntry = {
  fetch: (request: Request, env: unknown, ctx: unknown) => Promise<Response> | Response;
};

let serverEntryPromise: Promise<ServerEntry> | undefined;

async function getServerEntry(): Promise<ServerEntry> {
  if (!serverEntryPromise) {
    serverEntryPromise = import("@tanstack/react-start/server-entry").then(
      (m) => (m.default ?? m) as ServerEntry,
    );
  }
  return serverEntryPromise;
}

// h3 swallows in-handler throws into a normal 500 Response with body
// {"unhandled":true,"message":"HTTPError"} — try/catch alone never fires for those.
async function normalizeCatastrophicSsrResponse(response: Response): Promise<Response> {
  if (response.status < 500) return response;
  const contentType = response.headers.get("content-type") ?? "";
  if (!contentType.includes("application/json")) return response;

  const body = await response.clone().text();
  if (!isH3SwallowedErrorBody(body)) return response;

  console.error(consumeLastCapturedError() ?? new Error(`h3 swallowed SSR error: ${body}`));
  return new Response(renderErrorPage(), {
    status: 500,
    headers: { "content-type": "text/html; charset=utf-8" },
  });
}

function isH3SwallowedErrorBody(body: string): boolean {
  try {
    const payload = JSON.parse(body) as { unhandled?: unknown; message?: unknown };
    return payload.unhandled === true && payload.message === "HTTPError";
  } catch {
    return false;
  }
}

export default {
  async fetch(request: Request, env: unknown, ctx: unknown) {
    const ownerHost = isProposalOwnerHost(request);
    if (
      ownerHost &&
      !allowOwnerDeliveryRequest(request, {
        enabled:
          process.env["NEROXA_PROMISSAO_DELIVERY_ENABLED"] === "true" &&
          process.env["NEROXA_PROMISSAO_DELIVERY_OWNER_ENABLED"] === "true" &&
          process.env["NEROXA_PROPOSAL_ONLY_ENABLED"] !== "true",
        actionPath: process.env["NEROXA_PROMISSAO_DELIVERY_ACTION_PATH"],
        contractId: process.env["NEROXA_PROMISSAO_DELIVERY_CONTRACT_ID"],
      }) &&
      !allowOwnerProposalRequest(request, {
        enabled: process.env["NEROXA_OWNER_PROPOSAL_ENABLED"] === "true",
        actionPath: process.env["NEROXA_OWNER_PROPOSAL_ACTION_PATH"],
      })
    ) {
      return new Response(null, { status: 404, headers: { "Cache-Control": "no-store" } });
    }

    try {
      const handler = await getServerEntry();
      const response = await withProposalRequestBinding(request, () =>
        handler.fetch(request, env, ctx),
      );
      const normalized = await normalizeCatastrophicSsrResponse(response);
      if (!ownerHost) return normalized;
      const headers = new Headers(normalized.headers);
      headers.set("Cache-Control", "no-store");
      headers.set("Referrer-Policy", "no-referrer");
      headers.set("X-Frame-Options", "DENY");
      return new Response(normalized.body, { status: normalized.status, headers });
    } catch (error) {
      console.error(error);
      return new Response(renderErrorPage(), {
        status: 500,
        headers: { "content-type": "text/html; charset=utf-8" },
      });
    }
  },
};
