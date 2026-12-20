import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { test } from "node:test";
import {
  createMasterReleaseGateway,
  createMasterReleasePgReader,
} from "../../src/features/master/implementation/services-release-gateway.server.ts";

const origin = "https://master-qa.neroxa.test";
const token = randomBytes(36).toString("base64url");
const pair = () => ({ organization_id: randomUUID(), instance_id: randomUUID() });
const endpoint = origin + "/v1/services/release";

function makeRequest(
  data,
  { url = endpoint, method = "POST", bearer = token, type = "application/json", parent, body } = {},
) {
  return new Request(url, {
    method,
    headers: {
      "Content-Type": type,
      Accept: "application/json",
      ...(bearer ? { Authorization: "Bearer " + bearer } : {}),
      ...(parent ? { Origin: parent } : {}),
    },
    ...(method === "POST" ? { body: body ?? JSON.stringify(data) } : {}),
  });
}

function config(target, reader = async () => ({ ready: false, receipt_pending: false })) {
  return {
    enabled: "private-review-v1",
    origin,
    transportToken: token,
    allowedTargets: [target],
    readRelease: reader,
  };
}

test("opt-in exige origem HTTPS de QA e vínculos explícitos", () => {
  const target = pair();
  assert.throws(() => createMasterReleaseGateway({ ...config(target), enabled: undefined }));
  assert.throws(() =>
    createMasterReleaseGateway({ ...config(target), origin: "https://master.neroxa.ia.br" }),
  );
  assert.throws(() => createMasterReleaseGateway({ ...config(target), origin: origin + "/" }));
  assert.throws(() =>
    createMasterReleaseGateway({ ...config(target), allowedTargets: [target, target] }),
  );
  assert.throws(() => createMasterReleaseGateway({ ...config(target), transportToken: "teste" }));
});

test("método, origem, corpo e Bearer não autorizados não chamam o banco", async () => {
  const target = pair();
  let calls = 0;
  const app = createMasterReleaseGateway(
    config(target, async () => {
      calls++;
      return {};
    }),
  );
  const cases = [
    [{ bearer: null }, 403],
    [{ bearer: randomBytes(36).toString("base64url") }, 403],
    [{ parent: origin }, 403],
    [{ method: "GET" }, 404],
    [{ url: "https://barber-qa.neroxa.test/v1/services/release" }, 404],
    [{ url: endpoint + "?probe=1" }, 404],
    [{ type: "text/plain" }, 415],
    [{ body: "{" }, 400],
    [{ body: JSON.stringify({ ...target, ready: true }) }, 400],
    [{ body: " ".repeat(2000) }, 413],
  ];
  for (const [options, expected] of cases) {
    assert.equal((await app(makeRequest(target, options))).status, expected);
  }
  const outside = await app(makeRequest({ ...target, organization_id: randomUUID() }));
  assert.equal(outside.status, 200);
  assert.deepEqual(await outside.json(), { ready: false, receipt_pending: false });
  assert.equal(calls, 0);
});

test("normaliza o recibo, não propaga campos extras, impede cache", async () => {
  const target = pair();
  const confirmed = {
    ...target,
    ready: true,
    receipt_pending: false,
    event_id: randomUUID(),
    revision: 1,
    segment: "auto",
  };
  const app = createMasterReleaseGateway(
    config(target, async () => ({ ...confirmed, internal: "fixture" })),
  );
  const response = await app(makeRequest(target, { type: "application/json; charset=utf-8" }));
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.equal(response.headers.get("access-control-allow-origin"), null);
  assert.deepEqual(await response.json(), confirmed);
});

test("Master indisponível, resposta divergente ou ativa sem revisão vigente fecham o gateway", async () => {
  const target = pair();
  const responses = [
    null,
    {
      ...target,
      ready: true,
      receipt_pending: false,
      revision: 0,
      event_id: randomUUID(),
      segment: "barber",
    },
    {
      ...target,
      ready: true,
      receipt_pending: true,
      revision: 1,
      event_id: randomUUID(),
      segment: "barber",
    },
    {
      ...target,
      ready: true,
      receipt_pending: false,
      revision: 1,
      event_id: randomUUID(),
      segment: "other",
    },
    {
      ...pair(),
      ready: true,
      receipt_pending: false,
      revision: 1,
      event_id: randomUUID(),
      segment: "barber",
    },
  ];
  for (const item of responses) {
    const response = await createMasterReleaseGateway(config(target, async () => item))(
      makeRequest(target),
    );
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), { error: "indisponivel" });
  }
  const response = await createMasterReleaseGateway(
    config(target, async () => {
      throw Error("fixture interna");
    }),
  )(makeRequest(target));
  assert.equal(response.status, 503);
  assert.deepEqual(await response.json(), { error: "indisponivel" });
});

test("lookup executa exclusivamente o RPC de leitura parametrizado", async () => {
  const target = pair();
  const read = createMasterReleasePgReader({
    async query(sql, ids) {
      assert.equal(sql, "select public.get_neroxa_services_release($1::uuid,$2::uuid) as release");
      assert.deepEqual(ids, [target.organization_id, target.instance_id]);
      return { rows: [{ release: { ready: false, receipt_pending: true } }] };
    },
  });
  const response = await createMasterReleaseGateway(config(target, read))(makeRequest(target));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ready: false, receipt_pending: true });
});

test(
  "RPC real local: quatro segmentos, recibo vigente e papel somente leitura",
  { skip: !process.env.NEROXA_TEST_PGLITE },
  async () => {
    const { startMasterServicesFixture } = process.env.NEROXA_GATEWAY_MASTER_FIXTURE
      ? await import(process.env.NEROXA_GATEWAY_MASTER_FIXTURE)
      : await import("./master-services-fixture.mjs");
    const f = await startMasterServicesFixture();
    const beginReader = () => f.pg.exec("reset role; set role qa_master_release_reader;");
    const reader = createMasterReleasePgReader({
      async query(sql, args) {
        await beginReader();
        return f.pg.query(sql, args);
      },
    });
    try {
      await f.pg.exec(
        "create role qa_master_release_reader nosuperuser nocreatedb nocreaterole nobypassrls;" +
          " grant usage on schema public to qa_master_release_reader;" +
          " grant execute on function public.get_neroxa_services_release(uuid,uuid) to qa_master_release_reader;",
      );
      await beginReader();
      await assert.rejects(
        () => f.pg.query("select count(*) from public.neroxa_system_instances"),
        /permission denied/,
      );
      await assert.rejects(
        () =>
          f.pg.query("select public.get_neroxa_services_dispatch($1,$2)", Object.values(pair())),
        /permission denied/,
      );
      for (const segment of ["barber", "tattoo", "auto", "beauty"]) {
        const u = await f.makeUnit(segment);
        const target = { organization_id: u.organization_id, instance_id: u.instance_id };
        const app = createMasterReleaseGateway(config(target, reader));
        await f.queue(u.job_id);
        assert.deepEqual(await (await app(makeRequest(target))).json(), {
          ready: false,
          receipt_pending: true,
        });

        const { event } = await f.getDispatch(target);
        await f.confirmDispatch(
          u.job_id,
          { event_id: event.event_id, instance_id: u.instance_id, revision: 1, outcome: "applied" },
          {
            ...target,
            event_id: event.event_id,
            revision: 1,
            status: "active",
            features: event.features,
            slug: event.shop.slug,
            segment,
            owner_ready: true,
          },
        );
        const response = await app(makeRequest(target));
        assert.equal(response.status, 200);
        assert.deepEqual(await response.json(), {
          ...target,
          ready: true,
          receipt_pending: false,
          event_id: event.event_id,
          revision: 1,
          segment,
        });
        await f.role("authenticated", "ADMIN");
        await f.run("select public.transition_neroxa_instance_status($1,'SUSPENDED')", [
          u.instance_id,
        ]);
        assert.deepEqual(await (await app(makeRequest(target))).json(), {
          ready: false,
          receipt_pending: false,
        });
      }
    } finally {
      await f.close();
    }
  },
);
