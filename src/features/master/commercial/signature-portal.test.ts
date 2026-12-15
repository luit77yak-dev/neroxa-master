import { describe, expect, it } from "vitest";
import { allowOwnerProposalRequest, proposalOwnerOrigin } from "./proposal-owner-surface";
import {
  allowOwnerSignatureRequest,
  isCustomerSignatureAction,
  isPrivateSignatureAction,
  masterSignatureOrigin,
  privateSignatureLink,
} from "./signature-portal-surface";
import {
  readPrivateSignatureCompletion,
  readPrivateSignatureReview,
} from "./signature-portal-receipt";

const id = "70000000-0000-4000-8000-000000000099";
const other = "70000000-0000-4000-8000-000000000098";
const options = {
  enabled: true,
  actionPath: "/_serverFn/frozen-signature",
  contractId: id,
};

describe("independent signature ingress", () => {
  it("allows only the pinned contract on the owner host", () => {
    const url = privateSignatureLink(id, false);
    expect(allowOwnerSignatureRequest(new Request(url), options)).toBe(true);
    const disabled = { ...options, enabled: false };
    expect(allowOwnerSignatureRequest(new Request(url), disabled)).toBe(false);
    expect(allowOwnerProposalRequest(new Request(url), { enabled: true })).toBe(false);
    const denied = [
      privateSignatureLink(other, false),
      privateSignatureLink(id, true),
      url + "&review=provider",
      url + "&review=training",
      url + "&token=legacy",
      url + "&customId=" + id,
      proposalOwnerOrigin + "/proposta-publica?customId=" + id,
    ];
    for (const path of denied) {
      expect(allowOwnerSignatureRequest(new Request(path), options)).toBe(false);
    }
  });

  it("allows only the pinned same-origin endpoint and excludes downstream actions", () => {
    const post = (path: string, origin: string) =>
      new Request(proposalOwnerOrigin + path, { method: "POST", headers: { origin } });
    const allowed = post(options.actionPath, proposalOwnerOrigin);
    expect(allowOwnerSignatureRequest(allowed, options)).toBe(true);
    const crossOrigin = post(options.actionPath, masterSignatureOrigin);
    expect(allowOwnerSignatureRequest(crossOrigin, options)).toBe(false);
    const wrong = post("/_serverFn/proposal", proposalOwnerOrigin);
    expect(allowOwnerSignatureRequest(wrong, options)).toBe(false);
    expect(isCustomerSignatureAction("customer_sign")).toBe(true);
    expect(isCustomerSignatureAction("provider_sign")).toBe(false);
    expect(isPrivateSignatureAction("issue_contract")).toBe(true);
    for (const action of [
      "decide_proposal",
      "training_create",
      "accept_operational",
      "start_billing",
    ]) {
      expect(isPrivateSignatureAction(action)).toBe(false);
    }
  });
});

async function fixture() {
  const body = "Synthetic contract document. ".repeat(6);
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(body));
  const bytes = new Uint8Array(digest);
  const sha256 = Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
  const document = { contract_id: id, version: 1, instrument: { body, version: 1, sha256 } };
  const review = {
    document,
    signingAvailable: true,
    signature_status: "PENDING_CUSTOMER",
    contract_status: "DRAFT",
    billing_started: false,
  };
  const receipt = {
    ok: true,
    contract_id: id,
    version: 1,
    sha256,
    party: "CUSTOMER",
    signature_status: "PENDING_NEROXA",
    contract_status: "DRAFT",
    billing_started: false,
  };
  return { document, review, receipt, sha256 };
}

describe("exact receipt presentation", () => {
  it("does not allow a mismatched or tampered packet", async () => {
    const { review, document } = await fixture();
    await expect(readPrivateSignatureReview(review, id, "CUSTOMER")).resolves.toEqual(review);
    await expect(readPrivateSignatureReview(review, other, "CUSTOMER")).rejects.toThrow();
    const changed = { ...document, instrument: { ...document.instrument, body: "changed" } };
    const bad = { ...review, document: changed };
    await expect(readPrivateSignatureReview(bad, id, "CUSTOMER")).rejects.toThrow();
    await expect(readPrivateSignatureReview(review, id, "ISSUE")).rejects.toThrow();
    await expect(readPrivateSignatureReview(review, id, "PROVIDER")).rejects.toThrow();
  });

  it("requires the full exact receipt and separates customer and provider", async () => {
    const { receipt, sha256 } = await fixture();
    const expected = { id, sha256, provider: false };
    expect(readPrivateSignatureCompletion(receipt, expected)).toEqual(receipt);
    expect(() => readPrivateSignatureCompletion({ ok: true }, expected)).toThrow();
    const wrongParty = { ...expected, provider: true };
    expect(() => readPrivateSignatureCompletion(receipt, wrongParty)).toThrow();
    const charged = { ...receipt, billing_started: true };
    expect(() => readPrivateSignatureCompletion(charged, expected)).toThrow();
    const wrongHash = { ...receipt, sha256: "a".repeat(64) };
    expect(() => readPrivateSignatureCompletion(wrongHash, expected)).toThrow();
  });
});
