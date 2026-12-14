import { prepareDocumentDraftAmounts } from "./contract-draft-amounts";
import { CONTRACT_V11_FOOD, CONTRACT_V11_TERMS } from "./contract-v11-terms";
import { reviewScope } from "./contract-scope";
import type { CommercialContract, CommercialProposal } from "./types";
import { promissaoProposalNotes } from "./custom-commercial-transport";

const PENDING = "[PENDENTE]";
const money = (cents: number) =>
  new Intl.NumberFormat("pt-BR", { style: "currency", currency: "BRL" }).format(cents / 100);

function escapeHtml(value: string) {
  return value
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

const paragraph = (value: string) => `<p>${escapeHtml(value)}</p>`;
const heading = (value: string) => `<h2>${escapeHtml(value)}</h2>`;
const row = (label: string, value: string) =>
  `<tr><th scope="row">${escapeHtml(label)}</th><td>${escapeHtml(value)}</td></tr>`;
const page = (number: number, title: string, body: string) => `
<section class="page">
  <header><strong>NEROXA</strong><span>CONTRACTS / V1.1</span></header>
  <div class="warning">MINUTA INTERNA · NÃO ASSINAR · NÃO ENVIAR AO CLIENTE</div>
  <div class="section-number">${number} / MODELO V1</div>
  <h1>${escapeHtml(title)}</h1>
  ${body}
  <footer>NEROXA · Serviços tecnológicos · Minuta interna</footer>
</section>`;

const css = `
* { box-sizing: border-box; }
html { color-scheme: light; }
body { margin: 0; background: #e6ede8; color: #17291e; font: 10.5pt/1.45 Arial, sans-serif; }
.page { max-width: 210mm; margin: 12px auto; padding: 12mm 13mm; background: white; overflow-wrap: anywhere; }
header { display: flex; justify-content: space-between; align-items: center; padding: 12px 16px; background: #06351f; color: white; border-right: 12px solid #16a34a; }
header strong { font-size: 25pt; letter-spacing: 3px; }
header span { font-size: 9pt; }
.warning { border: 1px solid #99651b; background: #fff6df; color: #624100; padding: 7px; margin: 12px 0; font-weight: bold; font-size: 9pt; }
.section-number { color: #087a33; font-size: 9pt; font-weight: bold; letter-spacing: 1px; }
h1 { color: #06351f; font-size: 19pt; line-height: 1.15; margin: 7px 0 15px; }
h2 { color: white; background: #087a33; border-left: 5px solid #24c55e; padding: 6px 9px; font-size: 11pt; margin: 13px 0 6px; break-after: avoid; }
p { margin: 6px 0; orphans: 3; widows: 3; }
table { width: 100%; border-collapse: collapse; margin: 8px 0; }
th, td { border: 1px solid #cbdacf; padding: 7px; text-align: left; vertical-align: top; }
th { background: #e7f4e8; width: 43%; color: #06351f; }
tr { break-inside: avoid; }
footer { margin-top: 16px; border-top: 2px solid #087a33; padding-top: 7px; color: #42604d; font-size: 9pt; }
@page { size: A4; margin: 10mm; }
@media print {
  body { background: white; }
  .page { max-width: none; margin: 0; padding: 0; break-after: page; }
  .page:last-child { break-after: auto; }
  header, .warning, h2, th { print-color-adjust: exact; -webkit-print-color-adjust: exact; }
}
`;

// V1.1 clauses remain a legal-review candidate. Replace only incompatible deferred terms.
function documentClause(value: string, deferred: boolean, setupAtDelivery: boolean) {
  if (!deferred) return value;
  if (value.startsWith("3.1.")) {
    const setup = setupAtDelivery
      ? "A implantação única é devida na entrega documentada do sistema."
      : "O vencimento da implantação única será definido expressamente.";
    return `3.1. A implantação e o treinamento dependem da formalização e dos requisitos do Anexo A. ${setup} Não se exige pagamento antecipado da mensalidade.`;
  }
  if (value.startsWith("3.2.")) {
    return "3.2. O aceite operacional exige teste efetivo e confirmação expressa documentada da CONTRATANTE após a entrega do escopo. Silêncio, assinatura contratual ou treinamento não constituem aceite operacional. Divergências devem ser tratadas antes do aceite.";
  }
  if (value.startsWith("4.1.")) {
    const setup = setupAtDelivery
      ? "A implantação tem valor único indicado no Anexo A e é devida na entrega documentada do sistema."
      : "A implantação tem valor único indicado no Anexo A.";
    return `4.1. ${setup} A primeira mensalidade somente se torna exigível após aceite operacional expresso e documentado, conforme vencimento acordado. Não há mensalidade antecipada, nem cobrança conjunta obrigatória antes do aceite.`;
  }
  if (value.startsWith("6.1.")) {
    return "6.1. O contrato vigora desde a assinatura, por prazo indeterminado, sem fidelidade mínima ou multa de cancelamento. O aviso de cancelamento será definido no Anexo A; não autoriza mensalidade anterior ao aceite operacional nem cobrança de serviços não prestados.";
  }
  return value;
}

/** Internal visual review only: no signature evidence, persistent snapshot or billing mutation. */
export function renderContractV1Draft(
  contract: Parameters<typeof prepareDocumentDraftAmounts>[0] &
    Pick<CommercialContract, "title" | "contract_number">,
  proposal: Parameters<typeof prepareDocumentDraftAmounts>[1] &
    Partial<Pick<CommercialProposal, "notes">>,
  client: { id: string; legal_name: string | null; trade_name: string | null },
) {
  const amounts = prepareDocumentDraftAmounts(contract, proposal);
  const scope = reviewScope(contract);
  const deferred = amounts.mode === "DEFERRED";
  const setupAtDelivery =
    deferred &&
    amounts.setupCents === 14990 &&
    amounts.monthlyCents === 9990 &&
    proposal.notes === promissaoProposalNotes;
  const scopeText =
    scope.kind === "custom" ? scope.labels.join("; ") : "Conforme anexo validado [PENDENTE]";
  const firstPayment =
    amounts.firstPaymentCents === null
      ? setupAtDelivery
        ? "Implantação única na entrega documentada. Mensalidade somente após aceite operacional expresso."
        : "Implantação única; vencimento a definir. Mensalidade somente após aceite operacional expresso."
      : money(amounts.firstPaymentCents);
  if (client.id !== contract.client_id) throw new Error("Cliente divergente do contrato.");
  const title = contract.title.trim() || PENDING;
  const pages = [
    page(
      1,
      "Contrato de licenciamento de software, implantação e serviços tecnológicos",
      paragraph(
        `Modelo V1.1 · Contrato nº ${contract.contract_number || PENDING} · Data ${PENDING}`,
      ) +
        heading("Identificação das partes") +
        paragraph(
          `CONTRATADA (NEROXA): nome civil ou razão social ${PENDING}, CPF/CNPJ ${PENDING}, endereço ${PENDING}, e-mail ${PENDING}, telefone ${PENDING}, representante legal ${PENDING}.`,
        ) +
        paragraph(
          `CONTRATANTE: ${client.legal_name || PENDING}, nome fantasia ${client.trade_name || PENDING}, CPF/CNPJ ${PENDING}, endereço ${PENDING}, e-mail ${PENDING}, telefone ${PENDING}, representante legal e cargo ${PENDING}.`,
        ) +
        heading("Anexo A — Pedido comercial (parte integrante)") +
        paragraph(
          `Referência comercial: ${title}. Sistema e plano (identificação completa): ${PENDING}.`,
        ) +
        paragraph(
          `Unidade(s) autorizada(s): ${PENDING}. Endereço de acesso/domínio: ${PENDING}. Responsável operacional: ${PENDING}.`,
        ) +
        `<table><tbody>${row("Implantação", money(amounts.setupCents))}${row("Mensalidade", money(amounts.monthlyCents))}${row("Condição inicial", firstPayment)}${row("Adicionais / discriminação", PENDING)}</tbody></table>` +
        paragraph(
          "Valores registrados na proposta aceita. A tabela de referência dos três planos do modelo original não é uma oferta adicional; apenas os valores e o plano efetivamente contratados vinculam as partes.",
        ) +
        paragraph(
          `Meio de pagamento: ${PENDING} | Vencimento inicial: ${setupAtDelivery ? "implantação na entrega documentada" : PENDING} | Vencimentos seguintes: dia ${PENDING} | Prazo de implantação após requisitos completos: ${PENDING} dias úteis.`,
        ) +
        paragraph(
          `Recursos: ${scopeText}. Limites, integrações e exclusões: preencher Anexo B. Domínio e custos externos: ${PENDING}. Canal de suporte: ${PENDING}. Horário de atendimento: ${PENDING}, horário de Brasília. Política de backup e retenção: ${PENDING}. Contato de privacidade: ${PENDING}.`,
        ) +
        paragraph(
          "Ao assinar, as partes aceitam este quadro, as condições gerais e os anexos preenchidos. Campos essenciais devem ser completados antes da assinatura; não contratar funcionalidades indisponíveis.",
        ),
    ),
    ...CONTRACT_V11_TERMS.map((part, index) =>
      page(
        index + 2,
        part.title,
        part.sections
          .map((section) => {
            const paragraphs = section.paragraphs.map((value) =>
              paragraph(documentClause(value, deferred, setupAtDelivery)),
            );
            return heading(section.title) + paragraphs.join("");
          })
          .join(""),
      ),
    ),
    page(
      5,
      "Escopo específico e assinaturas",
      paragraph("Anexo B • Preenchimento obrigatório antes da contratação.") +
        heading("10. Especificação do produto contratado") +
        paragraph(`Sistema: ${PENDING} | Plano: ${PENDING} | Estabelecimento/unidade: ${PENDING}`) +
        paragraph(`Escopo negociado: ${scopeText}.`) +
        (deferred
          ? paragraph(
              "WhatsApp automático, interpretação de áudio e importação automática de marketplaces não integram esta versão.",
            )
          : "") +
        `<table><tbody>${[
          "Interface pública e painel",
          "Operações e módulos",
          "Pagamentos e integrações",
          "Hospedagem e domínio",
          "Dados e continuidade",
          "Exclusões e adicionais",
        ]
          .map((label) => row(label, PENDING))
          .join("")}</tbody></table>` +
        heading("11. Condições específicas — NEROXA Food (se contratado)") +
        CONTRACT_V11_FOOD.map(paragraph).join("") +
        heading("12. Aceite e assinaturas") +
        paragraph(
          "As partes declaram ter lido e aceitado o contrato e seus anexos, inclusive valores, funcionalidades, limites e condições de encerramento. Local e data: [PENDENTE].",
        ) +
        paragraph(
          "Assinaturas indisponíveis nesta minuta de revisão. Testemunhas, se utilizadas: [PENDENTE].",
        ),
    ),
  ];
  return `<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"><title>NEROXA — Minuta interna V1</title><style>${css}</style></head><body>${pages.join("")}</body></html>`;
}
