import { useState } from "react";
import { Button } from "@/components/ui/button";
import { callInstrumentRegistration } from "./custom-commercial-client";
import {
  validateInstrumentRegistration,
  verifiedRegistrationReceipt,
} from "./custom-commercial-transport";

export function InstrumentRegistration({ id, version }: { id: string; version: number }) {
  const [body, setBody] = useState("");
  const [sha256, setSha256] = useState("");
  const [confirmed, setConfirmed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [done, setDone] = useState(false);
  const [message, setMessage] = useState("");

  const read = async (file: File | undefined) => {
    setBusy(true);
    setBody("");
    setSha256("");
    setConfirmed(false);
    setMessage("");
    try {
      if (!file || file.size > 48000) throw new Error();
      const text = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(
        await file.arrayBuffer(),
      );
      if (text.startsWith("\uFEFF") || text.includes("\0")) throw new Error();
      setBody(text);
    } catch {
      setMessage("Selecione o texto integral aprovado em UTF-8, sem BOM, de até 48.000 bytes.");
    } finally {
      setBusy(false);
    }
  };

  const register = async () => {
    if (busy || done || !confirmed) return;
    setBusy(true);
    setMessage("");
    try {
      const input = await validateInstrumentRegistration({
        id,
        version,
        body,
        sha256,
        confirmed: true,
      });
      const result = await callInstrumentRegistration(input);
      verifiedRegistrationReceipt(result, input);
      setDone(true);
      setBody("");
      setConfirmed(false);
      setMessage("Instrumento registrado. Nenhuma assinatura ou cobrança foi realizada.");
    } catch {
      setMessage(
        "Registro não confirmado. Confira o documento, o SHA-256 aprovado, o MFA e a autorização. Não envie para assinatura.",
      );
      setConfirmed(false);
    } finally {
      setBusy(false);
    }
  };

  return (
    <section className="mt-4 min-w-0 space-y-3 rounded-xl border border-border p-4 text-sm">
      <h3 className="font-semibold">Instrumento contratual integral · versão {version}</h3>
      <p className="text-muted-foreground">
        Registro privado, condicionado à autorização específica e ao MFA. Não use minutas.
      </p>
      <p className="text-muted-foreground">
        A proposta aceita não autoriza emissão, assinatura ou cobrança.
      </p>
      {!done && (
        <>
          <label className="block space-y-1">
            <span>Arquivo de texto integral aprovado</span>
            <input
              type="file"
              accept=".txt,text/plain"
              disabled={busy}
              className="block w-full min-w-0 text-sm"
              onChange={(event) => {
                const file = event.currentTarget.files?.[0];
                event.currentTarget.value = "";
                void read(file);
              }}
            />
          </label>
          <label className="block space-y-1">
            <span>SHA-256 da revisão aprovada</span>
            <input
              value={sha256}
              maxLength={64}
              autoComplete="off"
              spellCheck={false}
              disabled={busy}
              className="h-11 w-full rounded-lg border bg-background px-3 font-mono text-xs"
              onChange={(event) => {
                setSha256(event.target.value);
                setConfirmed(false);
              }}
            />
          </label>
          {body && (
            <div
              aria-label="Texto integral a registrar"
              tabIndex={0}
              className="max-h-80 overflow-auto whitespace-pre-wrap break-words rounded-lg border p-3"
            >
              {body}
            </div>
          )}
          <label className="flex items-start gap-2">
            <input
              type="checkbox"
              checked={confirmed}
              disabled={busy || !body}
              onChange={(event) => setConfirmed(event.target.checked)}
            />
            <span>Conferi o texto integral e a autorização específica desta versão.</span>
          </label>
          <Button
            type="button"
            disabled={busy || !body || !confirmed || !/^[a-f0-9]{64}$/.test(sha256)}
            onClick={() => void register()}
          >
            {busy ? "Conferindo..." : "Registrar instrumento"}
          </Button>
        </>
      )}
      {message && <p role="status">{message}</p>}
    </section>
  );
}
