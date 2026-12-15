import { describe, expect, it, vi } from "vitest";
import {
  allowOwnerProposalRequest,
  isOwnerProposalAction,
  prepareOwnerProposalLink,
  proposalOwnerOrigin,
} from "./proposal-owner-surface";

const id = "61000000-0000-4000-8000-000000000099";
const options = { enabled: true, actionPath: "/_serverFn/frozen-proposal" };
const page = "/proposta-publica?customId=" + id;

describe("external proposal ingress", () => {
  it("defaults closed and accepts only owner proposal and recovery pages", () => {
    expect(allowOwnerProposalRequest(new Request(proposalOwnerOrigin + page), options)).toBe(true);
    expect(
      allowOwnerProposalRequest(new Request(proposalOwnerOrigin + page), { enabled: false }),
    ).toBe(false);
    for (const path of [
      "/master",
      "/master-comercial",
      "/master-recovery",
      "/proposta-publica?token=legacy",
      page + "&token=legacy",
      page + "&customId=" + id,
    ]) {
      expect(allowOwnerProposalRequest(new Request(proposalOwnerOrigin + path), options)).toBe(
        false,
      );
    }
    expect(
      allowOwnerProposalRequest(
        new Request(proposalOwnerOrigin + "/master-recovery?customId=" + id + "&code=auth"),
        options,
      ),
    ).toBe(true);
  });

  it("allows just the pinned same-origin POST endpoint", () => {
    const post = (path: string, origin: string) =>
      new Request(proposalOwnerOrigin + path, { method: "POST", headers: { origin } });
    expect(allowOwnerProposalRequest(post(options.actionPath, proposalOwnerOrigin), options)).toBe(
      true,
    );
    expect(
      allowOwnerProposalRequest(post("/_serverFn/unrelated", proposalOwnerOrigin), options),
    ).toBe(false);
    expect(
      allowOwnerProposalRequest(post(options.actionPath, "https://master.neroxa.ia.br"), options),
    ).toBe(false);
    expect(
      allowOwnerProposalRequest(post(options.actionPath, proposalOwnerOrigin), {
        enabled: true,
      }),
    ).toBe(false);
  });

  it("does not classify staff or downstream actions as owner actions", () => {
    expect(isOwnerProposalAction("review_proposal")).toBe(true);
    expect(isOwnerProposalAction("decide_proposal")).toBe(true);
    for (const action of [
      "create_proposal_draft",
      "send_proposal",
      "issue_contract",
      "start_billing",
    ]) {
      expect(isOwnerProposalAction(action)).toBe(false);
    }
  });
});

describe("owner proposal link recovery", () => {
  it("recovers a SENT link without a second send or active staff lease", async () => {
    const send = vi.fn(async () => {
      throw new Error("expired staff lease");
    });
    expect(await prepareOwnerProposalLink(id, "SENT", send)).toBe(proposalOwnerOrigin + page);
    expect(send).not.toHaveBeenCalled();
  });

  it("requires confirmed send for a draft", async () => {
    const send = vi.fn(async () => {});
    expect(await prepareOwnerProposalLink(id, "DRAFT", send)).toBe(proposalOwnerOrigin + page);
    expect(send).toHaveBeenCalledTimes(1);
    const failed = vi.fn(async () => {
      throw new Error("receipt not verified");
    });
    await expect(prepareOwnerProposalLink(id, "DRAFT", failed)).rejects.toThrow(
      "receipt not verified",
    );
  });

  it("rejects malformed identifiers and other statuses before sending", async () => {
    const send = vi.fn(async () => {});
    await expect(prepareOwnerProposalLink("//example.invalid", "DRAFT", send)).rejects.toThrow();
    for (const status of ["ACCEPTED", "REJECTED", "NEGOTIATION", "EXPIRED", "CANCELLED"]) {
      await expect(prepareOwnerProposalLink(id, status, send)).rejects.toThrow();
    }
    expect(send).not.toHaveBeenCalled();
  });
});
