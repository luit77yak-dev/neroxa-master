import { useState } from "react";
import { z } from "zod";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { supabase } from "@/integrations/supabase/client";
import { CommercialMfa, commercialMfaChallenge, commercialMfaSession } from "./CommercialMfa";
import { callCustomCommercial } from "./custom-commercial-client";

const check = z.object({ result: z.literal("PASS"), evidence: z.string() });
const checks = z.object({
  isolation: check,
  sessions: check,
  scope: check,
  persistence: check,
  devices: check,
  payment_boundary: check,
  training: check,
});
const labels: Record<keyof z.infer<typeof checks>, string> = {
  isolation: "Isolamento do estabelecimento",
  sessions: "Acessos e permissões",
  scope: "Recursos contratados",
  persistence: "Persistência e recuperação dos pedidos",
  devices: "Celular, computador e TV",
  payment_boundary: "Limites de pagamentos e integrações",
  training: "Treinamento e conferência operacional",
};
const schema = z.object({
  contract_id: z.string().uuid(),
  contract_version: z.number().int().positive(),
  host: z.literal("promissao.neroxa.ia.br"),
  recurring: z.number().positive(),
  evidence_sha256: z.string().regex(/^[a-f0-9]{64}$/),
  report: z.object({
    environment: z.literal("CONTROLLED_HOMOLOGATION"),
    reference: z.string(),
    summary: z.string(),
    checks,
  }),
  accepted: z.boolean(),
  billing_started: z.literal(false),
});
type Report = z.infer<typeof schema>;

export function OperationalReview({ id }: { id: string }) {
  const [report, setReport] = useState<Report | null>(null);
  const [document, setDocument] = useState("");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [confirmed, setConfirmed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [mfa, setMfa] = useState<Awaited<ReturnType<typeof commercialMfaChallenge>>>(null);
  const [message, setMessage] = useState("");

  const load = async (login: boolean) => {
    setBusy(true);
    setReport(null);
    setDocument("");
    setConfirmed(false);
    setMessage("");
    try {
      if (login) {
        const { error } = await supabase.auth.signInWithPassword({ email: email.trim(), password });
        if (error) throw new Error("Não foi possível entrar.");
      }
      const challenge = await commercialMfaChallenge();
      if (challenge) {
        setMfa(challenge);
        return;
      }
      const result = await callCustomCommercial({ id, action: "review_operational" });
      const next = schema.parse(result);
      if (next.contract_id !== id) throw new Error("Documento divergente.");
      setDocument(JSON.stringify(result));
      setReport(next);
    } catch {
      setMessage("Relatório indisponível. Confira sua sessão ou solicite suporte.");
    } finally {
      setPassword("");
      setBusy(false);
    }
  };

  const accept = async () => {
    if (!report || report.accepted || !confirmed || !document || busy) return;
    setBusy(true);
    setMessage("");
    try {
      const result = await callCustomCommercial({
        id,
        action: "accept_operational",
        expected: document,
        confirmed: true,
      });
      const next = schema.parse(result);
      if (next.contract_id !== id || !next.accepted) throw new Error("Aceite não confirmado.");
      setReport(next);
      setDocument("");
      setConfirmed(false);
      setMessage("Aceite operacional registrado.");
    } catch {
      setReport(null);
      setDocument("");
      setConfirmed(false);
      setMessage("Não foi possível confirmar o aceite. Consulte novamente o relatório.");
    } finally {
      setBusy(false);
    }
  };

  return (
    <main className="min-h-screen bg-background px-4 py-6">
      <Card className="mx-auto max-w-2xl space-y-5 p-5 sm:p-7">
        <header>
          <p className="text-xs font-semibold text-muted-foreground">NEROXA · PROMISSÃO</p>
          <h1 className="mt-2 text-2xl font-semibold">Homologação operacional</h1>
          <p className="mt-2 text-sm text-muted-foreground">
            Confira o relatório antes de confirmar a entrega. A confirmação é diferente da
            assinatura do contrato e autoriza o início da mensalidade conforme o acordo.
          </p>
        </header>
        {mfa && (
          <CommercialMfa
            key={mfa.userId}
            {...mfa}
            onCancel={() => setMfa(null)}
            onVerified={async () => {
              await commercialMfaSession(mfa.userId);
              setMfa(null);
              await load(false);
            }}
          />
        )}
        {!report && !mfa && (
          <div className="space-y-3">
            <Button disabled={busy} onClick={() => void load(false)}>
              Consultar com minha sessão
            </Button>
            <form
              className="space-y-3"
              onSubmit={(event) => {
                event.preventDefault();
                void load(true);
              }}
            >
              <label className="block text-sm">
                E-mail
                <input
                  type="email"
                  autoComplete="username"
                  required
                  value={email}
                  onChange={(event) => setEmail(event.target.value)}
                  className="mt-1 h-11 w-full rounded-lg border bg-background px-3"
                />
              </label>
              <label className="block text-sm">
                Senha
                <input
                  type="password"
                  autoComplete="current-password"
                  required
                  value={password}
                  onChange={(event) => setPassword(event.target.value)}
                  className="mt-1 h-11 w-full rounded-lg border bg-background px-3"
                />
              </label>
              <Button type="submit" disabled={busy}>
                Entrar e consultar
              </Button>
            </form>
          </div>
        )}
        {report && (
          <section className="space-y-4 text-sm">
            <p>Contrato · versão {report.contract_version}</p>
            <p className="whitespace-pre-wrap break-words">{report.report.summary}</p>
            <ul className="space-y-3">
              {(Object.keys(labels) as Array<keyof typeof labels>).map((key) => (
                <li key={key} className="rounded-lg border p-3">
                  <p className="font-semibold">{labels[key]} · aprovado no relatório</p>
                  <p className="mt-1 whitespace-pre-wrap break-words">
                    {report.report.checks[key].evidence}
                  </p>
                </li>
              ))}
            </ul>
            <p>
              Mensalidade:{" "}
              {new Intl.NumberFormat("pt-BR", { style: "currency", currency: "BRL" }).format(
                report.recurring,
              )}
            </p>
            {report.accepted ? (
              <p role="status">Aceite registrado. Nenhum pagamento foi confirmado por esta tela.</p>
            ) : (
              <>
                <label className="flex items-start gap-2">
                  <input
                    type="checkbox"
                    checked={confirmed}
                    onChange={(event) => setConfirmed(event.target.checked)}
                  />
                  <span>
                    Conferi a entrega, testei os recursos contratados e aceito o início da
                    mensalidade conforme o contrato.
                  </span>
                </label>
                <Button disabled={busy || !confirmed} onClick={() => void accept()}>
                  Confirmar aceite operacional
                </Button>
                <p className="text-muted-foreground">
                  Se houver divergência, não confirme. Entre em contato com o suporte.
                </p>
              </>
            )}
          </section>
        )}
        {message && <p role="status">{message}</p>}
      </Card>
    </main>
  );
}
