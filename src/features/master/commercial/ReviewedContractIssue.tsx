import { useState } from "react";
import { Button } from "@/components/ui/button";
import { supabase } from "@/integrations/supabase/client";
import { CommercialMfa, commercialMfaSession } from "./CommercialMfa";
import { callReviewedSignature } from "./custom-commercial-client";
import { readPrivateSignatureReview } from "./signature-portal-receipt";
import { privateSignatureLink } from "./signature-portal-surface";

export function ReviewedContractIssue({ id, onIssued }: { id: string; onIssued: () => void }) {
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [link, setLink] = useState<string | null>(null);
  const [mfa, setMfa] = useState<{ userId: string; factorId: string | null } | null>(null);

  const issue = async () => {
    if (busy || mfa || link) return;
    setBusy(true);
    setMessage("");
    try {
      const { data, error } = await supabase.auth.getSession();
      if (error || !data.session) throw new Error("Entre com sua conta para continuar.");
      const userId = data.session.user.id;
      const { data: assurance, error: assuranceError } =
        await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
      if (assuranceError) throw assuranceError;
      if (assurance.currentLevel !== "aal2") {
        const { data: factors, error: factorError } = await supabase.auth.mfa.listFactors();
        if (factorError) throw factorError;
        await commercialMfaSession(userId);
        setMfa({ userId, factorId: factors.totp.find((f) => f.status === "verified")?.id ?? null });
        return;
      }
      if (!window.confirm("Emitir o instrumento integral autorizado, sem assinar ou cobrar?")) {
        return;
      }
      await commercialMfaSession(userId);
      const result = await callReviewedSignature({ id, action: "issue_contract" });
      await readPrivateSignatureReview(result, id, "ISSUE");
      setLink(privateSignatureLink(id, false));
      setMessage("Emissão confirmada. Nenhuma assinatura ou cobrança foi realizada.");
      onIssued();
    } catch {
      setMessage("Emissão não confirmada. Confira o instrumento, a autorização e o estado.");
    } finally {
      setBusy(false);
    }
  };

  return (
    <section className="mt-4 space-y-3 rounded-xl border border-border p-4 text-sm">
      <h3 className="font-semibold">Emissão do instrumento registrado</h3>
      <p className="text-muted-foreground">
        Disponível apenas com autorização específica e instrumento integral registrado.
      </p>
      {mfa && (
        <CommercialMfa
          key={mfa.userId}
          userId={mfa.userId}
          factorId={mfa.factorId}
          onVerified={async () => {
            await commercialMfaSession(mfa.userId);
            setMfa(null);
            setMessage("Acesso confirmado. Confira a emissão e clique novamente.");
          }}
          onCancel={() => setMfa(null)}
        />
      )}
      {!mfa && !link && (
        <Button disabled={busy} onClick={() => void issue()}>
          {busy ? "Conferindo..." : "Emitir contrato autorizado"}
        </Button>
      )}
      {link && (
        <a className="break-all underline" href={link} target="_blank" rel="noreferrer">
          Abrir link autenticado do cliente
        </a>
      )}
      {message && <p role="status">{message}</p>}
    </section>
  );
}
