import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { readFile } from "node:fs/promises";
import { basename, join } from "node:path";
import { execFileSync } from "node:child_process";

const pglite = process.env.NEROXA_TEST_PGLITE
  ? await import(process.env.NEROXA_TEST_PGLITE)
  : await import("@electric-sql/pglite");
const pg = new pglite.PGlite();
const baseDir = process.env.NEROXA_TEST_MASTER_BASE ?? "supabase/migrations";
const pin = {
  "20261003233000_harden_provisioning_job_status_sync.sql": "22e64240149103edf0f0b7f00dd8e09c8e0a0f0e",
  "20261003234000_sync_instance_from_provisioning_job.sql": "dc99989134c1f250c2864d04aa5da6d663c19d60",
  "20261004120000_add_instance_status_transition.sql": "cb73fc82d331c57c30f1033b34b1e306b9fcfb9f",
  "20261004120500_preserve_manual_instance_status.sql": "28ad93d6bbf6f70be5fc509dd42bebc233a22cde",
  "20261004140000_restore_instance_status_transition.sql": "ab9f6f6a8fe1cae7ad2f35832e155a07667d4e22",
  "20261007090000_harden_implementation_write_path.sql": "f7f6dc176c5daa99d7355c0bd4b4ddd10df3045e",
};
const candidate = process.argv[2] ?? "supabase/migrations/20261220070500_add_services_provisioning_receipt_gate.sql";
const run = async (sql, args = []) => (await pg.query(sql, args)).rows;
const result = async (sql, args = []) => (await run(sql, args))[0]?.answer;
const role = async (dbRole, platformRole = "") => pg.exec(
  "reset role; set role " + dbRole + "; set lab.platform_role = '" + platformRole + "';",
);
const prepare = async (s, name, slug) => result(
  "select public.prepare_neroxa_implementation_from_subscription($1,$2,$3) as answer",
  [s.subscription_id, name, slug],
);
const newest = async (instance) => result(
  "select id as answer from public.neroxa_provisioning_jobs where system_instance_id=$1 order by created_at desc,id desc limit 1",
  [instance],
);
const transition = (jobId, status) => run(
  "select public.update_neroxa_provisioning_job_status($1,$2,null)", [jobId, status],
);
const state = (id) => result("select status as answer from public.neroxa_system_instances where id=$1", [id]);
const queue = (id) => result("select public.queue_neroxa_services_master_job($1) as answer", [id]);
const dispatch = (org, inst) => result("select public.get_neroxa_services_dispatch($1,$2) as answer", [org, inst]);
const confirm = (job, r, read) => result(
  "select public.confirm_neroxa_services_dispatch($1,$2::jsonb,$3::jsonb) as answer",
  [job, JSON.stringify(r), JSON.stringify(read)],
);
const release = (org, inst) => result("select public.get_neroxa_services_release($1,$2) as answer", [org, inst]);
const expectedReadback = (event) => ({
  organization_id: event.organization_id, instance_id: event.instance_id,
  event_id: event.event_id, revision: 1, status: "active", features: [...event.features].reverse(), segment: event.shop.segment,
  slug: event.shop.slug, owner_ready: true,
});
const expectedReceipt = (event, outcome = "applied") => ({
  event_id: event.event_id, instance_id: event.instance_id, revision: 1, outcome,
});
const denied = (f, pattern) => assert.rejects(f, pattern);
const records = [];
try {
  await pg.exec("create role authenticated; create role anon; create role service_role;");
  await pg.exec("create type public.neroxa_platform_role as enum ('SUPER_ADMIN','ADMIN','SUPPORT','FINANCE');"
    + " create type public.neroxa_instance_status as enum ('PROVISIONING','ACTIVE','SUSPENDED','ARCHIVED');"
    + " create type public.neroxa_provisioning_status as enum ('PENDING','RUNNING','COMPLETED','FAILED','CANCELLED');");
  await pg.exec("create function public.neroxa_has_platform_role(roles public.neroxa_platform_role[]) returns boolean language sql stable as"
    + " $$select coalesce(nullif(current_setting('lab.platform_role',true),'')::public.neroxa_platform_role=any(roles),false)$$;"
    + " create table public.neroxa_systems (id uuid primary key,active boolean not null);"
    + " create table public.neroxa_plans (id uuid primary key,system_id uuid,active boolean not null,commercial_model text,slug text);"
    + " create table public.neroxa_subscriptions (id uuid primary key,organization_id uuid not null,plan_id uuid not null references public.neroxa_plans(id),status text);"
    + " create table public.neroxa_system_instances (id uuid primary key default gen_random_uuid(),organization_id uuid not null,plan_id uuid not null references public.neroxa_plans(id),subscription_id uuid not null unique references public.neroxa_subscriptions(id),system_id uuid not null,name text,slug text unique,system_type text,status public.neroxa_instance_status not null,updated_at timestamptz not null default now());"
    + " create table public.neroxa_provisioning_jobs (id uuid primary key default gen_random_uuid(),organization_id uuid not null,system_instance_id uuid not null references public.neroxa_system_instances(id),action text,status public.neroxa_provisioning_status not null,payload jsonb,created_at timestamptz default now(),error_message text,started_at timestamptz,completed_at timestamptz);"
    + " grant select,insert,update on all tables in schema public to authenticated;");
  for (const [file, expected] of Object.entries(pin)) {
    const path = join(baseDir, basename(file));
    assert.equal(execFileSync("git", ["hash-object", path], { encoding: "utf8" }).trim(), expected);
    await pg.exec(await readFile(path, "utf8"));
  }
  await pg.exec(await readFile(candidate, "utf8"));
  assert.equal(await result("select count(*)::int as answer from public.neroxa_services_system_profiles"), 0);
  assert.equal(await result("select count(*)::int as answer from public.neroxa_services_provisioning_receipts"), 0);

  const segments = ["barber", "tattoo", "beauty", "auto", "legacy-food"];
  for (const segment of segments) {
    const id = randomUUID(), plan = randomUUID(), subscription_id = randomUUID(), organization_id = randomUUID();
    await run("insert into public.neroxa_systems values($1,true)", [id]);
    await run("insert into public.neroxa_plans values($1,$2,true,'SUBSCRIPTION',$3)", [plan, id, segment.toUpperCase()]);
    await run("insert into public.neroxa_subscriptions values($1,$2,$3,'ACTIVE')", [subscription_id, organization_id, plan]);
    if (segment !== "legacy-food") {
      await run("insert into public.neroxa_services_system_profiles values($1,$2,array['special','calendar'])", [id, segment]);
    }
    records.push({ id, plan, subscription_id, organization_id, segment });
  }
  for (const s of records) {
    await role("authenticated", "ADMIN");
    const syntheticName = "Unidade fictícia " + s.segment;
    s.inst = await prepare(s, syntheticName, "teste-" + s.segment);
    assert.equal(s.inst, await prepare(s, syntheticName, "teste-" + s.segment));
    s.job = await newest(s.inst);
    assert.equal(await state(s.inst), "PROVISIONING");
    if (s.segment === "legacy-food") {
      await transition(s.job, "RUNNING");
      await transition(s.job, "COMPLETED");
      assert.equal(await state(s.inst), "ACTIVE");
      await role("service_role");
      assert.deepEqual(await release(s.organization_id, s.inst), { ready: false, receipt_pending: false });
      continue;
    }
    await denied(() => run("select public.transition_neroxa_instance_status($1,'ACTIVE')", [s.inst]), /não confirmou/);
    const q = await queue(s.job);
    assert.equal(q.state, "awaiting_services");
    assert.deepEqual(await queue(s.job), q);
    await denied(() => transition(s.job, "COMPLETED"), /não confirmou/);
    await denied(() => confirm(s.job, {}, {}), /permission denied/);
    await denied(() => release(s.organization_id, s.inst), /permission denied/);
    const [label] = await run("select * from public.list_neroxa_services_master_jobs($1::uuid[])", [[s.job]]);
    assert.deepEqual(label, { job_id: s.job, segment: s.segment, event_pending: true, receipt_confirmed: false });
    await role("service_role");
    const work = await dispatch(s.organization_id, s.inst);
    assert.equal(work.event.shop.segment, s.segment);
    assert.deepEqual(work.event.features, ["calendar", "special"]);
    assert.deepEqual(await dispatch(s.organization_id, s.inst), work);
    assert.deepEqual(await release(s.organization_id, s.inst), { ready: false, receipt_pending: true });
    assert.equal(await dispatch(randomUUID(), s.inst), null);
    assert.deepEqual(await release(randomUUID(), s.inst), { ready: false, receipt_pending: false });
    const r = expectedReceipt(work.event), read = expectedReadback(work.event);
    await denied(() => confirm(s.job, { ...r, event_id: randomUUID() }, read), /diverge/);
    await denied(() => confirm(s.job, r, { ...read, organization_id: randomUUID() }), /diverge/);
    await denied(() => confirm(s.job, r, { ...read, owner_ready: false }), /diverge/);
    await denied(() => confirm(s.job, r, { ...read, revision: 2 }), /diverge/);
    await denied(() => confirm(s.job, r, { ...read, event_id: randomUUID() }), /diverge/);
    await denied(() => confirm(s.job, r, { ...read, status: "suspended" }), /diverge/);
    await denied(() => confirm(s.job, r, { ...read, slug: "outra-unidade" }), /diverge/);
    await denied(() => confirm(s.job, r, { ...read, segment: "outro" }), /diverge/);
    await denied(() => confirm(s.job, r, { ...read, features: ["calendar"] }), /diverge/);
    assert.deepEqual(await release(s.organization_id, s.inst), { ready: false, receipt_pending: true });
    if (s.segment === "barber") {
      await role("authenticated", "SUPPORT");
      const originalJob = s.job;
      await transition(originalJob, "FAILED");
      s.job = await result("select public.retry_neroxa_provisioning_job($1) as answer", [originalJob]);
      assert.notEqual(s.job, originalJob);
      await queue(s.job);
      await role("service_role");
      assert.deepEqual((await dispatch(s.organization_id, s.inst)).event, work.event, "same immutable business event on retry");
      await denied(() => confirm(originalJob, r, read), /não disponível/);
    }
    const acknowledged = await confirm(s.job, s.segment === "barber" ? { ...r, outcome: "duplicate" } : r, read);
    assert.equal(acknowledged.ready, true);
    assert.deepEqual(await confirm(s.job, { ...r, outcome: "duplicate" }, read), acknowledged);
    assert.deepEqual(await release(s.organization_id, s.inst), {
      ...acknowledged, receipt_pending: false, segment: s.segment,
    });
    assert.equal(await dispatch(s.organization_id, s.inst), null);
    await role("postgres");
    await run("update public.neroxa_subscriptions set status='PAUSED' where id=$1", [s.subscription_id]);
    await role("service_role");
    assert.deepEqual(await release(s.organization_id, s.inst), {ready: false, receipt_pending: false});
    await denied(() => confirm(s.job, r, read), /vigente/);
    await role("postgres");
    await run("update public.neroxa_subscriptions set status='ACTIVE' where id=$1", [s.subscription_id]);
    await role("authenticated", "ADMIN");
    assert.equal(await state(s.inst), "ACTIVE");
    await run("select public.transition_neroxa_instance_status($1,'SUSPENDED')", [s.inst]);
    await denied(() => run("select public.transition_neroxa_instance_status($1,'ACTIVE')", [s.inst]), /nova revisão/);
    await role("service_role");
    assert.deepEqual(await release(s.organization_id, s.inst), { ready: false, receipt_pending: false });
    await denied(() => confirm(s.job, r, read), /vigente/);
  }

  const barber = records[0];
  await role("authenticated", "FINANCE");
  await denied(() => queue(barber.job), /Sem permissão/);
  await role("anon");
  await denied(() => queue(barber.job), /permission denied/);
  await denied(() => dispatch(barber.organization_id, barber.inst), /permission denied/);
  await denied(() => release(barber.organization_id, barber.inst), /permission denied/);
  await role("postgres");
  assert.equal(await result("select count(*)::int as answer from public.neroxa_services_provisioning_receipts"), 4);

  console.log("PASS: 4 segmentos + Food legado; gate servidor, retry mesmo evento, titular requerido, limites de papel, leitura divergente e suspensão.");
} finally {
  await pg.close();
}
