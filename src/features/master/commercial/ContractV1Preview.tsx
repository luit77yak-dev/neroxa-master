import { useRef, useState } from "react";
import { FileText } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "@/components/ui/dialog";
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
        onClick={() => setOpen(true)}
      >
        <FileText className="h-4 w-4" />
        Prévia contratual V1.1
      </Button>
      <Dialog open={open} onOpenChange={setOpen}>
        {open && (
          <DialogContent
            className="max-h-[90dvh] w-[95vw] max-w-5xl overflow-y-auto p-4 sm:w-[95vw] sm:p-6"
            onCloseAutoFocus={(event) => {
              event.preventDefault();
              triggerRef.current?.focus();
            }}
          >
            <div className="flex flex-wrap items-center justify-between gap-2">
              <DialogTitle>Contrato NEROXA V1.1 — revisão interna</DialogTitle>
              <Button variant="outline" size="sm" onClick={() => setOpen(false)}>
                Fechar
              </Button>
            </div>
            <DialogDescription>
              Minuta não assinável. Não representa cobrança, aceite ou emissão oficial. Os campos
              pendentes precisam ser completados e validados.
            </DialogDescription>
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
          </DialogContent>
        )}
      </Dialog>
    </>
  );
}
