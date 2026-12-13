-- HOLD: supported closed allocation candidate; no production grant or install.
-- The original native activation, job and write-path guards remain unchanged.
-- Link the reserved preparation before native insertion, within one transaction.
CREATE TABLE neroxa_preacceptance.native_preparations(
 contract_id uuid PRIMARY KEY REFERENCES neroxa_preacceptance.closed_preparations(contract_id) ON DELETE RESTRICT,
 instance_id uuid NOT NULL UNIQUE REFERENCES public.neroxa_system_instances(id) ON DELETE RESTRICT DEFERRABLE INITIALLY DEFERRED,
 prepared_by uuid NOT NULL,
 prepared_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE neroxa_preacceptance.native_preparations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_preacceptance.native_preparations FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION neroxa_preacceptance.guard_native_preparation() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $native_guard$
DECLARE b neroxa_preacceptance.native_preparations; r neroxa_preacceptance.reservations; custom_plan boolean;
BEGIN
 IF TG_OP='DELETE' THEN
  IF EXISTS(SELECT 1 FROM neroxa_preacceptance.native_preparations n WHERE n.instance_id=OLD.id)
  THEN RAISE EXCEPTION 'PREACCEPTANCE_NATIVE_IMMUTABLE' USING ERRCODE='42501'; END IF;
  RETURN OLD;
 END IF;
 SELECT EXISTS(SELECT 1 FROM public.neroxa_plans p WHERE p.id=NEW.plan_id AND p.slug='food-personalizado') INTO custom_plan;
 SELECT * INTO b FROM neroxa_preacceptance.native_preparations n WHERE n.instance_id=NEW.id;
 IF TG_OP='UPDATE' AND EXISTS(SELECT 1 FROM neroxa_preacceptance.native_preparations n WHERE n.instance_id=OLD.id) THEN
  IF (NEW.id,NEW.organization_id,NEW.plan_id,NEW.system_id,NEW.system_type,NEW.subscription_id,NEW.slug,NEW.name,NEW.status)
    IS DISTINCT FROM (OLD.id,OLD.organization_id,OLD.plan_id,OLD.system_id,OLD.system_type,OLD.subscription_id,OLD.slug,OLD.name,OLD.status)
  THEN RAISE EXCEPTION 'PREACCEPTANCE_NATIVE_IMMUTABLE' USING ERRCODE='42501'; END IF;
  RETURN NEW;
 END IF;
 IF NOT custom_plan AND b.instance_id IS NULL THEN RETURN NEW; END IF;
 IF TG_OP<>'INSERT' OR b.instance_id IS NULL THEN RAISE EXCEPTION 'PREACCEPTANCE_NATIVE_BINDING_REQUIRED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT r FROM neroxa_preacceptance.reservations WHERE contract_id=b.contract_id FOR SHARE NOWAIT;
 IF r.state IS DISTINCT FROM 'RESERVED' OR r.expires_at<=clock_timestamp()
 OR NEW.organization_id IS DISTINCT FROM r.client_id OR NEW.plan_id IS DISTINCT FROM r.plan_id
 OR NEW.system_id IS DISTINCT FROM (r.terms->>'system_id')::uuid OR NEW.system_type IS DISTINCT FROM 'FOOD'
 OR NEW.status IS DISTINCT FROM 'PROVISIONING' OR NEW.subscription_id IS NOT NULL
 OR NEW.slug IS DISTINCT FROM 'promissao' OR NEW.name IS DISTINCT FROM 'Promissão Pizzaria Esfiharia'
 THEN RAISE EXCEPTION 'PREACCEPTANCE_NATIVE_SCOPE_MISMATCH' USING ERRCODE='42501'; END IF;
 RETURN NEW;
END $native_guard$;
CREATE TRIGGER promissao_native_preparation_guard BEFORE INSERT OR UPDATE OR DELETE ON public.neroxa_system_instances
 FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.guard_native_preparation();

CREATE FUNCTION neroxa_preacceptance.guard_native_admission() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $admission_guard$
DECLARE target uuid; old_target uuid;
BEGIN
 IF TG_TABLE_NAME='neroxa_instance_members' THEN
  IF TG_OP<>'INSERT' THEN old_target:=OLD.instance_id; END IF;
  IF TG_OP<>'DELETE' THEN target:=NEW.instance_id; END IF;
 ELSE
  IF TG_OP<>'INSERT' THEN old_target:=OLD.system_instance_id; END IF;
  IF TG_OP<>'DELETE' THEN target:=NEW.system_instance_id; END IF;
 END IF;
 IF EXISTS(SELECT 1 FROM neroxa_preacceptance.native_preparations n WHERE n.instance_id IN (target,old_target))
 THEN RAISE EXCEPTION 'PREACCEPTANCE_NATIVE_ADMISSION_CLOSED' USING ERRCODE='42501'; END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $admission_guard$;
CREATE TRIGGER promissao_native_job_closed BEFORE INSERT OR UPDATE OR DELETE ON public.neroxa_provisioning_jobs
 FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.guard_native_admission();
CREATE TRIGGER promissao_native_domain_closed BEFORE INSERT OR UPDATE OR DELETE ON public.neroxa_system_domains
 FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.guard_native_admission();
CREATE TRIGGER promissao_native_member_closed BEFORE INSERT OR UPDATE OR DELETE ON public.neroxa_instance_members
 FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.guard_native_admission();

CREATE FUNCTION neroxa_preacceptance.allocate_native_preparation(cid uuid,expected_preparation uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $allocate$
DECLARE u uuid:=neroxa_preacceptance.platform_actor(); m jsonb; b neroxa_preacceptance.native_preparations; i public.neroxa_system_instances;
 iid uuid; prior text;
BEGIN
 m:=neroxa_preacceptance.review_closed_environment(cid);
 IF expected_preparation IS NULL OR expected_preparation IS DISTINCT FROM (m->>'preparation_id')::uuid
 THEN RAISE EXCEPTION 'PREPARATION_ID_REQUIRED' USING ERRCODE='42501'; END IF;
 -- review_closed_environment locks the signed contract and reservation.
 SELECT * INTO b FROM neroxa_preacceptance.native_preparations WHERE contract_id=cid;
 IF NOT FOUND THEN
  IF EXISTS(SELECT 1 FROM public.neroxa_system_instances x WHERE x.slug='promissao' OR (x.organization_id=(m->>'client_id')::uuid AND x.plan_id=(m->>'plan_id')::uuid))
  OR EXISTS(SELECT 1 FROM public.neroxa_system_domains WHERE domain='promissao.neroxa.ia.br')
  THEN RAISE EXCEPTION 'NATIVE_PREPARATION_CONFLICT'; END IF;
  iid:=gen_random_uuid();
  INSERT INTO neroxa_preacceptance.native_preparations(contract_id,instance_id,prepared_by) VALUES(cid,iid,u);
  -- This is the proposed official allocation procedure, not an ad-hoc GUC
  -- override. It uses the existing insert guard with scope checked by the new
  -- independent native binding trigger. No public/service execution is granted.
  prior:=current_setting('neroxa.implementation_write_path',true);
  BEGIN
   PERFORM set_config('neroxa.implementation_write_path','official',true);
   INSERT INTO public.neroxa_system_instances(id,organization_id,plan_id,system_id,subscription_id,name,slug,system_type,status)
   VALUES(iid,(m->>'client_id')::uuid,(m->>'plan_id')::uuid,(m->>'system_id')::uuid,NULL,'Promissão Pizzaria Esfiharia','promissao','FOOD','PROVISIONING');
   PERFORM set_config('neroxa.implementation_write_path',coalesce(prior,''),true);
  EXCEPTION WHEN OTHERS THEN
   PERFORM set_config('neroxa.implementation_write_path',coalesce(prior,''),true);
   RAISE;
  END;
  SELECT * INTO STRICT b FROM neroxa_preacceptance.native_preparations WHERE contract_id=cid;
 END IF;
 SELECT * INTO STRICT i FROM public.neroxa_system_instances WHERE id=b.instance_id FOR SHARE;
 IF i.status IS DISTINCT FROM 'PROVISIONING' OR i.subscription_id IS NOT NULL OR i.organization_id IS DISTINCT FROM (m->>'client_id')::uuid
 OR i.plan_id IS DISTINCT FROM (m->>'plan_id')::uuid OR i.system_id IS DISTINCT FROM (m->>'system_id')::uuid
 OR EXISTS(SELECT 1 FROM public.neroxa_provisioning_jobs WHERE system_instance_id=i.id)
 OR EXISTS(SELECT 1 FROM public.neroxa_system_domains WHERE system_instance_id=i.id)
 OR EXISTS(SELECT 1 FROM public.neroxa_instance_members WHERE instance_id=i.id)
 THEN RAISE EXCEPTION 'NATIVE_PREPARATION_READBACK_MISMATCH'; END IF;
 RETURN m||jsonb_build_object('instance_id',i.id,'native_instance_created',true,'native_status','PROVISIONING','state','NATIVE_PREPARED_CLOSED','subscription_id',NULL,'admission','CLOSED');
END $allocate$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA neroxa_preacceptance FROM PUBLIC,anon,authenticated,service_role;
-- The original guard still prohibits subscription reassignment, the job still
-- requires ACTIVE, and the dedicated gate still refuses admission. A subsequent
-- supported conversion must replace these closed guards narrowly and be tested.
