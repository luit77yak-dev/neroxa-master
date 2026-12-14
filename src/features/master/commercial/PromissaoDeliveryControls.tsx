import { useState } from "react";
import { z } from "zod";
import { Button } from "@/components/ui/button";
import { callPromissaoDelivery } from "./custom-commercial-client";
import { contractAccessPath } from "./proposal-recovery";
import { proposalOwnerOrigin } from "./proposal-owner-surface";
import type { DeliveryInput } from "./promissao-delivery";

const fieldStyle = "mt-1 w-full rounded-md border bg-background px-3 py-2";
const issueReceipt = z
  .object({
    contract_id: z.string().uuid(),
    version: z.literal(1),
    sha256: z.string().regex(/^[0-9a-f]{64}$/),
    registered: z.literal(true),
    issued: z.literal(true),
  })
  .strict();

export function PromissaoIssueInstrument({ proposalId }: { proposalId: string }) {
  const [id, setId] = useState("");
  const [file, setFile] = useState<File | null>(null);
  const [expected, setExpected] = useState("");
  const [confirmed, setConfirmed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [issuedId, setIssuedId] = useState<string | null>(null);

  async function issue() {
    if (!file || !confirmed || busy) return;
    setBusy(true);
    setMessage("");
    try {
      if (file.size < 100 || file.size > 48000) throw new Error();
      const bytes = await file.arrayBuffer();
      const body = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes);
      const sha256 = [...new Uint8Array(await crypto.subtle.digest("SHA-256", bytes))]
        .map((byte) => byte.toString(16).padStart(2, "0"))
        .join("");
      if (sha256 !== expected.trim()) throw new Error();
      const receipt = issueReceipt.parse(
        await callPromissaoDelivery({
          action: "issue_instrument",
          id: id.trim(),
          proposalId,
          body,
          sha256,
          confirmed: true,
        }),
      );
      if (receipt.contract_id !== id.trim() || receipt.sha256 !== sha256) throw new Error();
      setIssuedId(receipt.contract_id);
      setConfirmed(false);
      setMessage("Instrumento registrado e disponibilizado para assinatura.");
    } catch {
      setMessage("Emissão não confirmada. Confira o arquivo, o hash aprovado e a autorização.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <details className="rounded-md border p-3">
      <summary className="cursor-pointer font-medium">Registrar e emitir instrumento</summary>
      <div className="mt-3 space-y-2">
        <label className="block">
          Identificador autorizado do contrato
          <input
            className={fieldStyle}
            value={id}
            onChange={(e) => {
              setId(e.target.value);
              setConfirmed(false);
            }}
            disabled={busy}
          />
        </label>
        <label className="block">
          Instrumento definitivo em texto UTF-8
          <input
            className={fieldStyle}
            type="file"
            accept=".txt,text/plain"
            onChange={(e) => {
              setFile(e.target.files?.[0] ?? null);
              setConfirmed(false);
            }}
            disabled={busy}
          />
        </label>
        <label className="block">
          SHA-256 aprovado do instrumento
          <input
            className={fieldStyle}
            value={expected}
            onChange={(e) => {
              setExpected(e.target.value);
              setConfirmed(false);
            }}
            disabled={busy}
          />
        </label>
        <label className="flex items-start gap-2">
          <input
            type="checkbox"
            checked={confirmed}
            onChange={(e) => setConfirmed(e.target.checked)}
            disabled={busy}
          />
          Confirmo que o arquivo é a versão definitiva autorizada para esta proposta.
        </label>
        <Button type="button" disabled={!confirmed || !file || busy} onClick={() => void issue()}>
          Emitir instrumento
        </Button>
        {issuedId && <PromissaoContractLinks id={issuedId} />}
        {message && <p role="status">{message}</p>}
      </div>
    </details>
  );
}

export function PromissaoContractLinks({ id }: { id: string }) {
  const contract = contractAccessPath(id);
  return (
    <div className="flex flex-wrap gap-3 text-sm">
      <a className="underline" href={contract + "&review=provider"}>
        Conferência e assinatura NEROXA
      </a>
      <a
        className="underline"
        href={proposalOwnerOrigin + contract}
        target="_blank"
        rel="noreferrer"
      >
        Instrumento do proprietário
      </a>
      <a
        className="underline"
        href={proposalOwnerOrigin + contract + "&review=training"}
        target="_blank"
        rel="noreferrer"
      >
        Treinamento do proprietário
      </a>
      <a
        className="underline"
        href={proposalOwnerOrigin + contract + "&review=operational"}
        target="_blank"
        rel="noreferrer"
      >
        Aceite operacional
      </a>
    </div>
  );
}

const actions = [
  ["prepare_instance", "Reservar e preparar instância fechada"],
  ["stage_setup", "Registrar configuração fechada"],
  ["open_training", "Abrir janela de treinamento"],
  ["close_training", "Encerrar treinamento"],
  ["record_qualification", "Registrar relatório de qualificação"],
  ["mark_ready", "Disponibilizar relatório para aceite"],
  ["convert", "Converter após entrega e aceite"],
  ["inspect_admission", "Conferir prontidão para admissão"],
] as const;
type StaffAction = (typeof actions)[number][0];

export function PromissaoProvisioning({ id }: { id: string }) {
  const [action, setAction] = useState<StaffAction>("prepare_instance");
  const [instanceId, setInstanceId] = useState("");
  const [until, setUntil] = useState("");
  const [revision, setRevision] = useState("0");
  const [file, setFile] = useState<File | null>(null);
  const [digest, setDigest] = useState("");
  const [confirmed, setConfirmed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [receipt, setReceipt] = useState("");
  const needsInstance = [
    "stage_setup",
    "open_training",
    "record_qualification",
    "convert",
    "inspect_admission",
  ].includes(action);
  const needsDate = action === "prepare_instance" || action === "open_training";
  const needsFile = action === "stage_setup" || action === "record_qualification";

  async function submit() {
    if (busy || !confirmed) return;
    setBusy(true);
    setReceipt("");
    try {
      let command: DeliveryInput;
      switch (action) {
        case "prepare_instance":
          command = { id, action, until: new Date(until).toISOString() };
          break;
        case "open_training":
          command = {
            id,
            action,
            instanceId: instanceId.trim(),
            until: new Date(until).toISOString(),
          };
          break;
        case "stage_setup":
        case "record_qualification": {
          if (!file || file.size > 20000) throw new Error();
          const value = z.record(z.string(), z.json()).parse(JSON.parse(await file.text()));
          command =
            action === "stage_setup"
              ? {
                  id,
                  action,
                  instanceId: instanceId.trim(),
                  revision: Number(revision),
                  setup: value,
                }
              : { id, action, instanceId: instanceId.trim(), report: value };
          break;
        }
        case "mark_ready":
          command = { id, action, sha256: digest.trim() };
          break;
        case "inspect_admission":
          command = { id, action, instanceId: instanceId.trim() };
          break;
        case "convert":
          command = { id, action, instanceId: instanceId.trim(), confirmed: true };
          break;
        default:
          command = { id, action };
      }
      const result = await callPromissaoDelivery(command);
      const parsed = z
        .object({
          instance_id: z.string().uuid().optional(),
          preparation_id: z.string().uuid().optional(),
          sha256: z.string().optional(),
          payload_sha256: z.string().optional(),
          blockers: z.array(z.string()).optional(),
        })
        .parse(result);
      if (parsed.instance_id) setInstanceId(parsed.instance_id);
      if (parsed.sha256) setDigest(parsed.sha256);
      const confirmation = [
        parsed.instance_id,
        parsed.preparation_id,
        parsed.sha256,
        parsed.payload_sha256,
      ]
        .filter(Boolean)
        .join(" · ");
      setReceipt(
        parsed.blockers?.length
          ? "Admissão pendente · " + parsed.blockers.join(" · ")
          : "Etapa confirmada." + (confirmation ? " " + confirmation : ""),
      );
    } catch {
      setReceipt("Etapa não confirmada. Confira o estado antes de repetir.");
    } finally {
      setConfirmed(false);
      setBusy(false);
    }
  }

  return (
    <details className="space-y-3 rounded-md border p-3 text-sm">
      <summary className="cursor-pointer font-medium">
        Preparação e homologação da Promissão
      </summary>
      <form
        className="space-y-2"
        onSubmit={(event) => {
          event.preventDefault();
          void submit();
        }}
      >
        <fieldset className="space-y-2" disabled={busy}>
          <label className="block">
            Etapa
            <select
              className={fieldStyle}
              value={action}
              onChange={(e) => {
                setAction(e.target.value as StaffAction);
                setConfirmed(false);
                setReceipt("");
                setFile(null);
              }}
            >
              {actions.map(([key, label]) => (
                <option key={key} value={key}>
                  {label}
                </option>
              ))}
            </select>
          </label>
          {needsInstance && (
            <label className="block">
              Identificador da instância
              <input
                required
                className={fieldStyle}
                value={instanceId}
                onChange={(e) => {
                  setInstanceId(e.target.value);
                  setConfirmed(false);
                }}
              />
            </label>
          )}
          {needsDate && (
            <label className="block">
              Encerramento da janela no seu horário local
              <input
                required
                type="datetime-local"
                className={fieldStyle}
                value={until}
                onChange={(e) => {
                  setUntil(e.target.value);
                  setConfirmed(false);
                }}
              />
            </label>
          )}
          {needsFile && (
            <label className="block">
              {action === "stage_setup" ? "Arquivo de configuração" : "Relatório revisado"} em JSON
              <input
                key={action}
                required
                type="file"
                accept=".json,application/json"
                className={fieldStyle}
                onChange={(e) => {
                  setFile(e.target.files?.[0] ?? null);
                  setConfirmed(false);
                }}
              />
            </label>
          )}
          {action === "stage_setup" && (
            <label className="block">
              Revisão da configuração atual
              <input
                required
                type="number"
                min="0"
                className={fieldStyle}
                value={revision}
                onChange={(e) => {
                  setRevision(e.target.value);
                  setConfirmed(false);
                }}
              />
            </label>
          )}
          {action === "mark_ready" && (
            <label className="block">
              SHA-256 do relatório qualificado
              <input
                required
                className={fieldStyle}
                value={digest}
                onChange={(e) => {
                  setDigest(e.target.value);
                  setConfirmed(false);
                }}
              />
            </label>
          )}
          <label className="flex items-start gap-2">
            <input
              type="checkbox"
              checked={confirmed}
              onChange={(e) => setConfirmed(e.target.checked)}
            />
            {action === "convert"
              ? "Confirmo a conversão autorizada após entrega documentada e aceite. Esta etapa registra a mensalidade pendente."
              : "Confirmo a etapa e a autorização vigente."}
          </label>
          <Button type="submit" disabled={!confirmed}>
            Executar etapa
          </Button>
        </fieldset>
        {receipt && (
          <p className="break-all" role="status">
            {receipt}
          </p>
        )}
      </form>
    </details>
  );
}
