// Isolated reference fixture for reviewers. Never imported by Master or Portal runtime.
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { readFile } from "node:fs/promises";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { execFileSync } from "node:child_process";
const pin = {
  "20261003233000_harden_provisioning_job_status_sync.sql": "22e64240149103edf0f0b7f00dd8e09c8e0a0f0e",
  "20261003234000_sync_instance_from_provisioning_job.sql": "dc99989134c1f250c2864d04aa5da6d663c19d60",
  "20261004120000_add_instance_status_transition.sql": "cb73fc82d331c57c30f1033b34b1e306b9fcfb9f",
  "20261004120500_preserve_manual_instance_status.sql": "28ad93d6bbf6f70be5fc509dd42bebc233a22cde",
  "20261004140000_restore_instance_status_transition.sql": "ab9f6f6a8fe1cae7ad2f35832e155a07667d4e22",
  "20261007090000_harden_implementation_write_path.sql": "f7f6dc176c5daa99d7355c0bd4b4ddd10df3045e",
};

const repository = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
const migration = "supabase/migrations/20261220070500_add_services_provisioning_receipt_gate.sql";

export async function startMasterServicesFixture({
  engineImport = process.env.NEROXA_TEST_PGLITE,
  baseDir = process.env.NEROXA_TEST_MASTER_BASE ?? resolve(repository, "supabase/migrations"),
  candidate = resolve(repository, migration),
} = {}) {
  const { PGlite } = engineImport ? await import(engineImport) : await import("@electric-sql/pglite");
  const pg = new PGlite();
  const run = async (sql, args = []) => (await pg.query(sql, args)).rows;
  const result = async (sql, args = []) => (await run(sql, args))[0]?.answer;
  const role = async (dbRole, platformRole = "") => {
    const roles = ["postgres", "authenticated", "service_role", "anon"];
    const platform = ["", "SUPER_ADMIN", "ADMIN", "SUPPORT", "FINANCE"];
    if (!roles.includes(dbRole) || !platform.includes(platformRole)) throw new Error("Apenas papéis fictícios.");
    await pg.exec("reset role; set role " + dbRole + "; set lab.platform_role = '" + platformRole + "';");
  };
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
    const path = join(baseDir, file);
    assert.equal(execFileSync("git", ["hash-object", path], { encoding: "utf8" }).trim(), expected);
    await pg.exec(await readFile(path, "utf8"));
  }
  await pg.exec(await readFile(candidate, "utf8"));

  } catch (cause) {
    await pg.close();
    throw cause;
  }

  return {
    pg, run, result, role,
    async makeUnit(segment, {features=["calendar","special"], status="ACTIVE"}={}) {
      // Always insert a dedicated fictional plan, subscription and organization.
      await role("postgres");
      const system_id = randomUUID(), plan = randomUUID(), subscription_id = randomUUID(), organization_id = randomUUID();
      await run("insert into public.neroxa_systems values($1,true)", [system_id]);
      await run("insert into public.neroxa_plans values($1,$2,true,'SUBSCRIPTION',$3)", [plan, system_id, segment.toUpperCase()]);
      await run("insert into public.neroxa_subscriptions values($1,$2,$3,$4)", [subscription_id, organization_id, plan, status]);
      if (segment !== "legacy-food") {
        await run("insert into public.neroxa_services_system_profiles values($1,$2,$3::text[])", [system_id, segment, features]);
      }
      await role("authenticated","ADMIN");
      const inst = await result("select public.prepare_neroxa_implementation_from_subscription($1,$2,$3) as answer",
        [subscription_id, "Unidade fictícia " + segment, "qa-" + segment + "-" + system_id.slice(0,8)]);
      const job = await result("select id as answer from public.neroxa_provisioning_jobs where system_instance_id=$1 order by created_at desc,id desc limit 1", [inst]);
      return { system_id, plan, subscription_id, organization_id, instance_id: inst, job_id: job, segment };
    },
    async queue(job_id) {
      await role("authenticated","ADMIN");
      return result("select public.queue_neroxa_services_master_job($1) as answer", [job_id]);
    },
    async getDispatch({organization_id, instance_id}) {
      await role("service_role");
      return result("select public.get_neroxa_services_dispatch($1,$2) as answer", [organization_id, instance_id]);
    },
    async confirmDispatch(job_id, receipt, readback) {
      await role("service_role");
      return result("select public.confirm_neroxa_services_dispatch($1,$2::jsonb,$3::jsonb) as answer",
        [job_id, JSON.stringify(receipt), JSON.stringify(readback)]);
    },
    async getRelease({organization_id, instance_id}) {
      await role("service_role");
      return result("select public.get_neroxa_services_release($1,$2) as answer", [organization_id, instance_id]);
    },
    async close() { await pg.close(); },
  };
}
