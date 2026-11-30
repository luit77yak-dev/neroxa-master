// Unmounted review UI. No production origin or admission is supplied by this component.
import { useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import type { NeroxaPlatformRole } from "@/features/master/clients/services";
import {
  canIssueOrdersPaymentReview,
  issueOrdersPaymentReview,
} from "./orders-payment-issue-review";
import type { Invoice } from "./types";

export function OrdersPaymentIssueReview({
  role,
  invoice,
  admittedOrigin,
}: {
  role: NeroxaPlatformRole | null;
  invoice: Invoice;
  admittedOrigin: string | null;
}) {
  const attempted = useRef(false);
  const [state, setState] = useState<"idle" | "pending" | "issued" | "failed">("idle");
  const [link, setLink] = useState<{ url: string; expiresAt: string } | null>(null);

  if (!admittedOrigin || !canIssueOrdersPaymentReview(role, invoice)) return null;
  const issue = async () => {
    if (attempted.current) return;
    attempted.current = true;
    setState("pending");
    try {
      setLink(await issueOrdersPaymentReview(role, invoice, admittedOrigin));
      setState("issued");
    } catch {
      setState("failed");
    }
  };

  return (
    <div className="space-y-3 rounded-lg border border-border p-3">
      <p className="text-sm text-muted-foreground">
        A emissão substitui o link anterior desta cobrança. Não confirma pagamento.
      </p>
      <Button disabled={state !== "idle"} onClick={() => void issue()}>
        {state === "pending" ? "Emitindo..." : "Emitir link de pagamento"}
      </Button>
      {link && (
        <>
          <p className="text-xs text-muted-foreground">
            Válido até {new Date(link.expiresAt).toLocaleString("pt-BR")}.
          </p>
          <input aria-label="Link de pagamento" readOnly value={link.url} className="w-full" />
        </>
      )}
      {state === "failed" && (
        <p role="alert" className="text-sm">
          Emissão não confirmada. Confira a cobrança antes de tentar novamente.
        </p>
      )}
    </div>
  );
}
