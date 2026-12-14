import { describe, expect, it } from "vitest";
import { prepareRegisteredContractCopy } from "./registered-contract-copy";

async function fixture() {
  const body = "Cláusula integral.\n\nTexto com acentos, espaços e <script>alert(1)</script>.\n";
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(body));
  const sha256 = Array.from(new Uint8Array(digest), (byte) =>
    byte.toString(16).padStart(2, "0"),
  ).join("");
  return {
    number: "NRX/001",
    title: "<img src=x>",
    version: 1,
    instrument: { body, sha256, version: 1 },
  };
}

describe("registered contract copy", () => {
  it("preserves the exact text and escapes the printable presentation", async () => {
    const document = await fixture();
    const result = await prepareRegisteredContractCopy(document);
    expect(result.text).toBe(document.instrument.body);
    expect(result.filename).toBe("neroxa-contrato-NRX_001");
    expect(result.html).toContain("&lt;script&gt;");
    expect(result.html).not.toContain("<script>");
    expect(result.html).not.toContain("<img");
    expect(result.html).toContain(document.instrument.sha256);
    expect(result.html).toContain("Não certifica assinatura");
  });

  it("rejects tampered text and mismatched versions", async () => {
    const document = await fixture();
    await expect(prepareRegisteredContractCopy({ ...document, version: 2 })).rejects.toThrow();
    await expect(
      prepareRegisteredContractCopy({
        ...document,
        instrument: { ...document.instrument, body: "Alterado" },
      }),
    ).rejects.toThrow();
  });
});
