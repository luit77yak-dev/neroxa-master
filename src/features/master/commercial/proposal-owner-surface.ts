import { proposalAccessPath, proposalRecoveryId } from "./proposal-recovery";

export const proposalOwnerOrigin = "https://propostas.neroxa.ia.br";

// A previously sent proposal needs only its authenticated owner URL, not a
// second mutation or a new staff transport lease. DRAFT still requires a receipt.
export async function prepareOwnerProposalLink(
  id: string,
  status: string,
  sendAndVerify: () => Promise<void>,
) {
  if (status !== "DRAFT" && status !== "SENT") {
    throw new Error("Proposta indisponível para compartilhamento.");
  }
  const link = proposalOwnerOrigin + proposalAccessPath(id);
  if (status === "DRAFT") await sendAndVerify();
  return link;
}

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
