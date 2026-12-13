import { createHash } from "node:crypto";
import { readFileSync, realpathSync, statSync } from "node:fs";
import { isAbsolute, relative, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const root = fileURLToPath(new URL("../../", import.meta.url));

export function validateInstrument(bytes, review) {
  if (
    !review ||
    typeof review !== "object" ||
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(
      review.contract_id ?? "",
    ) ||
    !Number.isInteger(review.version) ||
    review.version < 1 ||
    review.version > 2147483647 ||
    typeof review.sha256 !== "string" ||
    !/^[a-f0-9]{64}$/.test(review.sha256) ||
    typeof review.review_reference !== "string" ||
    review.review_reference.trim().length < 3 ||
    review.review_reference.trim().length > 300
  ) {
    throw new Error("REVIEW_METADATA_INVALID");
  }
  if (bytes.length > 48000) throw new Error("INSTRUMENT_SIZE_INVALID");
  let body;
  try {
    body = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes);
  } catch {
    throw new Error("INSTRUMENT_ENCODING_INVALID");
  }
  if (body.startsWith("\uFEFF") || body.includes("\0")) {
    throw new Error("INSTRUMENT_ENCODING_INVALID");
  }
  const length = [...body.trim()].length;
  if (length < 100 || length > 12000) throw new Error("INSTRUMENT_SIZE_INVALID");
  if (
    /\[[^\]\n]*(?:a pactuar|a confirmar|preencher|pendente|●)[^\]\n]*\]/iu.test(body) ||
    /minuta confidencial|minuta não assinável|não assinar sem revisão|\bHOLD\b/iu.test(body)
  ) {
    throw new Error("INSTRUMENT_DRAFT_MARKER");
  }
  const digest = createHash("sha256").update(bytes).digest("hex");
  if (digest !== review.sha256) throw new Error("INSTRUMENT_DIGEST_MISMATCH");
  return {
    result: "PRIVATE_INSTRUMENT_PREFLIGHT_PASS",
    version: review.version,
    sha256: digest,
    production_db: false,
    registered: false,
    signed: false,
  };
}

function privateFile(path, maxBytes) {
  const actual = realpathSync(resolve(path));
  const inside = relative(realpathSync(root), actual);
  if (inside === "" || (!inside.startsWith("../") && inside !== ".." && !isAbsolute(inside))) {
    throw new Error("PRIVATE_FILE_MUST_BE_OUTSIDE_REPOSITORY");
  }
  const stat = statSync(actual);
  if (!stat.isFile() || (stat.mode & 0o077) !== 0 || stat.size > maxBytes) {
    throw new Error("PRIVATE_FILE_REQUIRED");
  }
  const bytes = readFileSync(actual);
  if (bytes.length > maxBytes) throw new Error("PRIVATE_FILE_REQUIRED");
  return bytes;
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  try {
    if (process.argv.length !== 4) throw new Error("USAGE");
    const body = privateFile(process.argv[2], 48000);
    const review = JSON.parse(privateFile(process.argv[3], 4096).toString("utf8"));
    console.log(JSON.stringify(validateInstrument(body, review)));
  } catch {
    // Never echo paths, text, review metadata, or parser errors.
    console.error("PRIVATE_INSTRUMENT_PREFLIGHT_BLOCKED");
    process.exitCode = 1;
  }
}
