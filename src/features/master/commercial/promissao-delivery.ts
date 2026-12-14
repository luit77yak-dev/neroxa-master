import { z } from "zod";
import {
  commercialActionSchema,
  commercialPayload,
  validateInstrumentRegistration,
  type verifiedCommercialClaims,
} from "./custom-commercial-transport";
import { proposalOwnerOrigin } from "./proposal-owner-surface";

const contract = { id: z.string().uuid() };
const instance = { ...contract, instanceId: z.string().uuid() };
const until = z.iso.datetime({ offset: true });
const sha256 = z.string().regex(/^[0-9a-f]{64}$/);

export const deliveryInput = z.union([
  commercialActionSchema,
  z.discriminatedUnion("action", [
    z
      .object({
        ...contract,
        action: z.literal("issue_instrument"),
        proposalId: z.string().uuid(),
        body: z.string().min(100).max(24000),
        sha256,
        confirmed: z.literal(true),
      })
      .strict(),
    z.object({ ...contract, action: z.literal("prepare_instance"), until }).strict(),
    z
      .object({
        ...instance,
        action: z.literal("stage_setup"),
        revision: z.number().int().min(0),
        setup: z.record(z.string(), z.json()),
      })
      .strict(),
    z.object({ ...instance, action: z.literal("open_training"), until }).strict(),
    z.object({ ...contract, action: z.literal("close_training") }).strict(),
    z
      .object({
        ...instance,
        action: z.literal("record_qualification"),
        report: z.record(z.string(), z.json()),
      })
      .strict(),
    z.object({ ...contract, action: z.literal("mark_ready"), sha256 }).strict(),
    z.object({ ...instance, action: z.literal("inspect_admission") }).strict(),
    z.object({ ...instance, action: z.literal("convert"), confirmed: z.literal(true) }).strict(),
  ]),
]);
export type DeliveryInput = z.infer<typeof deliveryInput>;

const ownerActions = new Set<DeliveryInput["action"]>([
  "review_contract",
  "customer_sign",
  "review_operational",
  "accept_operational",
  "training_snapshot",
  "training_tv",
  "training_quote",
  "training_create",
  "training_advance",
]);
const staffActions = new Set<DeliveryInput["action"]>([
  "issue_instrument",
  "review_provider_contract",
  "provider_sign",
  "prepare_instance",
  "stage_setup",
  "open_training",
  "close_training",
  "record_qualification",
  "mark_ready",
  "inspect_admission",
  "convert",
]);

type Claims = ReturnType<typeof verifiedCommercialClaims>;
type Query = (sql: string, values: string[]) => Promise<{ rows: { receipt: unknown }[] }>;

export async function executePromissaoDelivery(
  request: Request,
  input: DeliveryInput,
  claims: Claims,
  env: Record<string, string | undefined>,
  queries: { staff: Query; owner: Query },
) {
  const owner = ownerActions.has(input.action);
  const origin = owner ? proposalOwnerOrigin : "https://master.neroxa.ia.br";
  if (
    (!owner && !staffActions.has(input.action)) ||
    env["NEROXA_PROMISSAO_DELIVERY_ENABLED"] !== "true" ||
    env["NEROXA_PROPOSAL_ONLY_ENABLED"] === "true" ||
    request.method !== "POST" ||
    new URL(request.url).origin !== origin ||
    request.headers.get("origin") !== origin ||
    claims.aal !== "aal2" ||
    !("id" in input) ||
    input.id !== env["NEROXA_PROMISSAO_DELIVERY_CONTRACT_ID"] ||
    (owner && env["NEROXA_PROMISSAO_DELIVERY_OWNER_ENABLED"] !== "true")
  ) {
    throw new Error("Etapa contratual indisponível.");
  }

  let action: string = input.action;
  let payload: Record<string, unknown>;
  switch (input.action) {
    case "issue_instrument": {
      const approved = await validateInstrumentRegistration({
        id: input.id,
        version: 1,
        body: input.body,
        sha256: input.sha256,
        confirmed: input.confirmed,
      });
      payload = { body: approved.body, proposal_id: input.proposalId };
      action = "issue_contract";
      break;
    }
    case "prepare_instance":
      payload = { until: input.until };
      break;
    case "stage_setup":
      payload = { instance_id: input.instanceId, revision: input.revision, setup: input.setup };
      break;
    case "open_training":
      payload = { instance_id: input.instanceId, until: input.until };
      break;
    case "close_training":
      payload = {};
      break;
    case "record_qualification":
      payload = { instance_id: input.instanceId, report: input.report };
      break;
    case "mark_ready":
      payload = { sha256: input.sha256 };
      break;
    case "inspect_admission":
      payload = { instance_id: input.instanceId };
      break;
    case "convert":
      payload = { instance_id: input.instanceId, confirmed: input.confirmed };
      break;
    default:
      payload = commercialPayload(input);
      break;
  }
  const sql = owner
    ? "select neroxa_promissao_delivery.owner($1::text,$2::jsonb,$3::uuid,$4::jsonb) as receipt"
    : "select neroxa_promissao_delivery.staff($1::text,$2::jsonb,$3::uuid,$4::jsonb) as receipt";
  const result = await queries[owner ? "owner" : "staff"](sql, [
    action,
    JSON.stringify(claims),
    input.id,
    JSON.stringify(payload),
  ]);
  const receipt = result.rows[0]?.receipt;
  if (
    result.rows.length !== 1 ||
    !receipt ||
    typeof receipt !== "object" ||
    Array.isArray(receipt)
  ) {
    throw new Error("Etapa contratual sem recibo confirmado.");
  }
  return receipt;
}
