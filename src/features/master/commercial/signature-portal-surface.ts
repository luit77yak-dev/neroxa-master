import { z } from "zod";
import { proposalOwnerOrigin } from "./proposal-owner-surface";

const uuid = z.string().uuid();
export const masterSignatureOrigin = "https://master.neroxa.ia.br";

export function isCustomerSignatureAction(action: string) {
  return action === "review_contract" || action === "customer_sign";
}

export function isPrivateSignatureAction(action: string) {
  return (
    isCustomerSignatureAction(action) ||
    action === "issue_contract" ||
    action === "review_provider_contract" ||
    action === "provider_sign"
  );
}

export function privateSignatureLink(id: string, provider: boolean) {
  const path = "/assinar-contrato?customId=" + encodeURIComponent(uuid.parse(id));
  return provider ? masterSignatureOrigin + path + "&review=provider" : proposalOwnerOrigin + path;
}

// Separate ingress from proposals; neither a proposal link nor a legacy token is sufficient.
export function allowOwnerSignatureRequest(
  request: Request,
  options: { enabled: boolean; actionPath?: string; contractId?: string },
) {
  const url = new URL(request.url);
  const contract = uuid.safeParse(options.contractId);
  if (!options.enabled || !contract.success || url.origin !== proposalOwnerOrigin) return false;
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
  const params = Array.from(url.searchParams.entries());
  return (
    url.pathname === "/assinar-contrato" &&
    params.length === 1 &&
    params[0][0] === "customId" &&
    params[0][1] === contract.data
  );
}
