import { describe, expect, it } from "vitest";
import {
  commercialActionSchema,
  commercialPayload,
  resolveProposalStageId,
  verifyProposalStageDraftReceipt,
  verifyProposalStageSentReceipt,
} from "./custom-commercial-transport";

const id = "61000000-0000-4000-8000-000000000099";
const clientId = "30000000-0000-4000-8000-000000000001";
const planId = "50000000-0000-4000-8000-000000000001";
const config = { enabled: true, proposalId: id, clientId };

describe("proposal-only stage", () => {
  it("pins the authorized proposal on the server and never accepts an arbitrary client", () => {
    const action = commercialActionSchema.parse({ action: "create_proposal_draft", clientId });
    expect(resolveProposalStageId(action, config)).toBe(id);
    expect(commercialPayload(action)).toEqual({});
    expect(() => resolveProposalStageId(action, { ...config, clientId: planId })).toThrow();
    expect(() => resolveProposalStageId(action, { ...config, enabled: false })).toThrow();
    expect(() => commercialActionSchema.parse({ ...action, id })).toThrow();
  });

  it("allows only the configured proposal to be sent, reviewed or decided", () => {
    for (const action of ["send_proposal", "review_proposal"] as const) {
      expect(resolveProposalStageId({ action, id }, config)).toBe(id);
      expect(() => resolveProposalStageId({ action, id: planId }, config)).toThrow();
    }
    expect(() => resolveProposalStageId({ action: "issue_contract", id }, config)).toThrow();
    expect(() => resolveProposalStageId({ action: "training_snapshot", id }, config)).toThrow();
    expect(() => resolveProposalStageId({ action: "review_operational", id }, config)).toThrow();
  });

  it("rejects changed prices, identity and unexpected billing in receipts", () => {
    const draft = {
      id,
      client_id: clientId,
      plan_id: planId,
      status: "DRAFT",
      recurring_value: 99.9,
      setup_value: 149.9,
      currency: "BRL",
      scope: [
        "assist_textual",
        "catalogo",
        "central",
        "clientes",
        "cozinha",
        "historico",
        "loja",
        "pdv",
        "registro_externo",
        "suporte",
        "tv",
      ],
      proposal_sent: false,
      billing_started: false,
    };
    expect(verifyProposalStageDraftReceipt(draft, clientId, id)).toEqual(draft);
    for (const scope of [["central"], [...draft.scope].reverse(), [...draft.scope, "whatsapp"]]) {
      expect(() => verifyProposalStageDraftReceipt({ ...draft, scope }, clientId, id)).toThrow();
    }
    expect(() => verifyProposalStageDraftReceipt({ ...draft, setup_value: 0 }, clientId)).toThrow();
    expect(() => verifyProposalStageDraftReceipt(draft, planId)).toThrow();
    expect(() =>
      verifyProposalStageDraftReceipt({ ...draft, billing_started: true }, clientId),
    ).toThrow();
    const sent = { id, status: "SENT", billing_started: false };
    expect(verifyProposalStageSentReceipt(sent, id)).toEqual(sent);
    expect(() => verifyProposalStageSentReceipt(sent, planId)).toThrow();
    expect(() => verifyProposalStageSentReceipt({ ...sent, billing_started: true }, id)).toThrow();
  });
});
