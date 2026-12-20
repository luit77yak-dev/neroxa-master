import { it } from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { dispatchServicesProvisioning } from "../../src/features/master/implementation/services-dispatch.server.ts";

function fixture(segment = "barber") {
  const target = { organization_id: randomUUID(), instance_id: randomUUID() };
  const event = {
    ...target,
    event_id: randomUUID(),
    revision: 1,
    status: "active",
    type: "services.provision.v1",
    features: ["special", "calendar"],
    shop: { name: "Unidade fictícia", slug: "teste-segmento", segment },
  };
  const job_id = randomUUID();
  const readback = {
    ...target,
    event_id: event.event_id,
    revision: 1,
    status: "active",
    features: ["calendar", "special"],
    slug: event.shop.slug,
    segment,
    owner_ready: true,
  };
  const calls = [];
  const receipts = [];
  const authority = {
    async getDispatch(input) {
      assert.deepEqual(input, target);
      return { job_id, event };
    },
    async applyAndProjectOwner(input) {
      calls.push(input);
      return {
        event_id: input.event_id,
        instance_id: input.instance_id,
        revision: 1,
        outcome: calls.length === 1 ? "applied" : "duplicate",
      };
    },
    async readback(input) {
      assert.deepEqual(input, target);
      return readback;
    },
    async confirmDispatch(id, receipt, read) {
      assert.equal(id, job_id);
      assert.deepEqual(read, readback);
      receipts.push(receipt);
      return { ...target, ready: true, event_id: event.event_id, revision: 1 };
    },
  };
  return { target, event, authority, calls, receipts, readback };
}

for (const segment of ["barber", "tattoo", "auto", "beauty"]) {
  it("dispatches with the authoritative owner and matching readback for " + segment, async () => {
    const f = fixture(segment);
    assert.deepEqual(await dispatchServicesProvisioning(f.target, f.authority), {
      state: "confirmed",
      instance_id: f.target.instance_id,
      revision: 1,
    });
    assert.equal(f.calls[0].shop.segment, segment);
    assert.equal(f.receipts[0].outcome, "applied");
  });
}

it("waits for the owner and replays the exact original correlated event", async () => {
  const f = fixture();
  f.readback.owner_ready = false;
  assert.deepEqual(await dispatchServicesProvisioning(f.target, f.authority), {
    state: "awaiting_owner",
  });
  assert.equal(f.receipts.length, 0);
  f.readback.owner_ready = true;
  assert.equal((await dispatchServicesProvisioning(f.target, f.authority)).state, "confirmed");
  assert.deepEqual(f.calls[0], f.calls[1]);
  assert.equal(f.receipts[0].outcome, "duplicate");
});

it("keeps the outbox when a transport, readback or confirmation fails", async () => {
  const f = fixture();
  const originalReadback = f.authority.readback;
  f.authority.readback = () => {
    throw new Error("private test details");
  };
  assert.deepEqual(await dispatchServicesProvisioning(f.target, f.authority), { state: "retry" });
  assert.equal(f.receipts.length, 0);
  f.authority.readback = originalReadback;
  f.readback.revision = 2;
  assert.deepEqual(await dispatchServicesProvisioning(f.target, f.authority), {
    state: "inconsistent",
  });
  assert.equal(f.receipts.length, 0);
  f.readback.revision = 1;
  f.readback.organization_id = randomUUID();
  assert.deepEqual(await dispatchServicesProvisioning(f.target, f.authority), {
    state: "inconsistent",
  });
  assert.equal(f.receipts.length, 0);
});
