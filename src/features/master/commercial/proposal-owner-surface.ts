import { proposalRecoveryId } from "./proposal-recovery";

export const proposalOwnerOrigin = "https://propostas.neroxa.ia.br";

export function isProposalOwnerHost(request: Request) {
  return new URL(request.url).hostname === "propostas.neroxa.ia.br";
}

export function isOwnerProposalAction(action: string) {
  return action === "review_proposal" || action === "decide_proposal";
}

export function allowOwnerProposalRequest(
  request: Request,
  options: { enabled: boolean; actionPath?: string },
) {
  const url = new URL(request.url);
  if (!options.enabled || url.origin !== proposalOwnerOrigin) return false;

  if (request.method === "POST") {
    return (
      typeof options.actionPath === "string" &&
      /^\/_serverFn\/[A-Za-z0-9_-]+$/.test(options.actionPath) &&
      url.pathname === options.actionPath &&
      !url.search &&
      request.headers.get("origin") === proposalOwnerOrigin
    );
  }

  if (request.method !== "GET" && request.method !== "HEAD") return false;
  if (!["/proposta-publica", "/master-recovery"].includes(url.pathname)) return false;
  return typeof proposalRecoveryId(url.search) === "string" && !url.searchParams.has("token");
}
