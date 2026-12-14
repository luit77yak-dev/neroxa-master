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
  options: { enabled: boolean; actionPath?: string | undefined },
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
  return (
    typeof proposalRecoveryId(url.search) === "string" &&
    !url.searchParams.has("token") &&
    !url.searchParams.has("flow")
  );
}

export function allowOwnerDeliveryRequest(
  request: Request,
  options: { enabled: boolean; actionPath?: string | undefined; contractId?: string | undefined },
) {
  const url = new URL(request.url);
  if (!options.enabled || !options.contractId || url.origin !== proposalOwnerOrigin) return false;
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
  if (proposalRecoveryId(url.search) !== options.contractId || url.searchParams.has("token"))
    return false;
  if (url.pathname === "/master-recovery") {
    return (
      url.searchParams.getAll("flow").length === 1 && url.searchParams.get("flow") === "contract"
    );
  }
  if (url.pathname !== "/assinar-contrato") return false;
  const review = url.searchParams.getAll("review");
  return (
    review.length === 0 ||
    (review.length === 1 && (review[0] === "training" || review[0] === "operational"))
  );
}
