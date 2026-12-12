import { useEffect, useRef, useState } from "react";
import { z } from "zod";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { supabase } from "@/integrations/supabase/client";
import { callCustomCommercial } from "./custom-commercial-client";
import { parseTrainingAssist, trainingProducts, type TrainingItem } from "./training-assist";

const product = z.enum(["calabresa", "frango", "meio-a-meio"]);
const status = z.enum(["RECEIVED", "CONFIRMED", "PREPARING", "READY", "CANCELLED"]);
const order = z.object({
  id: z.string().uuid(),
  number: z.number().int(),
  items: z.array(
    z.object({ product, quantity: z.number().int(), unit_cents: z.number().int() }),
  ),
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
const labels: Record<z.infer<typeof status>, string> = {
  RECEIVED: "Recebido",
  CONFIRMED: "Confirmado",
  PREPARING: "Em preparo",
  READY: "Pronto",
  CANCELLED: "Cancelado",
};
const money = (cents: number) =>
  (cents / 100).toLocaleString("pt-BR", { style: "currency", currency: "BRL" });
type Command = Parameters<typeof callCustomCommercial>[0];

export function TrainingEntry({ id }: { id: string }) {
  const [data, setData] = useState<z.infer<typeof snapshot> | null>(null);
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [item, setItem] = useState<z.infer<typeof product>>("calabresa");
  const [quantity, setQuantity] = useState(1);
  const [cart, setCart] = useState<TrainingItem[]>([]);
  const [assist, setAssist] = useState("");
  const [suggestion, setSuggestion] = useState<TrainingItem[] | null>(null);
  const [assistError, setAssistError] = useState(false);
  const [view, setView] = useState<"central" | "kitchen" | "tv">("central");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const pending = useRef<Extract<Command, { action: "training_create" }> | null>(null);
  const running = useRef(false);
  const generation = useRef(0);

  useEffect(() => {
    const { data: auth } = supabase.auth.onAuthStateChange((event) => {
      if (event === "SIGNED_OUT" || event === "USER_UPDATED") {
        generation.current++;
        pending.current = null;
        setCart([]);
        setAssist("");
        setSuggestion(null);
        setData(null);
        setMessage("Sessão encerrada. Consulte novamente.");
      }
    });
    return () => {
      generation.current++;
      auth.subscription.unsubscribe();
    };
  }, []);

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
      const result = snapshot.parse(await callCustomCommercial(command));
      if (result.contract_id !== id || attempt !== generation.current) throw new Error();
      setData(result);
      if (command.action === "training_create") {
        pending.current = null;
        setCart([]);
        setAssist("");
        setSuggestion(null);
      }
    } catch {
      if (attempt === generation.current) {
        setData(null);
        setMessage("Treinamento indisponível. Confira a sessão e consulte novamente.");
      }
    } finally {
      running.current = false;
      setBusy(false);
      setPassword("");
    }
  };

  const create = () => {
    if (running.current || (!pending.current && !cart.length)) return;
    pending.current ??= {
      id,
      action: "training_create",
      requestId: crypto.randomUUID(),
      items: cart,
    };
    void run(pending.current);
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
        {!data ? (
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
                  onClick={() => setView(key)}
                >
                  {key === "central" ? "Central" : key === "kitchen" ? "Cozinha" : "TV"}
                </Button>
              ))}
              <Button
                variant="outline"
                disabled={busy}
                onClick={() => void run({ id, action: "training_snapshot" })}
              >
                Atualizar
              </Button>
            </div>
            {view === "central" && (
              <fieldset disabled={busy} className="space-y-3 rounded-lg border p-3">
                <legend>Pedido de treinamento</legend>
                {pending.current ? (
                  <p>Há um registro pendente de conferência. Reenvie a mesma solicitação.</p>
                ) : (
                  <>
                    <label className="block">
                      Produto
                      <select
                        value={item}
                        onChange={(event) => setItem(product.parse(event.target.value))}
                        className="mt-1 block w-full rounded-lg border bg-background p-2"
                      >
                        {product.options.map((key) => (
                          <option key={key} value={key}>
                            {trainingProducts[key].name}
                          </option>
                        ))}
                      </select>
                    </label>
                    <label className="block">
                      Quantidade
                      <select
                        value={quantity}
                        onChange={(event) => setQuantity(Number(event.target.value))}
                        className="ml-2 rounded-lg border bg-background p-2"
                      >
                        {Array.from({ length: 10 }, (_, index) => index + 1).map((n) => (
                          <option key={n}>{n}</option>
                        ))}
                      </select>
                    </label>
                    <Button
                      variant="outline"
                      disabled={cart.length >= 20}
                      onClick={() => setCart((old) => [...old, { product: item, quantity }])}
                    >
                      Adicionar ao carrinho
                    </Button>
                    {data.assist_enabled && (
                      <section className="space-y-2 rounded-lg border p-3">
                        <h2 className="font-semibold">NEROXA Assist · treinamento</h2>
                        <label className="block text-sm">
                          Digite um pedido fictício, sem dados pessoais
                          <textarea
                            maxLength={500}
                            value={assist}
                            onChange={(event) => {
                              setAssist(event.target.value);
                              setSuggestion(null);
                              setAssistError(false);
                            }}
                            className="mt-1 min-h-20 w-full rounded-lg border bg-background p-2"
                            placeholder="Duas pizzas de calabresa e uma pizza de frango"
                          />
                        </label>
                        <Button
                          variant="outline"
                          onClick={() => {
                            const result = parseTrainingAssist(assist);
                            setSuggestion(result);
                            setAssistError(!result);
                          }}
                        >
                          Interpretar
                        </Button>
                        {assistError && (
                          <p role="alert">Confira o texto e os produtos de treinamento.</p>
                        )}
                        {suggestion && (
                          <>
                            <ul>
                              {suggestion.map((line, i) => (
                                <li key={i}>
                                  {line.quantity} × {trainingProducts[line.product].name}
                                </li>
                              ))}
                            </ul>
                            <Button
                              disabled={cart.length + suggestion.length > 20}
                              onClick={() => {
                                setCart((old) => [...old, ...suggestion]);
                                setSuggestion(null);
                                setAssist("");
                              }}
                            >
                              Conferir e adicionar ao carrinho
                            </Button>
                          </>
                        )}
                      </section>
                    )}
                    <ul className="space-y-2">
                      {cart.map((line, i) => (
                        <li key={i} className="flex items-center justify-between gap-2">
                          <span>
                            {line.quantity} × {trainingProducts[line.product].name}
                          </span>
                          <Button
                            variant="outline"
                            onClick={() => setCart((old) => old.filter((_, n) => n !== i))}
                          >
                            Remover
                          </Button>
                        </li>
                      ))}
                    </ul>
                    <p className="font-semibold">
                      Total fictício:{" "}
                      {money(
                        cart.reduce(
                          (sum, line) => sum + trainingProducts[line.product].cents * line.quantity,
                          0,
                        ),
                      )}
                    </p>
                  </>
                )}
                <Button disabled={!pending.current && !cart.length} onClick={create}>
                  Registrar pedido fictício
                </Button>
              </fieldset>
            )}
            <section aria-label="Pedidos de treinamento" className="grid gap-3 sm:grid-cols-2">
              {data.orders
                .filter((o) =>
                  view === "central"
                    ? true
                    : view === "kitchen"
                      ? ["CONFIRMED", "PREPARING", "READY"].includes(o.status)
                      : ["CONFIRMED", "PREPARING", "READY"].includes(o.status),
                )
                .map((o) => (
                  <article key={o.id} className="space-y-2 rounded-lg border p-3">
                    <h2 className="text-xl font-semibold">
                      #{o.number} · {labels[o.status]}
                    </h2>
                    {view !== "tv" && (
                      <>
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
                      </>
                    )}
                  </article>
                ))}
            </section>
          </>
        )}
        {message && <p role="status">{message}</p>}
      </Card>
    </main>
  );
}
