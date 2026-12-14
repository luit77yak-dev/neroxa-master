import { useEffect, useState, type FormEvent } from "react";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { supabase } from "@/integrations/supabase/client";
import { contractAccessPath, proposalAccessPath } from "./proposal-recovery";

export function ProposalPasswordRecovery({
  id,
  contract = false,
}: {
  id: string;
  contract?: boolean;
}) {
  const [recoveryUser, setRecoveryUser] = useState<string | null>(null);
  const [password, setPassword] = useState("");
  const [confirmation, setConfirmation] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");

  useEffect(() => {
    const { data } = supabase.auth.onAuthStateChange((event, session) => {
      if (event === "PASSWORD_RECOVERY" && session?.user.id) {
        setRecoveryUser(session.user.id);
        setMessage("");
      } else if (event === "SIGNED_OUT") {
        setRecoveryUser(null);
      }
    });
    return () => data.subscription.unsubscribe();
  }, []);

  const save = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (busy || !recoveryUser) return;
    setMessage("");
    if (password.length < 12 || password !== confirmation) {
      setMessage("Use pelo menos 12 caracteres e confirme a mesma senha.");
      return;
    }
    setBusy(true);
    try {
      const { data, error } = await supabase.auth.getUser();
      if (error || data.user?.id !== recoveryUser) {
        throw new Error("Sessão de recuperação inválida.");
      }
      const result = await supabase.auth.updateUser({ password });
      if (result.error || result.data.user?.id !== recoveryUser) {
        throw new Error("Senha não confirmada.");
      }
      setPassword("");
      setConfirmation("");
      window.location.replace(contract ? contractAccessPath(id) : proposalAccessPath(id));
    } catch {
      setMessage("Não foi possível atualizar a senha. Solicite um novo link e tente novamente.");
    } finally {
      setBusy(false);
    }
  };

  return (
    <main className="grid min-h-screen place-items-center bg-background px-4 py-8">
      <Card className="w-full max-w-md space-y-4 p-6">
        <header>
          <p className="text-xs font-semibold tracking-widest text-emerald-700">NEROXA · CLIENTE</p>
          <h1 className="mt-2 text-2xl font-semibold">Defina sua senha</h1>
          <p className="mt-2 text-sm text-muted-foreground">
            Crie sua senha pessoal para consultar{" "}
            {contract ? "o instrumento contratual" : "a proposta comercial"}.
          </p>
        </header>
        {recoveryUser ? (
          <form onSubmit={save} className="space-y-3">
            <label className="block space-y-1 text-sm">
              Nova senha
              <input
                type="password"
                autoComplete="new-password"
                minLength={12}
                required
                value={password}
                onChange={(event) => setPassword(event.target.value)}
                className="h-11 w-full rounded-lg border bg-background px-3"
              />
            </label>
            <label className="block space-y-1 text-sm">
              Confirme sua senha
              <input
                type="password"
                autoComplete="new-password"
                minLength={12}
                required
                value={confirmation}
                onChange={(event) => setConfirmation(event.target.value)}
                className="h-11 w-full rounded-lg border bg-background px-3"
              />
            </label>
            <Button type="submit" disabled={busy} className="w-full">
              {busy ? "Salvando..." : "Salvar e abrir proposta"}
            </Button>
          </form>
        ) : (
          <p className="text-sm text-muted-foreground" role="status">
            Abra um link válido de recuperação recebido por e-mail. Se o link expirou, solicite
            outro na página da proposta.
          </p>
        )}
        {message && <p role="alert">{message}</p>}
        <a href={proposalAccessPath(id)} className="text-sm font-medium text-primary underline">
          Voltar à proposta
        </a>
      </Card>
    </main>
  );
}
