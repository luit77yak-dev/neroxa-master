export type DraftDocumentIdentity = Readonly<{
  organizationId: string;
  contractId: string;
  proposalId: string;
  contractVersion: number;
}>;

export type DraftDocumentFingerprint = Readonly<{
  format: "NEROXA_INTERNAL_DRAFT_V1";
  algorithm: "SHA-256";
  identity: DraftDocumentIdentity;
  documentSha256: string;
  bindingSha256: string;
  byteLength: number;
}>;

async function sha256(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

/** Internal review fingerprint only; not a signature, persistent snapshot or authorization. */
export async function fingerprintDraftDocument(
  identity: DraftDocumentIdentity,
  html: string,
): Promise<DraftDocumentFingerprint> {
  const { organizationId, contractId, proposalId, contractVersion } = identity;
  const ids = [organizationId, contractId, proposalId];
  if (ids.some((id) => typeof id !== "string" || !id.trim() || id !== id.trim())) {
    throw new Error("Identificação documental inválida.");
  }
  if (!Number.isSafeInteger(contractVersion) || contractVersion < 1) {
    throw new Error("Versão contratual inválida.");
  }
  if (typeof html !== "string" || !html.trim()) throw new Error("Documento vazio.");

  const format = "NEROXA_INTERNAL_DRAFT_V1" as const;
  const documentSha256 = await sha256(html);
  const byteLength = new TextEncoder().encode(html).byteLength;
  const bindingSha256 = await sha256(
    JSON.stringify([format, ...ids, contractVersion, documentSha256, byteLength]),
  );
  return Object.freeze({
    format,
    algorithm: "SHA-256",
    identity: Object.freeze({ organizationId, contractId, proposalId, contractVersion }),
    documentSha256,
    bindingSha256,
    byteLength,
  });
}
