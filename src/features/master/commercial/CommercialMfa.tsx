import { useState } from "react";
import { Button } from "@/components/ui/button";
import { supabase } from "@/integrations/supabase/client";

type Props = {
  userId: string;
  factorId: string | null;
  onVerified: () => Promise<void>;
  onCancel: () => void;
};

export async function commercialMfaSession(userId: string) {
  const { data, error } = await supabase.auth.getSession();
  if (error || data.session?.user.id !== userId) {
    throw new Error("Sessão alterada. Entre novamente para continuar.");
  }
}

export async function commercialMfaChallenge() {
  const { data, error } = await supabase.auth.getSession();
  if (error || !data.session) throw new Error("Entre com sua conta para continuar.");
  const userId = data.session.user.id;
  const { data: assurance, error: assuranceError } =
    await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
  if (assuranceError) throw assuranceError;
  if (assurance.currentLevel === "aal2") return null;
  const { data: factors, error: factorError } = await supabase.auth.mfa.listFactors();
  if (factorError) throw factorError;
  await commercialMfaSession(userId);
  const factor = factors.totp.find((item) => item.status === "verified");
  return { userId, factorId: factor?.id ?? null };
}

/** The server independently checks AAL2 and the specific signing authorization. */
export function CommercialMfa({ userId, factorId, onVerified, onCancel }: Props) {
  const [factor, setFactor] = useState(factorId);
  const [enrollment, setEnrollment] = useState<{ qr: string; secret: string } | null>(null);
  const [code, setCode] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");

  const enroll = async () => {
    if (busy || factor) return;
    setBusy(true);
    setMessage("");
    try {
      await commercialMfaSession(userId);
      const { data: factors, error: listError } = await supabase.auth.mfa.listFactors();
      if (listError) throw listError;
      const existing = factors.totp.find((item) => item.status === "verified");
      if (existing) {
        setFactor(existing.id);
        return;
      }
      const { data, error } = await supabase.auth.mfa.enroll({ factorType: "totp" });
      if (error) throw error;
      await commercialMfaSession(userId);
      setFactor(data.id);
      setEnrollment({ qr: data.totp.qr_code, secret: data.totp.secret });
    } catch {
      setMessage(
        "Não foi possível configurar o autenticador. Confira sua conta e tente novamente.",
      );
    } finally {
      setBusy(false);
    }
  };

  const verify = async () => {
    if (busy || !factor || !/^\d{6}$/.test(code)) return;
    setBusy(true);
    setMessage("");
    try {
      await commercialMfaSession(userId);
      const { error } = await supabase.auth.mfa.challengeAndVerify({ factorId: factor, code });
      if (error) throw error;
      const { error: refreshError } = await supabase.auth.refreshSession();
      if (refreshError) throw refreshError;
      await commercialMfaSession(userId);
      const { data, error: assuranceError } =
        await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
      if (assuranceError || data.currentLevel !== "aal2") throw new Error();
      setEnrollment(null);
      await onVerified();
    } catch {
      setMessage("Não foi possível confirmar o acesso. Confira o código e tente novamente.");
    } finally {
      setCode("");
      setBusy(false);
    }
  };

  return (
    <section className="space-y-4 rounded-xl border border-border p-4">
      <h2 className="text-lg font-semibold">Confirme seu acesso ao contrato</h2>
      <p className="text-sm text-muted-foreground">
        Para proteger o documento, confirme sua identidade com um aplicativo autenticador.
      </p>
      {!factor && (
        <Button type="button" disabled={busy} onClick={() => void enroll()}>
          Configurar autenticador
        </Button>
      )}
      {enrollment && (
        <div className="space-y-3">
          <p className="text-sm">
            Escaneie o QR Code no aplicativo autenticador. Não compartilhe este código.
          </p>
          <div className="flex justify-center rounded-lg bg-white p-3">
            <img src={enrollment.qr} alt="QR Code do autenticador" className="h-48 w-48" />
          </div>
          <details className="rounded-lg border p-3 text-sm">
            <summary>Configurar no mesmo celular</summary>
            <p className="mt-2 break-all font-mono">{enrollment.secret}</p>
            <p className="mt-2 text-muted-foreground">
              Insira a chave manualmente em seu aplicativo autenticador.
            </p>
          </details>
        </div>
      )}
      {factor && (
        <form
          className="space-y-3"
          onSubmit={(event) => {
            event.preventDefault();
            void verify();
          }}
        >
          <label className="block text-sm">
            Código de 6 dígitos
            <input
              value={code}
              inputMode="numeric"
              autoComplete="one-time-code"
              maxLength={6}
              disabled={busy}
              onChange={(event) => setCode(event.target.value.replace(/\D/g, ""))}
              className="mt-1 h-11 w-full rounded-lg border bg-background px-3"
            />
          </label>
          <Button type="submit" disabled={busy || !/^\d{6}$/.test(code)}>
            Confirmar acesso
          </Button>
        </form>
      )}
      {message && <p role="alert">{message}</p>}
      <Button type="button" variant="outline" disabled={busy} onClick={onCancel}>
        Voltar
      </Button>
    </section>
  );
}
