-- Candidata: nenhuma variante Services é cadastrada ou ativada pela migração.
-- IDs comerciais são aprovados no ambiente de homologação; sem heurística por nome/slug.
begin;

create table public.neroxa_services_system_profiles (
  system_id uuid primary key references public.neroxa_systems(id) on delete restrict,
  segment text not null check (segment in ('barber','tattoo','beauty','auto')),
  features text[] not null check (
    cardinality(features) between 1 and 4
    and array_position(features, null) is null
    and 'calendar' = any(features)
    and features <@ array['calendar','special','finance','inventory']::text[]
    and (cardinality(features) =
      (('calendar' = any(features))::int + ('special' = any(features))::int
       + ('finance' = any(features))::int + ('inventory' = any(features))::int))
  )
);
-- Only backend migration/operators can configure profiles. No member permissions here.
alter table public.neroxa_services_system_profiles enable row level security;
revoke all on table public.neroxa_services_system_profiles from public, anon, authenticated, service_role;

create table public.neroxa_services_provisioning_receipts (
  instance_id uuid primary key references public.neroxa_system_instances(id) on delete restrict,
  organization_id uuid not null,
  system_id uuid not null references public.neroxa_services_system_profiles(system_id) on delete restrict,
  job_id uuid not null unique references public.neroxa_provisioning_jobs(id) on delete restrict,
  event_id uuid not null unique,
  revision integer not null check (revision = 1),
  event jsonb not null,
  observed_at timestamptz,
  outcome text check (outcome in ('applied', 'duplicate')),
  check ((observed_at is null) = (outcome is null))
);
alter table public.neroxa_services_provisioning_receipts enable row level security;
revoke all on table public.neroxa_services_provisioning_receipts from public, anon, authenticated, service_role;

-- Keep existing commercial rules: an active, correctly linked recurring subscription
-- and its active plan are still prerequisites. This helper does not write billing data.
create function public.neroxa_services_commercial_link_is_active(
  p_subscription_id uuid, p_organization_id uuid, p_plan_id uuid, p_system_id uuid
)
returns boolean language sql stable security definer
set search_path = pg_catalog, public, pg_temp as $$
  select exists (
    select 1 from public.neroxa_subscriptions s join public.neroxa_plans p on p.id = s.plan_id
    join public.neroxa_systems sys on sys.id = p.system_id and sys.active
    where s.id = p_subscription_id and s.organization_id = p_organization_id and s.plan_id = p_plan_id
      and s.status = 'ACTIVE' and p.active and p.system_id = p_system_id and p.commercial_model = 'SUBSCRIPTION'
  )
$$;
revoke all on function public.neroxa_services_commercial_link_is_active(uuid,uuid,uuid,uuid) from public, anon, authenticated, service_role;

create function public.guard_neroxa_services_master_instance()
returns trigger language plpgsql security definer
set search_path = pg_catalog, public, pg_temp as $$
declare v_managed boolean;
begin
  if tg_op = 'UPDATE' then
    if exists (select 1 from public.neroxa_services_system_profiles where system_id = old.system_id) then
      if new.system_id is distinct from old.system_id or
         new.organization_id is distinct from old.organization_id or
         new.id is distinct from old.id or new.slug is distinct from old.slug or
         new.system_type is distinct from old.system_type or
         new.subscription_id is distinct from old.subscription_id or
         new.plan_id is distinct from old.plan_id then
        raise exception 'Identificação da instância de Services é imutável';
      end if;
      if (old.status = 'SUSPENDED' and new.status not in ('SUSPENDED','ARCHIVED'))
         or (old.status = 'ARCHIVED' and new.status <> 'ARCHIVED') then
        raise exception 'Services exige uma nova revisão confirmada para reativação';
      end if;
    end if;
  end if;
  select exists (select 1 from public.neroxa_services_system_profiles where system_id = new.system_id) into v_managed;
  if new.status = 'ACTIVE' and v_managed
     and not exists (
       select 1 from public.neroxa_services_provisioning_receipts r
       join public.neroxa_provisioning_jobs j on j.id = r.job_id
       where r.instance_id = new.id and r.organization_id = new.organization_id and r.system_id = new.system_id
         and j.system_instance_id = new.id and j.organization_id = new.organization_id and j.status = 'COMPLETED'
         and r.observed_at is not null
         and public.neroxa_services_commercial_link_is_active(
           new.subscription_id,new.organization_id,new.plan_id,new.system_id)
         and j.id = (select j2.id from public.neroxa_provisioning_jobs j2
           where j2.system_instance_id = new.id order by j2.created_at desc, j2.id desc limit 1)
      ) then
    raise exception 'Services ainda não confirmou a implantação';
  end if;
  return new;
end $$;
revoke all on function public.guard_neroxa_services_master_instance() from public, anon, authenticated, service_role;

create trigger trg_guard_neroxa_services_master_instance before insert or update
on public.neroxa_system_instances for each row execute function public.guard_neroxa_services_master_instance();

create function public.guard_neroxa_services_master_job()
returns trigger language plpgsql security definer
set search_path = pg_catalog, public, pg_temp as $$
declare v_managed boolean;
begin
  if tg_op = 'UPDATE' then
    if exists (
       select 1 from public.neroxa_system_instances i
       join public.neroxa_services_system_profiles p on p.system_id = i.system_id
       where i.id = old.system_instance_id
    ) and (new.system_instance_id is distinct from old.system_instance_id or
           new.organization_id is distinct from old.organization_id or new.id is distinct from old.id) then
      raise exception 'Vínculo do job de Services é imutável';
    end if;
  end if;
  if new.status <> 'COMPLETED' or new.system_instance_id is null then return new; end if;
  select exists (
    select 1 from public.neroxa_system_instances i
    join public.neroxa_services_system_profiles p on p.system_id = i.system_id
    where i.id = new.system_instance_id
  ) into v_managed;
  if v_managed and not exists (
    select 1 from public.neroxa_services_provisioning_receipts r
    where r.job_id = new.id and r.instance_id = new.system_instance_id
      and r.organization_id = new.organization_id and r.observed_at is not null
  ) then
    raise exception 'Services ainda não confirmou a implantação';
  end if;
  return new;
end $$;
revoke all on function public.guard_neroxa_services_master_job() from public, anon, authenticated, service_role;

create trigger trg_guard_neroxa_services_master_job before insert or update
on public.neroxa_provisioning_jobs for each row execute function public.guard_neroxa_services_master_job();

create function public.list_neroxa_services_master_jobs(p_job_ids uuid[])
returns table (job_id uuid, segment text, event_pending boolean, receipt_confirmed boolean)
language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  if not public.neroxa_has_platform_role(array['SUPER_ADMIN','ADMIN','SUPPORT','FINANCE']::public.neroxa_platform_role[]) then
    return;
  end if;
  if coalesce(cardinality(p_job_ids),0) > 250 then
    raise exception 'Selecione até 250 jobs por consulta';
  end if;
  return query
    select j.id, sp.segment,
      r.event_id is not null and r.observed_at is null and j.status = 'RUNNING',
      r.observed_at is not null and j.status = 'COMPLETED'
    from public.neroxa_provisioning_jobs j
    join public.neroxa_system_instances i on i.id = j.system_instance_id and i.organization_id = j.organization_id
    join public.neroxa_services_system_profiles sp on sp.system_id = i.system_id
    left join public.neroxa_services_provisioning_receipts r on r.job_id = j.id
    where j.id = any(p_job_ids);
end $$;
revoke all on function public.list_neroxa_services_master_jobs(uuid[]) from public, anon;
grant execute on function public.list_neroxa_services_master_jobs(uuid[]) to authenticated;

-- Staff may enqueue/retry. They never supply a receipt, outcome, tenant, or feature grant.
create function public.queue_neroxa_services_master_job(p_job_id uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare j public.neroxa_provisioning_jobs%rowtype;
        i public.neroxa_system_instances%rowtype;
        p public.neroxa_services_system_profiles%rowtype;
        r public.neroxa_services_provisioning_receipts%rowtype;
        v_event_id uuid;
        v_now timestamptz := statement_timestamp();
begin
  if not public.neroxa_has_platform_role(array['SUPER_ADMIN','ADMIN','SUPPORT']::public.neroxa_platform_role[]) then
    raise exception 'Sem permissão para iniciar a implantação';
  end if;
  select * into j from public.neroxa_provisioning_jobs where id = p_job_id for update;
  if not found or j.action <> 'PROVISION_INSTANCE' or j.status not in ('PENDING','RUNNING') then
    raise exception 'Job não disponível para provisionar Services';
  end if;
  select * into i from public.neroxa_system_instances where id = j.system_instance_id for update;
  if not found or i.status <> 'PROVISIONING' or i.organization_id <> j.organization_id
      or not public.neroxa_services_commercial_link_is_active(i.subscription_id,i.organization_id,i.plan_id,i.system_id)
      or j.id is distinct from (select j2.id from public.neroxa_provisioning_jobs j2
         where j2.system_instance_id = i.id order by j2.created_at desc, j2.id desc limit 1) then
    raise exception 'Job não corresponde à implantação vigente';
  end if;
  select * into p from public.neroxa_services_system_profiles where system_id = i.system_id;
  if not found then raise exception 'Sistema não habilitado para Services'; end if;
  if i.slug is null or i.slug !~ '^[a-z0-9][a-z0-9-]{1,60}$'
     or i.name is null or char_length(btrim(i.name)) not between 2 and 100 or i.name ~ '[[:cntrl:]]' then
    raise exception 'Nome ou endereço do Services inválido';
  end if;

  select * into r from public.neroxa_services_provisioning_receipts where instance_id = i.id;
  if found then
    if r.observed_at is not null or r.organization_id <> j.organization_id or r.system_id <> i.system_id then
      raise exception 'A instância já possui revisão confirmada ou vínculo divergente';
    end if;
    if r.job_id <> j.id then
      update public.neroxa_services_provisioning_receipts set job_id = j.id where instance_id = i.id;
    end if;
  else
    v_event_id := gen_random_uuid();
    insert into public.neroxa_services_provisioning_receipts
      (instance_id, organization_id, system_id, job_id, event_id, revision, event)
    values (
      i.id, i.organization_id, i.system_id, j.id, v_event_id, 1,
      jsonb_build_object(
        'type','services.provision.v1','event_id',v_event_id,'organization_id',i.organization_id,
        'instance_id',i.id,'revision',1,'status','active',
        'features', (select jsonb_agg(f order by f) from unnest(p.features) as features(f)),
        'shop',jsonb_build_object('name',btrim(i.name),'slug',i.slug,'segment',p.segment)
      )
    );
  end if;

  update public.neroxa_provisioning_jobs set status = 'RUNNING', error_message = null,
    started_at = coalesce(started_at, v_now) where id = j.id and status = 'PENDING';
  return jsonb_build_object('job_id', j.id, 'state', 'awaiting_services');
end $$;
revoke all on function public.queue_neroxa_services_master_job(uuid) from public, anon;
grant execute on function public.queue_neroxa_services_master_job(uuid) to authenticated;

-- Dispatcher: read only a pending outbox event with the exact opaque org and instance IDs.
create function public.get_neroxa_services_dispatch(p_organization_id uuid, p_instance_id uuid)
returns jsonb language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select jsonb_build_object('job_id',j.id,'event',r.event)
  from public.neroxa_services_provisioning_receipts r
  join public.neroxa_provisioning_jobs j on j.id = r.job_id and j.organization_id = r.organization_id
    and j.system_instance_id = r.instance_id
  join public.neroxa_system_instances i on i.id = r.instance_id and i.organization_id = r.organization_id
    and i.system_id = r.system_id
  where r.organization_id = p_organization_id and r.instance_id = p_instance_id
    and r.observed_at is null and j.status = 'RUNNING' and i.status = 'PROVISIONING'
    and public.neroxa_services_commercial_link_is_active(i.subscription_id,i.organization_id,i.plan_id,i.system_id)
    and j.id = (select j2.id from public.neroxa_provisioning_jobs j2
      where j2.system_instance_id = i.id order by j2.created_at desc, j2.id desc limit 1)
$$;
revoke all on function public.get_neroxa_services_dispatch(uuid,uuid) from public, anon, authenticated;
grant execute on function public.get_neroxa_services_dispatch(uuid,uuid) to service_role;

-- Defense in depth: only the trusted server verifies transport and obtains a live read,
-- then gives this RPC the results; this database routine cross-checks both against intent.
create function public.confirm_neroxa_services_dispatch(p_job_id uuid, p_receipt jsonb, p_readback jsonb)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare j public.neroxa_provisioning_jobs%rowtype;
        i public.neroxa_system_instances%rowtype;
        r public.neroxa_services_provisioning_receipts%rowtype;
        v_now timestamptz := statement_timestamp();
        v_normalized_features jsonb;
begin
  if jsonb_typeof(p_receipt) is distinct from 'object'
     or jsonb_typeof(p_readback) is distinct from 'object'
     or jsonb_typeof(p_readback->'features') is distinct from 'array' then
    raise exception 'Recibo ou consulta do Services inválido';
  end if;
  select * into j from public.neroxa_provisioning_jobs where id = p_job_id for update;
  if not found or j.status not in ('RUNNING','COMPLETED') or j.action <> 'PROVISION_INSTANCE' then
    raise exception 'Job não disponível para confirmar Services';
  end if;
  select * into i from public.neroxa_system_instances where id = j.system_instance_id for update;
  if not found or i.organization_id <> j.organization_id or i.status not in ('PROVISIONING','ACTIVE')
      or not public.neroxa_services_commercial_link_is_active(i.subscription_id,i.organization_id,i.plan_id,i.system_id)
      or j.id is distinct from (select j2.id from public.neroxa_provisioning_jobs j2
         where j2.system_instance_id = i.id order by j2.created_at desc, j2.id desc limit 1) then
    raise exception 'Job não corresponde à implantação vigente';
  end if;
  select * into r from public.neroxa_services_provisioning_receipts where instance_id = i.id and job_id = j.id;
  select jsonb_agg(v order by v) into v_normalized_features from jsonb_array_elements(p_readback->'features') as features(v);
  if r.event_id is null or r.system_id <> i.system_id or r.organization_id <> i.organization_id
     or p_receipt->>'event_id' is distinct from r.event_id::text
     or p_receipt->>'instance_id' is distinct from i.id::text
     or p_receipt->'revision' is distinct from to_jsonb(r.revision)
     or not coalesce((p_receipt->>'outcome') in ('applied','duplicate'), false)
     or p_readback->>'organization_id' is distinct from i.organization_id::text
     or p_readback->>'instance_id' is distinct from i.id::text
     or p_readback->>'event_id' is distinct from r.event_id::text
     or p_readback->'revision' is distinct from to_jsonb(r.revision)
     or p_readback->>'status' is distinct from 'active'
     or p_readback->'owner_ready' is distinct from 'true'::jsonb
     or p_readback->>'slug' is distinct from i.slug
     or p_readback->>'segment' is distinct from r.event->'shop'->>'segment'
     or v_normalized_features is distinct from r.event->'features' then
    raise exception 'Recibo ou consulta do Services diverge da implantação';
  end if;

  if r.observed_at is null then
    if j.status <> 'RUNNING' or i.status <> 'PROVISIONING' then
      raise exception 'Implantação não está aguardando a confirmação de Services';
    end if;
    update public.neroxa_services_provisioning_receipts
       set observed_at = v_now, outcome = p_receipt->>'outcome' where instance_id = i.id;
    update public.neroxa_provisioning_jobs
       set status = 'COMPLETED', completed_at = coalesce(completed_at, v_now), error_message = null where id = j.id;
    -- Explicit write is safe even when the original job trigger already set ACTIVE.
    update public.neroxa_system_instances set status = 'ACTIVE', updated_at = v_now
      where id = i.id and status = 'PROVISIONING';
  elsif j.status <> 'COMPLETED' or i.status <> 'ACTIVE' then
    raise exception 'A confirmação histórica não reflete a instância vigente';
  end if;
  return jsonb_build_object('ready',true,'organization_id',i.organization_id,'instance_id',i.id,
    'event_id',r.event_id,'revision',r.revision);
end $$;
revoke all on function public.confirm_neroxa_services_dispatch(uuid,jsonb,jsonb) from public, anon, authenticated;
grant execute on function public.confirm_neroxa_services_dispatch(uuid,jsonb,jsonb) to service_role;

-- Portal authority passes exact IDs. This is a provisioning gate, NOT a user permission.
create function public.get_neroxa_services_release(p_organization_id uuid, p_instance_id uuid)
returns jsonb language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select coalesce((
    select case when i.status = 'ACTIVE' and j.status = 'COMPLETED' and r.observed_at is not null
      then jsonb_build_object('ready',true,'receipt_pending',false,'organization_id',r.organization_id,
        'instance_id',r.instance_id,'event_id',r.event_id,'revision',r.revision,'segment',r.event->'shop'->>'segment')
      else jsonb_build_object('ready',false,'receipt_pending',i.status='PROVISIONING' and r.observed_at is null
        and j.status='RUNNING') end
    from public.neroxa_system_instances i
    join public.neroxa_services_provisioning_receipts r on r.instance_id=i.id
      and r.organization_id=i.organization_id and r.system_id=i.system_id
    join public.neroxa_provisioning_jobs j on j.id=r.job_id and j.organization_id=i.organization_id
      and j.system_instance_id=i.id
    where i.id=p_instance_id and i.organization_id=p_organization_id
      and public.neroxa_services_commercial_link_is_active(i.subscription_id,i.organization_id,i.plan_id,i.system_id)
      and j.id = (select j2.id from public.neroxa_provisioning_jobs j2
        where j2.system_instance_id = i.id order by j2.created_at desc, j2.id desc limit 1)
  ), jsonb_build_object('ready',false,'receipt_pending',false))
$$;
revoke all on function public.get_neroxa_services_release(uuid,uuid) from public, anon, authenticated;
grant execute on function public.get_neroxa_services_release(uuid,uuid) to service_role;

commit;
