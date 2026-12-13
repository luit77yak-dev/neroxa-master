import { createHash } from "node:crypto";
import { describe, expect, it } from "vitest";
import { validateInstrument } from "./private-instrument-preflight.mjs";

const body = Buffer.from(
  "Documento sintético de teste. ".repeat(5) + "Texto com acentuação e valores de exemplo.",
);
const review = {
  contract_id: "10000000-0000-4000-8000-000000000002",
  version: 1,
  sha256: createHash("sha256").update(body).digest("hex"),
  review_reference: "synthetic-review",
};

describe("private instrument preflight", () => {
  it("accepts exact bytes and returns only non-registration metadata", () => {
    expect(validateInstrument(body, review)).toEqual({
      result: "PRIVATE_INSTRUMENT_PREFLIGHT_PASS",
      version: 1,
      sha256: review.sha256,
      production_db: false,
      registered: false,
      signed: false,
    });
  });

  it("rejects text drift, including a trailing newline", () => {
    expect(() => validateInstrument(Buffer.concat([body, Buffer.from("\n")]), review)).toThrow(
      "INSTRUMENT_DIGEST_MISMATCH",
    );
  });

  it("rejects draft markers even when the digest matches", () => {
    const draft = Buffer.concat([body, Buffer.from(" [a pactuar]")]);
    expect(() =>
      validateInstrument(draft, {
        ...review,
        sha256: createHash("sha256").update(draft).digest("hex"),
      }),
    ).toThrow("INSTRUMENT_DRAFT_MARKER");
  });

  it("rejects malformed review metadata and invalid UTF-8", () => {
    expect(() => validateInstrument(body, { ...review, version: 0 })).toThrow(
      "REVIEW_METADATA_INVALID",
    );
    expect(() => validateInstrument(Buffer.from([0xff]), review)).toThrow(
      "INSTRUMENT_ENCODING_INVALID",
    );
  });
});
