import { useEffect, useState, type ReactNode } from "react";
import { z } from "zod";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { supabase } from "@/integrations/supabase/client";
import { reviewScope } from "./contract-scope";
import { callCustomCommercial, callReviewedSignature } from "./custom-commercial-client";
import {
  readPrivateSignatureCompletion,
  readPrivateSignatureReview,
} from "./signature-portal-receipt";
import { masterSignatureOrigin } from "./signature-portal-surface";
import {
  prepareSignatureAction,
  verifyContractInstrument,
} from "./custom-commercial-transport";
import { OperationalReview } from "./OperationalReview";
import { TrainingEntry } from "./TrainingEntry";
import { prepareRegisteredContractCopy } from "./registered-contract-copy";
import { CommercialMfa, commercialMfaSession } from "./CommercialMfa";
import { proposalRecoveryId, proposalRecoveryPath } from "./proposal-recovery";
import { proposalOwnerOrigin } from "./proposal-owner-surface";
import { completedProposalReview } from "./proposal-review-receipt";

const termsSchema = z.object({
  id: z.string().uuid(),
  title: z.string().min(1),
  version: z.number().int().positive(),
  notes: z.string().nullable(),
  valid_until: z.string().nullable(),
  recurring: z.number().positive(),
  setup: z.number().nonnegative(),
  maintenance: z.number().nonnegative().nullable(),
  currency: z.literal("BRL"),
  period: z.literal("MONTHLY"),
  scope: z.array(z.string()),
  scope_version: z.literal(1),
  recurring_start: z.literal("AFTER_DOCUMENTED_OPERATIONAL_ACCEPTANCE"),
});
const packetSchema = z.object({
  contract_id: z.string().uuid(),
  version: z.number().int().positive(),
  title: z.string(),
  number: z.string(),
  provider_legal_name: z.string(),
  provider_tax_id: z.string(),
  term_months: z.number().nullable(),
  proposal: termsSchema,
  instrument: z.object({
    body: z.string().min(100).max(12000),
    sha256: z.string().regex(/^[a-f0-9]{64}$/),
    version: z.number().int().positive(),
  }),
  no_monthly_charge_before_acceptance: z.literal(true),
});
type Terms = z.infer<typeof termsSchema>;
type Packet = z.infer<typeof packetSchema>;

function money(value: number) {
  return new Intl.NumberFormat("pt-BR", { style: "currency", currency: "BRL" }).format(value);
}

export function CustomCommercialEntry({
  kind,
  legacy,
}: {
  kind: "proposal" | "contract";
  legacy: ReactNode;
}) {
  const [query, setQuery] = useState<{
    id: string | null | undefined;
    ownerHost: boolean;
    masterHost: boolean;
    provider: boolean;
    operational: boolean;
    training: boolean;
  } | null>(null);
  useEffect(() => {
    const params = new URLSearchParams(window.location.search);
    setQuery({
      id: proposalRecoveryId(window.location.search),
      ownerHost: window.location.origin === proposalOwnerOrigin,
      masterHost: window.location.origin === masterSignatureOrigin,
      provider: params.get("review") === "provider",
      operational: params.get("review") === "operational",
      training: params.get("review") === "training",
    });
  }, []);
  if (!query) return <main className="p-6 text-sm">Carregando...</main>;
  if (query.id === undefined) return legacy;
  if (query.id === null) return <main className="p-6">Link comercial inválido.</main>;
  if (kind === "proposal" && !query.ownerHost) {
    return <main className="p-6">Abra o link da proposta no portal do proprietário.</main>;
  }
  if (kind === "contract" && query.training) {
    return <TrainingEntry key={query.id} id={query.id} />;
  }
  if (kind === "contract" && query.operational) {
    return <OperationalReview key={query.id} id={query.id} />;
  }
  if (kind === "contract" && (query.provider ? !query.masterHost : !query.ownerHost)) {
    return <main className="p-6">Abra o contrato no portal correspondente à sua assinatura.</main>;
  }
  return <CustomReview key={query.id} id={query.id} kind={kind} provider={query.provider} />;
}

function CustomReview({
  id,
  kind,
  provider,
}: {
  id: string;
  kind: "proposal" | "contract";
  provider: boolean;
}) {
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [document, setDocument] = useState<string | null>(null);
  const [terms, setTerms] = useState<Terms | null>(null);
  const [packet, setPacket] = useState<Packet | null>(null);
  const [confirmed, setConfirmed] = useState(false);
  const [done, setDone] = useState(false);
  const [proposalDecision, setProposalDecision] = useState<"ACCEPTED" | "REJECTED" | null>(null);
  const [proposalDecisionAt, setProposalDecisionAt] = useState<string | null>(null);
  const [signingAvailable, setSigningAvailable] = useState(false);
  const [signatureState, setSignatureState] = useState<
    "PENDING_CUSTOMER" | "PENDING_NEROXA" | "SIGNED" | null
  >(null);
  const [signerName, setSignerName] = useState("");
  const [signerRole, setSignerRole] = useState("");
  const [mfa, setMfa] = useState<{ userId: string; factorId: string | null } | null>(null);

  const load = async () => {
    setDocument(null);
    setTerms(null);
    setPacket(null);
    setConfirmed(false);
    setSigningAvailable(false);
    setSignatureState(null);
    setSignerName("");
    setSignerRole("");
    setDone(false);
    setProposalDecision(null);
    setProposalDecisionAt(null);
    const action =
      kind === "proposal"
        ? "review_proposal"
        : provider
          ? "review_provider_contract"
          : "review_contract";
    const result =
      kind === "contract"
        ? await callReviewedSignature({ id, action })
        : await callCustomCommercial({ id, action });
    const review =
      kind === "contract"
        ? await readPrivateSignatureReview(result, id, provider ? "PROVIDER" : "CUSTOMER")
        : null;
    const nextPacket = review ? packetSchema.parse(review.document) : null;
    if (nextPacket) {
      await verifyContractInstrument(nextPacket.instrument, nextPacket.version);
    }
    const completed = kind === "proposal" ? completedProposalReview(result) : null;
    const nextTerms = nextPacket?.proposal ?? termsSchema.parse(completed?.document ?? result);
    const scope = reviewScope({
      custom_scope: nextTerms.scope,
      custom_scope_version: nextTerms.scope_version,
    });
    if (
      scope.kind !== "custom" ||
      (nextPacket ? nextPacket.contract_id !== id : nextTerms.id !== id)
    ) {
      throw new Error("Documento comercial inválido.");
    }
    if (completed) {
      setDone(true);
      setProposalDecision(completed.decision);
      setProposalDecisionAt(completed.decided_at);
    } else {
      setDocument(JSON.stringify(review ? review.document : result));
    }
    setSigningAvailable(review?.signingAvailable === true);
    setSignatureState(review?.signature_status ?? null);
    if (review) {
      setDone(
        review.signature_status === "SIGNED" ||
          (!provider && review.signature_status === "PENDING_NEROXA"),
      );
    }
    setTerms(nextTerms);
    setPacket(nextPacket);
  };

  const open = async (login: boolean) => {
    setBusy(true);
    setMessage("");
    try {
      if (login) {
        const { error } = await supabase.auth.signInWithPassword({ email: email.trim(), password });
        if (error) throw new Error("Não foi possível entrar. Confira seus dados.");
      }
      if (kind === "contract") {
        const { data: sessionData, error: sessionError } = await supabase.auth.getSession();
        if (sessionError || !sessionData.session) {
          throw new Error("Entre com sua conta para continuar.");
        }
        const userId = sessionData.session.user.id;
        const { data: assurance, error: assuranceError } =
          await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
        if (assuranceError) throw assuranceError;
        if (assurance.currentLevel !== "aal2") {
          const { data: factors, error: factorError } = await supabase.auth.mfa.listFactors();
          if (factorError) throw factorError;
          await commercialMfaSession(userId);
          const factor = factors.totp.find((item) => item.status === "verified");
          setMfa({ userId, factorId: factor?.id ?? null });
          return;
        }
      }
      await load();
    } catch (cause) {
      setMessage(cause instanceof Error ? cause.message : "Documento indisponível.");
    } finally {
      setPassword("");
      setBusy(false);
    }
  };

  const requestRecovery = async () => {
    if (kind !== "proposal" || busy || !email.trim()) return;
    setBusy(true);
    setMessage("");
    try {
      const { error } = await supabase.auth.resetPasswordForEmail(email.trim(), {
        redirectTo: proposalOwnerOrigin + proposalRecoveryPath(id),
      });
      if (error) throw error;
      setMessage("Se o e-mail estiver cadastrado, confira sua caixa de entrada e spam.");
    } catch {
      setMessage("Não foi possível solicitar a recuperação. Tente novamente mais tarde.");
    } finally {
      setBusy(false);
    }
  };

  const decide = async (decision: "ACCEPTED" | "REJECTED") => {
    if (kind !== "proposal" || !document || !confirmed || busy || done) return;
    setBusy(true);
    setMessage("");
    try {
      await callCustomCommercial({
        id,
        action: "decide_proposal",
        expected: document,
        decision,
        confirmed: true,
      });
      setDone(true);
      setProposalDecision(decision);
      setConfirmed(false);
      setDocument(null);
      setMessage(decision === "ACCEPTED" ? "Proposta aceita." : "Proposta recusada.");
    } catch {
      setMessage("Não foi possível registrar a resposta. Consulte novamente o documento.");
      setDocument(null);
      setConfirmed(false);
    } finally {
      setBusy(false);
    }
  };

  const sign = async () => {
    if (kind !== "contract" || !document || !packet || busy || done) return;
    setBusy(true);
    setMessage("");
    try {
      await verifyContractInstrument(packet.instrument, packet.version);
      const action = prepareSignatureAction({
        id,
        expected: document,
        provider,
        signingAvailable,
        confirmed,
        name: signerName,
        signerRole,
      });
      const receipt = readPrivateSignatureCompletion(await callReviewedSignature(action), {
        id,
        sha256: packet.instrument.sha256,
        provider,
      });
      setSignatureState(receipt.signature_status);
      setSigningAvailable(false);
      setDone(true);
      setDocument(null);
      setConfirmed(false);
      setSignerName("");
      setSignerRole("");
      setMessage("Sua assinatura foi registrada. Isso não inicia a mensalidade.");
    } catch {
      setDocument(null);
      setPacket(null);
      setTerms(null);
      setSignatureState(null);
      setSigningAvailable(false);
      setConfirmed(false);
      setSignerName("");
      setSignerRole("");
      setMessage("Assinatura não confirmada. Consulte novamente o documento antes de tentar.");
    } finally {
      setBusy(false);
    }
  };

  const exportInstrument = async (format: "text" | "print") => {
    if (!packet || busy) return;
    setBusy(true);
    setMessage("");
    try {
      const copy = await prepareRegisteredContractCopy(packet);
      const blob = new Blob([format === "text" ? copy.text : copy.html], {
        type: format === "text" ? "text/plain;charset=utf-8" : "text/html;charset=utf-8",
      });
      const url = URL.createObjectURL(blob);
      const link = window.document.createElement("a");
      link.href = url;
      if (format === "text") {
        link.download = copy.filename + ".txt";
      } else {
        link.target = "_blank";
        link.rel = "noopener noreferrer";
      }
      link.click();
      window.setTimeout(() => URL.revokeObjectURL(url), 60_000);
    } catch {
      setMessage("Não foi possível preparar a cópia íntegra do instrumento.");
    } finally {
      setBusy(false);
    }
  };

  const scope = reviewScope({
    custom_scope: terms?.scope,
    custom_scope_version: terms?.scope_version,
  });

  return (
    <main className="min-h-screen bg-background px-4 py-6">
      <Card className="mx-auto max-w-3xl space-y-5 p-4 sm:p-7">
        <header className="rounded-xl bg-emerald-950 p-5 text-white sm:p-7">
          <p className="text-xs font-semibold tracking-widest text-emerald-200">
            NEROXA · SOLUÇÕES PERSONALIZADAS
          </p>
          <h1 className="mt-3 break-words text-2xl font-semibold sm:text-3xl">
            {kind === "proposal" ? "Proposta comercial" : "Revisão do contrato"}
          </h1>
          <p className="mt-3 text-sm leading-6 text-emerald-100">
            A mensalidade começa somente após o aceite operacional documentado.
          </p>
        </header>
        {mfa && (
          <CommercialMfa
            key={mfa.userId}
            userId={mfa.userId}
            factorId={mfa.factorId}
            onVerified={async () => {
              await commercialMfaSession(mfa.userId);
              setMfa(null);
              await open(false);
            }}
            onCancel={() => setMfa(null)}
          />
        )}
        {!terms && !mfa && (
          <div className="space-y-3">
            <Button disabled={busy} onClick={() => void open(false)}>
              Consultar com minha sessão
            </Button>
            <form
              className="space-y-3"
              onSubmit={(event) => {
                event.preventDefault();
                void open(true);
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
              {kind === "proposal" && (
                <Button
                  type="button"
                  variant="outline"
                  disabled={busy || !email.trim()}
                  onClick={() => void requestRecovery()}
                >
                  Esqueci minha senha
                </Button>
              )}
            </form>
          </div>
        )}
        {terms && scope.kind === "custom" && (
          <div className="space-y-4 text-sm">
            <div className="space-y-1">
              <p className="text-xs font-medium text-muted-foreground">
                Food personalizado · Proposta versão {terms.version}
              </p>
              <h2 className="break-words text-xl font-semibold">{packet?.title ?? terms.title}</h2>
              <p className="text-muted-foreground">
                Validade da proposta: {terms.valid_until ?? "Sem prazo"}
              </p>
            </div>

            <section aria-label="Investimento" className="space-y-3">
              <h3 className="font-semibold">Investimento</h3>
              <div className="grid gap-3 sm:grid-cols-2">
                <div className="min-w-0 rounded-xl border border-border p-4">
                  <p className="text-xs font-medium text-muted-foreground">Implantação única</p>
                  <p className="mt-2 break-words text-2xl font-semibold">{money(terms.setup)}</p>
                  <p className="mt-1 text-xs text-muted-foreground">
                    Sem recorrência da implantação
                  </p>
                </div>
                <div className="min-w-0 rounded-xl border border-border p-4">
                  <p className="text-xs font-medium text-muted-foreground">Mensalidade</p>
                  <p className="mt-2 break-words text-2xl font-semibold">
                    {money(terms.recurring)}
                  </p>
                  <p className="mt-1 text-xs text-muted-foreground">
                    Somente após aceite operacional documentado
                  </p>
                </div>
              </div>
              {terms.maintenance !== null && <p>Manutenção: {money(terms.maintenance)}</p>}
            </section>

            <section className="rounded-xl border border-border p-4">
              <h3 className="font-semibold">Escopo negociado · versão {scope.version}</h3>
              <ul className="mt-3 grid gap-2 sm:grid-cols-2">
                {scope.labels.map((label, index) => (
                  <li
                    key={scope.keys[index]}
                    className="flex items-start gap-2 rounded-lg bg-muted p-3"
                  >
                    <span aria-hidden="true" className="font-semibold text-emerald-600">
                      ✓
                    </span>
                    <span className="min-w-0 break-words">{label}</span>
                  </li>
                ))}
              </ul>
              <p className="mt-3 text-xs leading-5 text-muted-foreground">
                WhatsApp automático, interpretação de áudio e importação automática de marketplaces
                não integram esta versão. A seleção de módulos não libera acesso.
              </p>
            </section>

            {terms.notes && (
              <section className="rounded-xl border border-border p-4">
                <h3 className="font-semibold">Condições e observações</h3>
                <p className="mt-2 whitespace-pre-wrap break-words leading-6">{terms.notes}</p>
              </section>
            )}
            {kind === "proposal" && proposalDecision && (
              <section role="status" className="space-y-2 rounded-xl border border-border p-4">
                <h3 className="font-semibold">
                  {proposalDecision === "ACCEPTED" ? "Proposta aceita" : "Proposta recusada"}
                </h3>
                {proposalDecisionAt && (
                  <p>
                    Decisão registrada em{" "}
                    {new Intl.DateTimeFormat("pt-BR", {
                      dateStyle: "short",
                      timeStyle: "short",
                      timeZone: "America/Sao_Paulo",
                    }).format(new Date(proposalDecisionAt))}
                  </p>
                )}
                <p>Documento disponível para consulta. Não é necessário responder novamente.</p>
                <p>Este registro não é uma assinatura de contrato nem inicia cobrança.</p>
              </section>
            )}
            {kind === "proposal" && proposalDecision !== "REJECTED" && (
              <section className="rounded-xl border border-border p-4">
                <h3 className="font-semibold">Próximas etapas</h3>
                <ol className="mt-3 list-decimal space-y-2 pl-5 text-muted-foreground">
                  <li>Aceite da proposta comercial</li>
                  <li>Formalização e assinatura do contrato</li>
                  <li>Implantação, treinamento e validação operacional</li>
                  <li>Aceite operacional documentado e início da mensalidade</li>
                </ol>
                <p className="mt-3 text-xs leading-5 text-muted-foreground">
                  Aceitar esta proposta não equivale a assinar o contrato, liberar o sistema ou
                  iniciar a cobrança.
                </p>
              </section>
            )}
            {packet && (
              <section className="space-y-2 rounded-lg border p-3">
                <p>
                  Contrato {packet.number} · versão {packet.version}
                </p>
                <p>Prestadora: {packet.provider_legal_name}</p>
                <p>Documento: {packet.provider_tax_id}</p>
                <p>Prazo inicial: {packet.term_months ?? "Não informado"}</p>
                <h3 className="font-semibold">Instrumento contratual integral</h3>
                <div className="whitespace-pre-wrap break-words rounded-lg bg-muted/40 p-4 leading-7">
                  {packet.instrument.body}
                </div>
                <div className="flex flex-col gap-2 sm:flex-row">
                  <Button
                    variant="outline"
                    disabled={busy}
                    onClick={() => void exportInstrument("text")}
                  >
                    Baixar texto registrado
                  </Button>
                  <Button
                    variant="outline"
                    disabled={busy}
                    onClick={() => void exportInstrument("print")}
                  >
                    Abrir para imprimir / PDF
                  </Button>
                </div>
                <p className="text-xs leading-5 text-muted-foreground">
                  Cópia para conferência. Use Imprimir na nova aba para salvar o PDF. A cópia não
                  certifica assinaturas; o hash identifica apenas o texto registrado.
                </p>
                <p className="break-all text-xs text-muted-foreground">
                  SHA-256 conferido: {packet.instrument.sha256}
                </p>
                <p role="status">
                  {signatureState === "SIGNED"
                    ? "Contrato assinado pelas duas partes. A mensalidade ainda não começou."
                    : signatureState === "PENDING_NEROXA" && !provider
                      ? "Sua assinatura foi registrada. Aguardando a NEROXA."
                      : signingAvailable
                        ? "A assinatura não substitui o aceite operacional."
                        : "Assinatura indisponível até a autorização específica."}
                </p>
                {!done && (
                  <fieldset
                    disabled={busy || !signingAvailable}
                    className="min-w-0 space-y-3 border-t pt-3"
                  >
                    <h3 className="font-semibold">
                      {provider ? "Assinatura da NEROXA" : "Assinatura do contratante"}
                    </h3>
                    <label className="block space-y-1">
                      <span>Nome completo do responsável</span>
                      <input
                        autoComplete="name"
                        value={signerName}
                        maxLength={300}
                        onChange={(event) => {
                          setSignerName(event.target.value);
                          setConfirmed(false);
                        }}
                        className="h-11 w-full rounded-lg border bg-background px-3"
                      />
                    </label>
                    {provider && (
                      <label className="block space-y-1">
                        <span>Função do responsável</span>
                        <input
                          value={signerRole}
                          maxLength={100}
                          onChange={(event) => {
                            setSignerRole(event.target.value);
                            setConfirmed(false);
                          }}
                          className="h-11 w-full rounded-lg border bg-background px-3"
                        />
                      </label>
                    )}
                    <label className="flex items-start gap-2">
                      <input
                        type="checkbox"
                        checked={confirmed}
                        onChange={(event) => setConfirmed(event.target.checked)}
                      />
                      <span>Li o instrumento integral e concordo com esta versão do contrato.</span>
                    </label>
                    <Button
                      type="button"
                      disabled={
                        busy ||
                        !signingAvailable ||
                        !confirmed ||
                        !document ||
                        signerName.trim().length < 3 ||
                        (provider && signerRole.trim().length < 2)
                      }
                      onClick={() => void sign()}
                    >
                      {busy ? "Conferindo..." : "Assinar contrato"}
                    </Button>
                  </fieldset>
                )}
              </section>
            )}
            {kind === "proposal" && !done && !proposalDecision && (
              <>
                <label className="flex items-start gap-2">
                  <input
                    type="checkbox"
                    checked={confirmed}
                    onChange={(event) => setConfirmed(event.target.checked)}
                  />
                  <span>Li os valores, o escopo e as condições desta proposta.</span>
                </label>
                <div className="flex flex-col-reverse gap-2 sm:flex-row sm:justify-end">
                  <Button
                    variant="outline"
                    disabled={busy || !confirmed || !document}
                    onClick={() => void decide("REJECTED")}
                  >
                    Recusar proposta
                  </Button>
                  <Button
                    disabled={busy || !confirmed || !document}
                    onClick={() => void decide("ACCEPTED")}
                  >
                    Aceitar proposta
                  </Button>
                </div>
              </>
            )}
          </div>
        )}
        {message && <p role="status">{message}</p>}
      </Card>
    </main>
  );
}
