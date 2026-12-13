import { verifyContractInstrument } from "./custom-commercial-transport";

type RegisteredInstrument = {
  body: string;
  sha256: string;
  version: number;
};

type Document = {
  number: string;
  title: string;
  version: number;
  instrument: RegisteredInstrument;
};

function escapeHtml(value: string) {
  return value
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

/** Presentation copy only; the registered UTF-8 text remains the authoritative instrument. */
export async function prepareRegisteredContractCopy(document: Document) {
  const { instrument, version } = document;
  await verifyContractInstrument(instrument, version);
  const filename = "neroxa-contrato-" + document.number.replace(/[^a-zA-Z0-9_-]/g, "_");
  const html = `<!doctype html><html lang="pt-BR"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>NEROXA — Cópia para conferência</title><style>
*{box-sizing:border-box}body{margin:0;background:#e6ede8;color:#17291e;font:11pt/1.55 Arial,sans-serif}
main{max-width:210mm;margin:12px auto;padding:12mm;background:white}
header{background:#06351f;color:white;padding:16px;border-right:10px solid #16a34a}
header strong{font-size:22pt;letter-spacing:2px}h1{font-size:18pt;overflow-wrap:anywhere}
.notice{border:1px solid #b9cebf;padding:10px;font-size:10pt}
article{white-space:pre-wrap;overflow-wrap:anywhere;orphans:3;widows:3}
footer{border-top:2px solid #087a33;padding-top:8px;font-size:9pt;overflow-wrap:anywhere}
@page{size:A4;margin:13mm}@media print{body{background:white}main{margin:0;padding:0}header{print-color-adjust:exact;-webkit-print-color-adjust:exact}}
</style></head><body><main><header><strong>NEROXA</strong><div>CONTRATO COMERCIAL</div></header>
<h1>${escapeHtml(document.title)}</h1>
<p>Contrato ${escapeHtml(document.number)} · versão ${version}</p>
<p class="notice">Cópia para conferência do instrumento registrado. Não certifica assinatura de nenhuma das partes. O SHA-256 identifica o texto UTF-8, não este HTML ou o PDF impresso.</p>
<article>${escapeHtml(instrument.body)}</article>
<footer>SHA-256 do instrumento: ${escapeHtml(instrument.sha256)}</footer></main></body></html>`;
  return { filename, html, text: instrument.body };
}
