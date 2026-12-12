import { useId, useRef, useState } from "react";
import { FileText } from "lucide-react";
import { Button } from "@/components/ui/button";
import { renderContractV1Draft } from "./contract-v1-preview";
import type { CommercialContract, CommercialProposal } from "./types";

type Props = {
  contract: CommercialContract;
  proposal: CommercialProposal | undefined;
  client: { id: string; legal_name: string | null; trade_name: string | null } | undefined;
};

export function ContractV1Preview({ contract, proposal, client }: Props) {
  const [open, setOpen] = useState(false);
  const triggerRef = useRef<HTMLButtonElement>(null);
  const previewId = useId();
  let html: string | null = null;
  let reason: string | null = null;
  if (open) {
    try {
      if (!proposal || !client) throw new Error("Proposta aceita ou cliente indisponível.");
      html = renderContractV1Draft(contract, proposal, client);
    } catch (cause) {
      reason = cause instanceof Error ? cause.message : "Não foi possível gerar a minuta.";
    }
  }

  const openPrintable = () => {
    if (!html) return;
    const url = URL.createObjectURL(new Blob([html], { type: "text/html;charset=utf-8" }));
    window.open(url, "_blank", "noopener,noreferrer");
    window.setTimeout(() => URL.revokeObjectURL(url), 60_000);
  };

  return (
    <>
      <Button
        ref={triggerRef}
        variant="outline"
        size="sm"
        className="mt-3 w-full sm:w-auto"
        aria-expanded={open}
        aria-controls={previewId}
        onClick={() => setOpen((current) => !current)}
      >
        <FileText className="h-4 w-4" />
        Prévia contratual V1.1
      </Button>
      {open && (
        <section
          id={previewId}
          aria-label="Prévia contratual V1.1"
          className="mt-3 min-w-0 space-y-3 rounded-xl border border-border p-3 sm:p-5"
        >
          <div className="flex flex-wrap items-center justify-between gap-2">
            <h3 className="font-semibold">Contrato NEROXA V1.1 — revisão interna</h3>
            <Button
              variant="outline"
              size="sm"
              onClick={() => {
                setOpen(false);
                triggerRef.current?.focus();
              }}
            >
              Fechar
            </Button>
          </div>
          <p className="text-sm text-muted-foreground">
            Minuta não assinável. Não representa cobrança, aceite ou emissão oficial. Os campos
            pendentes precisam ser completados e validados.
          </p>
          {reason && (
            <p role="alert" className="rounded-lg border border-destructive p-3 text-sm">
              {reason}
            </p>
          )}
          {html && (
            <>
              <iframe
                title="Prévia documental NEROXA V1.1"
                sandbox=""
                srcDoc={html}
                className="h-[58dvh] w-full rounded-lg border border-border bg-white"
              />
              <Button variant="outline" onClick={openPrintable}>
                Abrir para imprimir / salvar PDF
              </Button>
              <p className="text-xs text-muted-foreground">
                Na nova aba, use a função Imprimir do navegador e selecione Salvar como PDF. O
                arquivo é apenas uma minuta de revisão.
              </p>
            </>
          )}
        </section>
      )}
    </>
  );
}
