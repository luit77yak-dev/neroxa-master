-- Review-only: preserve signature and ACL, require exact current function body.
BEGIN;
DO $gate$ BEGIN
 IF pg_get_functiondef('public.prepare_neroxa_implementation_from_subscription(uuid,text,text)'::regprocedure) IS DISTINCT FROM $baseline$CREATE OR REPLACE FUNCTION public.prepare_neroxa_implementation_from_subscription(p_subscription_id uuid, p_name text, p_slug text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_subscription public.neroxa_subscriptions%rowtype;
  v_plan public.neroxa_plans%rowtype;
  v_instance public.neroxa_system_instances%rowtype;
  v_job public.neroxa_provisioning_jobs%rowtype;
  v_instance_id uuid;
begin
  if not public.neroxa_has_platform_role(array[
    'SUPER_ADMIN'::public.neroxa_platform_role,
    'ADMIN'::public.neroxa_platform_role,
    'SUPPORT'::public.neroxa_platform_role
  ]) then raise exception 'Sem permissão para preparar a implantação'; end if;

  if nullif(trim(p_name),'') is null or nullif(trim(p_slug),'') is null then
    raise exception 'Nome e slug da instância são obrigatórios';
  end if;

  select * into v_subscription from public.neroxa_subscriptions
  where id=p_subscription_id for update;
  if not found then raise exception 'Assinatura não encontrada'; end if;
  if v_subscription.status <> 'ACTIVE' then
    raise exception 'Somente assinaturas ativas podem iniciar uma implantação';
  end if;

  select * into v_plan from public.neroxa_plans where id=v_subscription.plan_id;
  if not found then raise exception 'Plano da assinatura não encontrado'; end if;
  if not v_plan.active then raise exception 'O plano da assinatura está inativo'; end if;
  if v_plan.commercial_model <> 'SUBSCRIPTION' then
    raise exception 'Somente assinaturas recorrentes podem iniciar este fluxo de implantação';
  end if;
  if v_plan.system_id is null then raise exception 'O plano não possui um sistema-base configurado'; end if;

  select * into v_instance from public.neroxa_system_instances
  where subscription_id=p_subscription_id limit 1;

  if found then
    if v_instance.status='ARCHIVED' then
      raise exception 'A implantação existente está arquivada e não pode ser reutilizada';
    end if;
    if v_instance.status='ACTIVE' then return v_instance.id; end if;
    if v_instance.status='SUSPENDED' then
      raise exception 'A implantação existente está suspensa e precisa ser reativada antes de uma nova preparação';
    end if;

    select * into v_job from public.neroxa_provisioning_jobs
    where system_instance_id=v_instance.id
    order by created_at desc,id desc limit 1;

    if found and v_job.status in ('PENDING','RUNNING') then return v_instance.id; end if;

    perform set_config('neroxa.implementation_write_path','official',true);

    insert into public.neroxa_provisioning_jobs
      (organization_id,system_instance_id,action,status,payload)
    values
      (v_subscription.organization_id,v_instance.id,'PROVISION_INSTANCE','PENDING',
       jsonb_build_object(
         'subscription_id',p_subscription_id,
         'plan_id',v_subscription.plan_id,
         'system_id',v_plan.system_id,
         'instance_id',v_instance.id,
         'retry',true
       ));

    return v_instance.id;
  end if;

  perform set_config('neroxa.implementation_write_path','official',true);

  insert into public.neroxa_system_instances
    (organization_id,plan_id,subscription_id,system_id,name,slug,system_type,status)
  values
    (v_subscription.organization_id,v_subscription.plan_id,p_subscription_id,
     v_plan.system_id,trim(p_name),lower(trim(p_slug)),
     coalesce(v_plan.slug,'CUSTOM'),'PROVISIONING')
  returning id into v_instance_id;

  insert into public.neroxa_provisioning_jobs
    (organization_id,system_instance_id,action,status,payload)
  values
    (v_subscription.organization_id,v_instance_id,'PROVISION_INSTANCE','PENDING',
     jsonb_build_object(
       'subscription_id',p_subscription_id,
       'plan_id',v_subscription.plan_id,
       'system_id',v_plan.system_id,
       'instance_id',v_instance_id,
       'retry',false
     ));

  return v_instance_id;
end;
$function$
$baseline$ THEN RAISE EXCEPTION 'Provisioning baseline mismatch'; END IF;
END $gate$;
CREATE OR REPLACE FUNCTION public.prepare_neroxa_implementation_from_subscription(p_subscription_id uuid, p_name text, p_slug text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_subscription public.neroxa_subscriptions%rowtype;
  v_plan public.neroxa_plans%rowtype;
  v_system public.neroxa_systems%rowtype;
  v_instance public.neroxa_system_instances%rowtype;
  v_job public.neroxa_provisioning_jobs%rowtype;
  v_instance_id uuid;
begin
  if not public.neroxa_has_platform_role(array[
    'SUPER_ADMIN'::public.neroxa_platform_role,
    'ADMIN'::public.neroxa_platform_role,
    'SUPPORT'::public.neroxa_platform_role
  ]) then raise exception 'Sem permissão para preparar a implantação'; end if;

  if nullif(trim(p_name),'') is null or length(trim(p_name))>300 or nullif(trim(p_slug),'') is null or length(trim(p_slug))>100 or lower(trim(p_slug)) !~ '^[a-z0-9]+(-[a-z0-9]+)*
    raise exception 'Nome e slug da instância são obrigatórios';
  end if;

  select * into v_subscription from public.neroxa_subscriptions
  where id=p_subscription_id for update;
  if not found then raise exception 'Assinatura não encontrada'; end if;
  if v_subscription.status <> 'ACTIVE' then
    raise exception 'Somente assinaturas ativas podem iniciar uma implantação';
  end if;

  select * into v_plan from public.neroxa_plans where id=v_subscription.plan_id for share;
  if not found then raise exception 'Plano da assinatura não encontrado'; end if;
  if not v_plan.active then raise exception 'O plano da assinatura está inativo'; end if;
  if v_plan.commercial_model <> 'SUBSCRIPTION' then
    raise exception 'Somente assinaturas recorrentes podem iniciar este fluxo de implantação';
  end if;
  if v_plan.system_id is null then raise exception 'O plano não possui um sistema-base configurado'; end if;
  select * into v_system from public.neroxa_systems where id=v_plan.system_id and active for share;
  if not found then raise exception 'Sistema-base indisponível'; end if;

  select * into v_instance from public.neroxa_system_instances
  where subscription_id=p_subscription_id limit 1;

  if found then
    if v_instance.organization_id is distinct from v_subscription.organization_id or v_instance.plan_id is distinct from v_plan.id or v_instance.system_id is distinct from v_system.id or v_instance.system_type is distinct from v_system.system_type then raise exception 'Instância existente divergente; revisão necessária'; end if;
    if v_instance.status='ARCHIVED' then
      raise exception 'A implantação existente está arquivada e não pode ser reutilizada';
    end if;
    if v_instance.status='ACTIVE' then return v_instance.id; end if;
    if v_instance.status='SUSPENDED' then
      raise exception 'A implantação existente está suspensa e precisa ser reativada antes de uma nova preparação';
    end if;

    select * into v_job from public.neroxa_provisioning_jobs
    where system_instance_id=v_instance.id
    order by created_at desc,id desc limit 1;

    if found and v_job.status in ('PENDING','RUNNING') then return v_instance.id; end if;

    perform set_config('neroxa.implementation_write_path','official',true);

    insert into public.neroxa_provisioning_jobs
      (organization_id,system_instance_id,action,status,payload)
    values
      (v_subscription.organization_id,v_instance.id,'PROVISION_INSTANCE','PENDING',
       jsonb_build_object(
         'subscription_id',p_subscription_id,
         'plan_id',v_subscription.plan_id,
         'system_id',v_plan.system_id,
         'instance_id',v_instance.id,
         'retry',true
       ));

    return v_instance.id;
  end if;

  perform set_config('neroxa.implementation_write_path','official',true);

  insert into public.neroxa_system_instances
    (organization_id,plan_id,subscription_id,system_id,name,slug,system_type,status)
  values
    (v_subscription.organization_id,v_subscription.plan_id,p_subscription_id,
     v_plan.system_id,trim(p_name),lower(trim(p_slug)),
     v_system.system_type,'PROVISIONING')
  returning id into v_instance_id;

  insert into public.neroxa_provisioning_jobs
    (organization_id,system_instance_id,action,status,payload)
  values
    (v_subscription.organization_id,v_instance_id,'PROVISION_INSTANCE','PENDING',
     jsonb_build_object(
       'subscription_id',p_subscription_id,
       'plan_id',v_subscription.plan_id,
       'system_id',v_plan.system_id,
       'instance_id',v_instance_id,
       'retry',false
     ));

  return v_instance_id;
end;
$function$
 then
    raise exception 'Nome e slug da instância são obrigatórios';
  end if;

  select * into v_subscription from public.neroxa_subscriptions
  where id=p_subscription_id for update;
  if not found then raise exception 'Assinatura não encontrada'; end if;
  if v_subscription.status <> 'ACTIVE' then
    raise exception 'Somente assinaturas ativas podem iniciar uma implantação';
  end if;

  select * into v_plan from public.neroxa_plans where id=v_subscription.plan_id for share;
  if not found then raise exception 'Plano da assinatura não encontrado'; end if;
  if not v_plan.active then raise exception 'O plano da assinatura está inativo'; end if;
  if v_plan.commercial_model <> 'SUBSCRIPTION' then
    raise exception 'Somente assinaturas recorrentes podem iniciar este fluxo de implantação';
  end if;
  if v_plan.system_id is null then raise exception 'O plano não possui um sistema-base configurado'; end if;
  select * into v_system from public.neroxa_systems where id=v_plan.system_id and active for share;
  if not found then raise exception 'Sistema-base indisponível'; end if;

  select * into v_instance from public.neroxa_system_instances
  where subscription_id=p_subscription_id limit 1;

  if found then
    if v_instance.organization_id is distinct from v_subscription.organization_id or v_instance.plan_id is distinct from v_plan.id or v_instance.system_id is distinct from v_system.id or v_instance.system_type is distinct from v_system.system_type then raise exception 'Instância existente divergente; revisão necessária'; end if;
    if v_instance.status='ARCHIVED' then
      raise exception 'A implantação existente está arquivada e não pode ser reutilizada';
    end if;
    if v_instance.status='ACTIVE' then return v_instance.id; end if;
    if v_instance.status='SUSPENDED' then
      raise exception 'A implantação existente está suspensa e precisa ser reativada antes de uma nova preparação';
    end if;

    select * into v_job from public.neroxa_provisioning_jobs
    where system_instance_id=v_instance.id
    order by created_at desc,id desc limit 1;

    if found and v_job.status in ('PENDING','RUNNING') then return v_instance.id; end if;

    perform set_config('neroxa.implementation_write_path','official',true);

    insert into public.neroxa_provisioning_jobs
      (organization_id,system_instance_id,action,status,payload)
    values
      (v_subscription.organization_id,v_instance.id,'PROVISION_INSTANCE','PENDING',
       jsonb_build_object(
         'subscription_id',p_subscription_id,
         'plan_id',v_subscription.plan_id,
         'system_id',v_plan.system_id,
         'instance_id',v_instance.id,
         'retry',true
       ));

    return v_instance.id;
  end if;

  perform set_config('neroxa.implementation_write_path','official',true);

  insert into public.neroxa_system_instances
    (organization_id,plan_id,subscription_id,system_id,name,slug,system_type,status)
  values
    (v_subscription.organization_id,v_subscription.plan_id,p_subscription_id,
     v_plan.system_id,trim(p_name),lower(trim(p_slug)),
     v_system.system_type,'PROVISIONING')
  returning id into v_instance_id;

  insert into public.neroxa_provisioning_jobs
    (organization_id,system_instance_id,action,status,payload)
  values
    (v_subscription.organization_id,v_instance_id,'PROVISION_INSTANCE','PENDING',
     jsonb_build_object(
       'subscription_id',p_subscription_id,
       'plan_id',v_subscription.plan_id,
       'system_id',v_plan.system_id,
       'instance_id',v_instance_id,
       'retry',false
     ));

  return v_instance_id;
end;
$function$;
COMMIT;
