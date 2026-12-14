import { describe, expect, it } from "vitest";
import { createHash } from "node:crypto";
import { fingerprintDraftDocument } from "./contract-document-fingerprint";

const identity = {
  organizationId: "org-a",
  contractId: "contract-a",
  proposalId: "proposal-a",
  contractVersion: 1,
};
const html = "<p>Minuta — implantação</p>";

describe("internal draft document fingerprint", () => {
  it("hashes exact UTF-8 bytes", async () => {
    const result = await fingerprintDraftDocument(identity, html);
    expect(result.documentSha256).toBe(createHash("sha256").update(html).digest("hex"));
    expect(result.byteLength).toBe(Buffer.byteLength(html));
  });

  it("is reproducible and detects changed bytes", async () => {
    const result = await fingerprintDraftDocument(identity, html);
    expect(await fingerprintDraftDocument({ ...identity }, html)).toEqual(result);
    expect((await fingerprintDraftDocument(identity, html + " ")).documentSha256).not.toBe(
      result.documentSha256,
    );
  });

  it("binds organization, contract, proposal and version independently", async () => {
    const original = await fingerprintDraftDocument(identity, html);
    for (const change of [
      { organizationId: "org-b" },
      { contractId: "contract-b" },
      { proposalId: "proposal-b" },
      { contractVersion: 2 },
    ]) {
      const result = await fingerprintDraftDocument({ ...identity, ...change }, html);
      expect(result.documentSha256).toBe(original.documentSha256);
      expect(result.bindingSha256).not.toBe(original.bindingSha256);
    }
  });

  it("freezes a separate identity object", async () => {
    const input = { ...identity };
    const result = await fingerprintDraftDocument(input, html);
    input.organizationId = "org-b";
    expect(result.identity.organizationId).toBe("org-a");
    expect(Object.isFrozen(result)).toBe(true);
    expect(Object.isFrozen(result.identity)).toBe(true);
  });

  it("rejects missing or invalid identity fields and empty content", async () => {
    for (const change of [
      { organizationId: "" },
      { contractId: " x" },
      { proposalId: "" },
      { contractVersion: 0 },
      { contractVersion: 1.5 },
    ]) {
      await expect(fingerprintDraftDocument({ ...identity, ...change }, html)).rejects.toThrow();
    }
    await expect(fingerprintDraftDocument(identity, "")).rejects.toThrow();
  });
});
