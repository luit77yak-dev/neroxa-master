import { useCallback, useEffect, useRef, useState } from "react";
import { z } from "zod";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { supabase } from "@/integrations/supabase/client";
import { CommercialMfa, commercialMfaChallenge, commercialMfaSession } from "./CommercialMfa";
import { callCustomCommercial } from "./custom-commercial-client";
import { trainingProducts } from "./training-assist";
import { TrainingFood } from "./training-food-vendor/training-food";
import type { Call } from "./training-food-vendor/training-food-adapter";
import { readPending, savePending, clearPending } from "./training-recovery";

const product = z.enum(["calabresa", "frango", "meio-a-meio"]);
const status = z.enum(["RECEIVED", "CONFIRMED", "PREPARING", "READY", "CANCELLED"]);
const order = z.object({
  id: z.string().uuid(),
  number: z.number().int(),
  items: z.array(z.object({ product, quantity: z.number().int(), unit_cents: z.number().int() })),
  status,
});
const snapshot = z.object({
  mode: z.literal("TRAINING_ONLY"),
  contract_id: z.string().uuid(),
  billing: z.literal(false),
  assist_enabled: z.boolean(),
  expires_at: z.string(),
  orders: z.array(order),
});
const tvSnapshot = snapshot.omit({ orders: true }).extend({
  orders: z.array(z.object({ number: z.number().int(), status }).strict()),
});
const labels: Record<z.infer<typeof status>, string> = {
  RECEIVED: "Recebido",
  CONFIRMED: "Confirmado",
  PREPARING: "Em preparo",
  READY: "Pronto",
  CANCELLED: "Cancelado",
};
type Command = Parameters<typeof callCustomCommercial>[0];

export function TrainingEntry({ id }: { id: string }) {
  const [data, setData] = useState<z.infer<typeof snapshot> | null>(null);
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [view, setView] = useState<"central" | "kitchen" | "tv">("central");
  const [busy, setBusy] = useState(false);
  const [mfa, setMfa] = useState<Awaited<ReturnType<typeof commercialMfaChallenge>>>(null);
  const [message, setMessage] = useState("");
  const [tv, setTv] = useState<z.infer<typeof tvSnapshot> | null>(null);
  const [recoverable, setRecoverable] = useState(false);
  const [cartEpoch, setCartEpoch] = useState(0);
  const admitted = data !== null;
  const running = useRef(false);
  const generation = useRef(0);

  useEffect(() => {
    const { data: auth } = supabase.auth.onAuthStateChange((event) => {
      if (event === "SIGNED_OUT" || event === "USER_UPDATED") {
        generation.current++;
        setData(null);
        setTv(null);
        setRecoverable(false);
        setMessage("Sessão encerrada. Consulte novamente.");
      }
    });
    const sessionGeneration = generation;
    return () => {
      sessionGeneration.current++;
      auth.subscription.unsubscribe();
    };
  }, []);

  const refresh = useCallback(
    async (surface: "central" | "kitchen" | "tv") => {
      if (running.current) return;
      const attempt = generation.current;
      running.current = true;
      try {
        if (surface === "tv") {
          const result = tvSnapshot.parse(
            await callCustomCommercial({ id, action: "training_tv" }),
          );
          if (attempt !== generation.current || result.contract_id !== id) throw new Error();
          setTv(result);
        } else {
          const result = snapshot.parse(
            await callCustomCommercial({ id, action: "training_snapshot" }),
          );
          if (attempt !== generation.current || result.contract_id !== id) throw new Error();
          setData(result);
          setRecoverable(!!readPending(sessionStorage, id));
        }
      } catch {
        if (attempt === generation.current) {
          setData(null);
          setTv(null);
          setMessage("Treinamento indisponível. Consulte novamente para recuperar a sessão.");
        }
      } finally {
        running.current = false;
      }
    },
    [id],
  );

  useEffect(() => {
    // The server authenticates every read; a stored login alone grants no access.
    void refresh("central");
  }, [refresh]);

  useEffect(() => {
    if (!admitted) return;
    void refresh(view);
    const timer = window.setInterval(() => {
      if (document.visibilityState === "visible") void refresh(view);
    }, 3000);
    const resume = () => {
      if (document.visibilityState === "visible") void refresh(view);
    };
    document.addEventListener("visibilitychange", resume);
    return () => {
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", resume);
    };
  }, [admitted, view, refresh]);

  const run = async (command: Command, login = false) => {
    if (running.current) return;
    running.current = true;
    setBusy(true);
    setMessage("");
    const attempt = generation.current;
    try {
      if (login) {
        const { error } = await supabase.auth.signInWithPassword({ email: email.trim(), password });
        if (error) throw new Error();
      }
      const challenge = await commercialMfaChallenge();
      if (challenge) {
        setMfa(challenge);
        return;
      }
      const result = snapshot.parse(await callCustomCommercial(command));
      if (result.contract_id !== id || attempt !== generation.current) throw new Error();
      setData(result);
      setRecoverable(!!readPending(sessionStorage, id));
    } catch {
      if (attempt === generation.current) {
        setData(null);
        setTv(null);
        setMessage("Treinamento indisponível. Confira a sessão e consulte novamente.");
      }
    } finally {
      running.current = false;
      setBusy(false);
      setPassword("");
    }
  };

  const callTrainingFood: Call = async (command) => {
    if (!data || command.id !== id || running.current) throw new Error("Sessão indisponível.");
    const attempt = generation.current;
    running.current = true;
    setBusy(true);
    try {
      if (command.action === "training_create") {
        savePending(sessionStorage, command);
        setRecoverable(true);
      } else if (readPending(sessionStorage, id)) {
        throw new Error("Confira o registro pendente.");
      }
      const response = await callCustomCommercial(command);
      if (attempt !== generation.current) throw new Error("Sessão encerrada.");
      if (command.action === "training_create") {
        const result = snapshot.parse(response);
        if (result.contract_id !== id) throw new Error("Pedido de outro treinamento.");
        clearPending(sessionStorage, id, command.requestId);
        setRecoverable(false);
        return result;
      }
      return response;
    } finally {
      running.current = false;
      setBusy(false);
    }
  };

  const recover = async () => {
    if (running.current || !data) return;
    try {
      const command = readPending(sessionStorage, id);
      if (!command) {
        setRecoverable(false);
        return;
      }
      const result = snapshot.parse(await callTrainingFood(command));
      setData(result);
      setCartEpoch((old) => old + 1);
      setMessage("Registro de treinamento conferido.");
    } catch {
      setMessage("Registro não confirmado. Confira a sessão e tente a mesma solicitação.");
    }
  };

  return (
    <main className="min-h-screen bg-background p-4">
      <Card className="mx-auto max-w-4xl space-y-4 p-4 sm:p-6">
        <header>
          <p className="text-sm font-semibold text-muted-foreground">NEROXA · PROMISSÃO</p>
          <h1 className="text-2xl font-semibold">Treinamento operacional</h1>
          <p className="mt-2 rounded-lg border p-3 text-sm">
            Ambiente de treinamento. Cardápio e valores fictícios. Nenhum pedido real ou cobrança.
          </p>
        </header>
        {mfa ? (
          <CommercialMfa
            key={mfa.userId}
            {...mfa}
            onCancel={() => setMfa(null)}
            onVerified={async () => {
              await commercialMfaSession(mfa.userId);
              setMfa(null);
              await run({ id, action: "training_snapshot" });
            }}
          />
        ) : !data ? (
          <form
            className="space-y-3"
            onSubmit={(event) => {
              event.preventDefault();
              void run({ id, action: "training_snapshot" }, true);
            }}
          >
            <Button
              type="button"
              disabled={busy}
              onClick={() => void run({ id, action: "training_snapshot" })}
            >
              Consultar com minha sessão
            </Button>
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
              Entrar
            </Button>
          </form>
        ) : (
          <>
            <div className="flex flex-wrap gap-2">
              {(["central", "kitchen", "tv"] as const).map((key) => (
                <Button
                  key={key}
                  variant={view === key ? "default" : "outline"}
                  disabled={busy}
                  onClick={() => {
                    setTv(null);
                    setView(key);
                  }}
                >
                  {key === "central" ? "Central" : key === "kitchen" ? "Cozinha" : "TV"}
                </Button>
              ))}
              <Button variant="outline" disabled={busy} onClick={() => void refresh(view)}>
                Atualizar
              </Button>
            </div>
            {recoverable && view === "central" && (
              <section className="space-y-2 rounded-lg border p-3">
                <p>Há um pedido de treinamento aguardando conferência.</p>
                <Button disabled={busy} onClick={() => void recover()}>
                  Recuperar mesmo pedido
                </Button>
              </section>
            )}
            <div hidden={view !== "central" || recoverable}>
              <TrainingFood
                key={cartEpoch}
                id={id}
                assistEnabled={data.assist_enabled}
                call={callTrainingFood}
                onRegistered={(result) => setData(snapshot.parse(result))}
              />
            </div>
            {view === "tv" ? (
              <section aria-label="TV de treinamento" className="grid gap-3 sm:grid-cols-2">
                {!tv && <p>Consultando painel de treinamento…</p>}
                {tv?.orders.map((o) => (
                  <article key={o.number} className="rounded-lg border p-6">
                    <h2 className="text-3xl font-semibold">#{o.number}</h2>
                    <p className="text-xl">{labels[o.status]}</p>
                  </article>
                ))}
              </section>
            ) : (
              <section aria-label="Pedidos de treinamento" className="grid gap-3 sm:grid-cols-2">
                {data.orders
                  .filter(
                    (o) =>
                      view === "central" || ["CONFIRMED", "PREPARING", "READY"].includes(o.status),
                  )
                  .map((o) => (
                    <article key={o.id} className="space-y-2 rounded-lg border p-3">
                      <h2 className="text-xl font-semibold">
                        #{o.number} · {labels[o.status]}
                      </h2>
                      {o.items.map((line, i) => (
                        <p key={i}>
                          {line.quantity} × {trainingProducts[line.product].name}
                        </p>
                      ))}
                      {o.status === "RECEIVED" ||
                      o.status === "CONFIRMED" ||
                      o.status === "PREPARING" ? (
                        <Button
                          disabled={busy}
                          onClick={() => {
                            if (
                              o.status !== "RECEIVED" &&
                              o.status !== "CONFIRMED" &&
                              o.status !== "PREPARING"
                            )
                              return;
                            void run({
                              id,
                              action: "training_advance",
                              orderId: o.id,
                              expectedStatus: o.status,
                              nextStatus:
                                o.status === "RECEIVED"
                                  ? "CONFIRMED"
                                  : o.status === "CONFIRMED"
                                    ? "PREPARING"
                                    : "READY",
                            });
                          }}
                        >
                          {o.status === "RECEIVED"
                            ? "Confirmar"
                            : o.status === "CONFIRMED"
                              ? "Iniciar preparo"
                              : "Marcar pronto"}
                        </Button>
                      ) : null}
                    </article>
                  ))}
              </section>
            )}
          </>
        )}
        {message && <p role="status">{message}</p>}
      </Card>
    </main>
  );
}
