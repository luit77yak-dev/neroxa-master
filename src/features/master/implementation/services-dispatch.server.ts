// Server-only orchestration. The deployment must connect verified, scoped repositories
// and transport. This file does not register a route, scheduler, secret, or HTTP client.
export type ServicesSegment = "barber" | "tattoo" | "auto" | "beauty";
export type ServicesFeature = "calendar" | "special" | "finance" | "inventory";

export type ServicesTarget = {
  organization_id: string;
  instance_id: string;
};

export type ServicesProvisionEvent = ServicesTarget & {
  type: "services.provision.v1";
  event_id: string;
  revision: 1;
  status: "active";
  features: ServicesFeature[];
  shop: { name: string; slug: string; segment: ServicesSegment };
};

export type ServicesReceipt = {
  event_id: string;
  instance_id: string;
  revision: 1;
  outcome: "applied" | "duplicate";
};

export type ServicesReadback = ServicesTarget & {
  event_id: string;
  revision: 1;
  status: "active";
  features: ServicesFeature[];
  slug: string;
  segment: ServicesSegment;
  owner_ready: true;
};

export type ServicesDispatchAuthority = {
  getDispatch(target: ServicesTarget): Promise<unknown>;
  // Apply the immutable event, then project only the verified owner, if assigned.
  // An existing/reconciled event must return the same correlation IDs.
  applyAndProjectOwner(event: ServicesProvisionEvent): Promise<unknown>;
  // Observe live Services state independently of the returned event receipt.
  readback(target: ServicesTarget): Promise<unknown>;
  confirmDispatch(
    jobId: string,
    receipt: ServicesReceipt,
    readback: ServicesReadback,
  ): Promise<unknown>;
};

type DispatchResult =
  | { state: "idle" | "retry" | "awaiting_owner" | "inconsistent" }
  | { state: "confirmed"; instance_id: string; revision: 1 };

const segments = new Set<ServicesSegment>(["barber", "tattoo", "auto", "beauty"]);
const features = new Set<ServicesFeature>(["calendar", "special", "finance", "inventory"]);
const uuid = (id: unknown): id is string =>
  typeof id === "string" && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(id);
const record = (value: unknown): Record<string, unknown> | undefined =>
  value !== null && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : undefined;
const exactTarget = (row: Record<string, unknown>, target: ServicesTarget) =>
  row["organization_id"] === target.organization_id && row["instance_id"] === target.instance_id;

function modules(input: unknown): ServicesFeature[] | undefined {
  if (
    !Array.isArray(input) ||
    !input.includes("calendar") ||
    new Set(input).size !== input.length ||
    !input.every((item) => features.has(item as ServicesFeature))
  )
    return;
  return [...(input as ServicesFeature[])].sort();
}

function managedEvent(input: unknown, target: ServicesTarget): ServicesProvisionEvent | undefined {
  const row = record(input);
  const shop = record(row?.["shop"]);
  const granted = modules(row?.["features"]);
  if (
    !row ||
    !shop ||
    !granted ||
    !exactTarget(row, target) ||
    row["type"] !== "services.provision.v1" ||
    row["revision"] !== 1 ||
    row["status"] !== "active" ||
    !uuid(row["event_id"]) ||
    typeof shop["name"] !== "string" ||
    shop["name"].length < 2 ||
    shop["name"].length > 100 ||
    typeof shop["slug"] !== "string" ||
    !/^[a-z0-9][a-z0-9-]{1,60}$/.test(shop["slug"]) ||
    !segments.has(shop["segment"] as ServicesSegment)
  )
    return;
  return {
    ...target,
    type: "services.provision.v1",
    event_id: row["event_id"],
    revision: 1,
    status: "active",
    features: granted,
    shop: { name: shop["name"], slug: shop["slug"], segment: shop["segment"] as ServicesSegment },
  };
}

function correlatedReceipt(
  input: unknown,
  event: ServicesProvisionEvent,
): ServicesReceipt | undefined {
  const receipt = record(input);
  const outcome = receipt?.["outcome"];
  if (
    receipt?.["event_id"] !== event.event_id ||
    receipt["instance_id"] !== event.instance_id ||
    receipt["revision"] !== event.revision ||
    (outcome !== "applied" && outcome !== "duplicate")
  )
    return;
  return { event_id: event.event_id, instance_id: event.instance_id, revision: 1, outcome };
}

/** Runs one canonical queued event. On failure never mark the instance active in this layer. */
export async function dispatchServicesProvisioning(
  target: ServicesTarget,
  authority: ServicesDispatchAuthority,
): Promise<DispatchResult> {
  if (!uuid(target.organization_id) || !uuid(target.instance_id)) return { state: "inconsistent" };
  try {
    const work = await authority.getDispatch(target);
    if (work == null) return { state: "idle" };
    const job = record(work);
    const event = managedEvent(job?.["event"], target);
    const jobId = job?.["job_id"];
    if (!uuid(jobId) || !event) return { state: "inconsistent" };

    const receipt = correlatedReceipt(await authority.applyAndProjectOwner(event), event);
    if (!receipt) return { state: "inconsistent" };
    const view = record(await authority.readback(target));
    if (
      !view ||
      !exactTarget(view, target) ||
      view["event_id"] !== event.event_id ||
      view["revision"] !== 1 ||
      view["status"] !== "active" ||
      view["slug"] !== event.shop.slug ||
      view["segment"] !== event.shop.segment ||
      JSON.stringify(modules(view["features"])) !== JSON.stringify(event.features)
    )
      return { state: "inconsistent" };
    if (view["owner_ready"] !== true) return { state: "awaiting_owner" };

    const confirmed = record(
      await authority.confirmDispatch(jobId, receipt, {
        ...target,
        event_id: event.event_id,
        revision: 1,
        status: "active",
        features: event.features,
        slug: event.shop.slug,
        segment: event.shop.segment,
        owner_ready: true,
      }),
    );
    if (
      !confirmed ||
      confirmed["ready"] !== true ||
      !exactTarget(confirmed, target) ||
      confirmed["event_id"] !== event.event_id ||
      confirmed["revision"] !== 1
    )
      return { state: "inconsistent" };
    return { state: "confirmed", instance_id: event.instance_id, revision: 1 };
  } catch {
    // Fail closed. The next run reuses the stored canonical event; no raw data or connection logs.
    return { state: "retry" };
  }
}
