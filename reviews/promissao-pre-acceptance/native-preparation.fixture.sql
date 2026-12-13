-- Disposable fixture of relevant native tables and captured official guards.
-- No execution against the project. Structural readiness intentionally false.
CREATE SCHEMA private;
CREATE TYPE public.neroxa_instance_status AS ENUM('PROVISIONING','ACTIVE','SUSPENDED','ARCHIVED');
CREATE TYPE public.neroxa_provisioning_status AS ENUM('PENDING','RUNNING','COMPLETED','FAILED','CANCELLED');
CREATE TABLE public.neroxa_system_instances(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),organization_id uuid NOT NULL,
 plan_id uuid REFERENCES public.neroxa_plans(id),system_id uuid REFERENCES public.neroxa_systems(id) ON DELETE RESTRICT,
 subscription_id uuid REFERENCES public.neroxa_subscriptions(id) ON DELETE RESTRICT,
 name text NOT NULL,slug text UNIQUE NOT NULL,system_type text NOT NULL,
 status public.neroxa_instance_status NOT NULL DEFAULT 'PROVISIONING',
 created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.neroxa_provisioning_jobs(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),organization_id uuid NOT NULL,
 system_instance_id uuid REFERENCES public.neroxa_system_instances(id) ON DELETE CASCADE,
 action text NOT NULL,status public.neroxa_provisioning_status NOT NULL DEFAULT 'PENDING',
 payload jsonb NOT NULL DEFAULT '{}',error_message text,started_at timestamptz,completed_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.neroxa_system_domains ADD COLUMN system_instance_id uuid REFERENCES public.neroxa_system_instances(id) ON DELETE CASCADE;
CREATE TABLE public.neroxa_instance_members(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),instance_id uuid NOT NULL REFERENCES public.neroxa_system_instances(id) ON DELETE CASCADE,
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,role text NOT NULL,active boolean NOT NULL DEFAULT true,UNIQUE(instance_id,user_id)
);
CREATE FUNCTION private.neroxa_food_structural_ready_v1(uuid) RETURNS boolean LANGUAGE sql STABLE AS 'SELECT false';
CREATE OR REPLACE FUNCTION public.guard_neroxa_implementation_write_path()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if current_setting('neroxa.implementation_write_path', true) is distinct from 'official' then
    raise exception 'Escrita de implantação deve ocorrer exclusivamente pelo fluxo oficial';
  end if;
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION private.neroxa_food_guard_instance_activation_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF TG_OP='DELETE' THEN
   IF OLD.system_type='FOOD' AND (OLD.subscription_id IS NOT NULL OR OLD.system_id IS NOT NULL
       OR EXISTS(SELECT 1 FROM public.neroxa_provisioning_jobs j WHERE j.system_instance_id=OLD.id)
       OR EXISTS(SELECT 1 FROM public.neroxa_system_domains d WHERE d.system_instance_id=OLD.id)) THEN
     RAISE EXCEPTION 'Food linked instance and history cannot be deleted' USING ERRCODE='42501';
   END IF;
   RETURN OLD;
 END IF;
 IF TG_OP='UPDATE' THEN
   IF (OLD.system_type='FOOD' OR NEW.system_type='FOOD') AND
     (OLD.id IS DISTINCT FROM NEW.id OR OLD.system_type IS DISTINCT FROM NEW.system_type OR OLD.subscription_id IS DISTINCT FROM NEW.subscription_id
      OR OLD.plan_id IS DISTINCT FROM NEW.plan_id OR OLD.system_id IS DISTINCT FROM NEW.system_id OR OLD.organization_id IS DISTINCT FROM NEW.organization_id)
   THEN RAISE EXCEPTION 'Food identity and subscription assignment immutable' USING ERRCODE='42501'; END IF;
   IF OLD.system_type='FOOD' AND OLD.status='ARCHIVED' AND NEW.status IS DISTINCT FROM OLD.status THEN
     RAISE EXCEPTION 'Archived Food cannot change state' USING ERRCODE='42501';
   END IF;
 END IF;
 IF NEW.system_type='FOOD' AND NEW.status='ACTIVE' THEN
   IF TG_OP='INSERT' THEN RAISE EXCEPTION 'Food must provision before activation' USING ERRCODE='42501'; END IF;
   IF OLD.status='ARCHIVED' THEN RAISE EXCEPTION 'Archived Food cannot reactivate' USING ERRCODE='42501'; END IF;
   IF OLD.status IS DISTINCT FROM NEW.status OR OLD.subscription_id IS DISTINCT FROM NEW.subscription_id
      OR OLD.plan_id IS DISTINCT FROM NEW.plan_id OR OLD.system_id IS DISTINCT FROM NEW.system_id
      OR OLD.system_type IS DISTINCT FROM NEW.system_type THEN
     -- Instance is already locked by the writer; fail fast against the inverse subscription->instance path.
     PERFORM 1 FROM public.neroxa_subscriptions s WHERE s.id=NEW.subscription_id AND s.organization_id=NEW.organization_id AND s.plan_id=NEW.plan_id AND s.status='ACTIVE' FOR SHARE NOWAIT;
     IF NOT FOUND THEN RAISE EXCEPTION 'Food requires active subscription' USING ERRCODE='42501'; END IF;
     IF (SELECT j.status::text FROM public.neroxa_provisioning_jobs j WHERE j.system_instance_id=NEW.id ORDER BY j.created_at DESC,j.id DESC LIMIT 1) IS DISTINCT FROM 'COMPLETED'
        OR NOT private.neroxa_food_structural_ready_v1(NEW.id)
        OR OLD.subscription_id IS DISTINCT FROM NEW.subscription_id OR OLD.plan_id IS DISTINCT FROM NEW.plan_id
        OR OLD.system_id IS DISTINCT FROM NEW.system_id OR OLD.system_type IS DISTINCT FROM NEW.system_type
     THEN RAISE EXCEPTION 'Food activation requires completed provisioning and structural readiness' USING ERRCODE='42501'; END IF;
   END IF;
 END IF;
 RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION private.neroxa_food_guard_job_completion_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE i public.neroxa_system_instances%ROWTYPE; old_food boolean:=false; new_food boolean:=false; latest public.neroxa_provisioning_jobs%ROWTYPE;
BEGIN
 IF TG_OP IN ('UPDATE','DELETE') THEN
   SELECT coalesce(system_type='FOOD',false) INTO old_food FROM public.neroxa_system_instances WHERE id=OLD.system_instance_id;
 END IF;
 IF TG_OP IN ('INSERT','UPDATE') THEN
   SELECT coalesce(system_type='FOOD',false) INTO new_food FROM public.neroxa_system_instances WHERE id=NEW.system_instance_id;
 END IF;
 IF NOT coalesce(old_food,false) AND NOT coalesce(new_food,false) THEN
   IF TG_OP='DELETE' THEN RETURN OLD; END IF;
   RETURN NEW;
 END IF;
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Food provisioning history cannot be deleted' USING ERRCODE='42501'; END IF;
 IF TG_OP='UPDATE' AND (OLD.id IS DISTINCT FROM NEW.id OR OLD.organization_id IS DISTINCT FROM NEW.organization_id
   OR OLD.system_instance_id IS DISTINCT FROM NEW.system_instance_id OR OLD.created_at IS DISTINCT FROM NEW.created_at
   OR OLD.action IS DISTINCT FROM NEW.action OR OLD.payload IS DISTINCT FROM NEW.payload)
 THEN RAISE EXCEPTION 'Food provisioning job identity immutable' USING ERRCODE='42501'; END IF;
 -- The existing Master/job/retry routines already lock job then instance.
 -- Direct writers fail quickly instead of waiting on an owner or another job.
 SELECT * INTO i FROM public.neroxa_system_instances WHERE id=NEW.system_instance_id FOR UPDATE NOWAIT;
 IF NOT FOUND OR i.system_type IS DISTINCT FROM 'FOOD' OR i.organization_id IS DISTINCT FROM NEW.organization_id
 THEN RAISE EXCEPTION 'Food job scope mismatch' USING ERRCODE='42501'; END IF;
 SELECT * INTO latest FROM public.neroxa_provisioning_jobs j WHERE j.system_instance_id=i.id ORDER BY j.created_at DESC,j.id DESC LIMIT 1;
 IF TG_OP='INSERT' THEN
   IF NEW.status IS DISTINCT FROM 'PENDING' OR i.status IN ('ACTIVE','ARCHIVED')
      OR (latest.id IS NOT NULL AND (latest.status NOT IN ('FAILED','CANCELLED') OR (NEW.created_at,NEW.id)<=(latest.created_at,latest.id)))
      OR EXISTS(SELECT 1 FROM public.neroxa_provisioning_jobs j WHERE j.system_instance_id=i.id AND j.status IN ('PENDING','RUNNING'))
   THEN RAISE EXCEPTION 'Food new job requires pending provisioning or eligible retry' USING ERRCODE='42501'; END IF;
   RETURN NEW;
 END IF;
 IF OLD.status IS NOT DISTINCT FROM NEW.status THEN RETURN NEW; END IF;
 IF i.status='ARCHIVED' OR latest.id IS DISTINCT FROM OLD.id
   OR NOT ((OLD.status='PENDING' AND NEW.status IN ('RUNNING','FAILED','CANCELLED'))
        OR (OLD.status='RUNNING' AND NEW.status IN ('COMPLETED','FAILED','CANCELLED')))
 THEN RAISE EXCEPTION 'Food job transition invalid' USING ERRCODE='42501'; END IF;
 IF NEW.status IN ('RUNNING','COMPLETED') THEN
   -- Fail fast when renewal/reversal already holds the subscription lock.
   PERFORM 1 FROM public.neroxa_subscriptions s WHERE s.id=i.subscription_id AND s.organization_id=i.organization_id AND s.plan_id=i.plan_id AND s.status='ACTIVE' FOR SHARE NOWAIT;
   IF NOT FOUND THEN RAISE EXCEPTION 'Food job requires active subscription' USING ERRCODE='42501'; END IF;
 END IF;
 IF NEW.status='COMPLETED' AND (i.status='SUSPENDED' OR NOT private.neroxa_food_structural_ready_v1(i.id))
 THEN RAISE EXCEPTION 'Food job not ready for completion' USING ERRCODE='42501'; END IF;
 RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION public.neroxa_prevent_instance_org_reassignment()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 IF NEW.organization_id IS DISTINCT FROM OLD.organization_id THEN
  RAISE EXCEPTION 'Instance organization reassignment forbidden'
   USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION public.sync_neroxa_instance_from_provisioning_job()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  v_latest_status public.neroxa_provisioning_status;
begin
  if new.system_instance_id is null then
    return new;
  end if;

  select status
    into v_latest_status
    from public.neroxa_provisioning_jobs
   where system_instance_id = new.system_instance_id
   order by created_at desc, id desc
   limit 1;

  if v_latest_status = 'COMPLETED' then
    update public.neroxa_system_instances
       set status = 'ACTIVE',
           updated_at = now()
     where id = new.system_instance_id
       and status not in ('ARCHIVED', 'SUSPENDED');
  else
    update public.neroxa_system_instances
       set status = 'PROVISIONING',
           updated_at = now()
     where id = new.system_instance_id
       and status not in ('ARCHIVED', 'SUSPENDED');
  end if;

  return new;
end;
$function$;

CREATE TRIGGER neroxa_food_guard_instance_activation_v1 BEFORE INSERT OR UPDATE OR DELETE ON public.neroxa_system_instances
 FOR EACH ROW EXECUTE FUNCTION private.neroxa_food_guard_instance_activation_v1();
CREATE TRIGGER neroxa_instance_org_immutable BEFORE UPDATE ON public.neroxa_system_instances
 FOR EACH ROW EXECUTE FUNCTION public.neroxa_prevent_instance_org_reassignment();
CREATE TRIGGER trg_guard_neroxa_system_instance_insert BEFORE INSERT ON public.neroxa_system_instances
 FOR EACH ROW EXECUTE FUNCTION public.guard_neroxa_implementation_write_path();
CREATE TRIGGER neroxa_food_guard_job_completion_v1 BEFORE INSERT OR UPDATE OR DELETE ON public.neroxa_provisioning_jobs
 FOR EACH ROW EXECUTE FUNCTION private.neroxa_food_guard_job_completion_v1();
CREATE TRIGGER trg_guard_neroxa_provisioning_job_insert BEFORE INSERT ON public.neroxa_provisioning_jobs
 FOR EACH ROW EXECUTE FUNCTION public.guard_neroxa_implementation_write_path();
CREATE TRIGGER trg_neroxa_sync_instance_from_provisioning_job AFTER INSERT OR UPDATE ON public.neroxa_provisioning_jobs
 FOR EACH ROW EXECUTE FUNCTION public.sync_neroxa_instance_from_provisioning_job();
