-- HOLD. No real receipt issuer or admission in this candidate.
CREATE TABLE neroxa_preacceptance.qualification_receipts(
 contract_id uuid PRIMARY KEY REFERENCES neroxa_preacceptance.native_preparations(contract_id) ON DELETE RESTRICT,
 instance_id uuid NOT NULL UNIQUE REFERENCES public.neroxa_system_instances(id) ON DELETE RESTRICT,
 manifest_sha256 text NOT NULL CHECK(manifest_sha256 ~ '^[a-f0-9]{64}$'),
 instrument_sha256 text NOT NULL CHECK(instrument_sha256 ~ '^[a-f0-9]{64}$'),
 evidence_sha256 text NOT NULL CHECK(evidence_sha256 ~ '^[a-f0-9]{64}$'),
 verified_by uuid NOT NULL REFERENCES auth.users(id),
 verified_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 verification_reference text NOT NULL CHECK(length(btrim(verification_reference))>=8)
);
ALTER TABLE neroxa_preacceptance.qualification_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_preacceptance.qualification_receipts FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION neroxa_preacceptance.qualification_matches(cid uuid,digest text) RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $q$
 SELECT EXISTS(
 SELECT 1 FROM neroxa_preacceptance.qualification_receipts q
 JOIN neroxa_preacceptance.native_preparations n ON n.contract_id=q.contract_id AND n.instance_id=q.instance_id
 JOIN neroxa_preacceptance.closed_preparations p ON p.contract_id=n.contract_id
 JOIN neroxa_preacceptance.reservations r ON r.contract_id=n.contract_id
 JOIN neroxa_preacceptance.contract_instruments d ON d.contract_id=n.contract_id
 JOIN public.neroxa_platform_members m ON m.user_id=q.verified_by AND m.active AND m.role IN ('SUPER_ADMIN','ADMIN')
 WHERE q.contract_id=cid AND q.evidence_sha256=digest
 AND q.instrument_sha256=d.body_sha256 AND q.instrument_sha256=p.instrument_sha256
 AND q.manifest_sha256=encode(sha256(convert_to(p.manifest::text,'UTF8')),'hex')
 AND q.verified_by<>p.prepared_by AND q.verified_by<>n.prepared_by AND q.verified_by<>r.prepared_by
 AND q.verified_at>=n.prepared_at AND q.verified_at<=clock_timestamp() AND q.verified_at<r.expires_at)
$q$;
CREATE TABLE neroxa_preacceptance.native_conversions(
 contract_id uuid PRIMARY KEY REFERENCES neroxa_preacceptance.native_preparations(contract_id) ON DELETE RESTRICT,
 instance_id uuid NOT NULL UNIQUE REFERENCES public.neroxa_system_instances(id) ON DELETE RESTRICT,
 subscription_id uuid NOT NULL UNIQUE REFERENCES public.neroxa_subscriptions(id) ON DELETE RESTRICT,
 converted_by uuid NOT NULL,
 converted_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE neroxa_preacceptance.native_conversions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_preacceptance.native_conversions FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION neroxa_preacceptance.prevent_conversion_record_change() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $immutable$
BEGIN
 RAISE EXCEPTION 'CONVERSION_RECORD_IMMUTABLE' USING ERRCODE='42501';
END $immutable$;
CREATE TRIGGER qualification_receipt_immutable BEFORE UPDATE OR DELETE ON neroxa_preacceptance.qualification_receipts
 FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.prevent_conversion_record_change();
CREATE TRIGGER native_conversion_immutable BEFORE UPDATE OR DELETE ON neroxa_preacceptance.native_conversions
 FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.prevent_conversion_record_change();
CREATE FUNCTION neroxa_preacceptance.native_link_allowed(iid uuid,old_sid uuid,new_sid uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $link$
 SELECT old_sid IS NULL AND new_sid IS NOT NULL AND EXISTS(
 SELECT 1 FROM neroxa_preacceptance.native_conversions x
 JOIN neroxa_preacceptance.native_preparations n ON n.contract_id=x.contract_id AND n.instance_id=x.instance_id
 JOIN neroxa_preacceptance.reservations r ON r.contract_id=x.contract_id AND r.subscription_id=x.subscription_id
 JOIN public.neroxa_subscriptions s ON s.id=x.subscription_id AND s.contract_id=r.contract_id AND s.organization_id=r.client_id AND s.plan_id=r.plan_id
 JOIN public.neroxa_system_instances i ON i.id=x.instance_id AND i.organization_id=r.client_id AND i.plan_id=r.plan_id
 JOIN public.neroxa_contracts c ON c.id=r.contract_id AND c.status='ACTIVE'
 WHERE x.instance_id=iid AND x.subscription_id=new_sid AND r.state='BILLING_STARTED'
 AND r.accepted_at IS NOT NULL AND r.accepted_by IS NOT NULL
 AND i.status='PROVISIONING' AND i.system_type='FOOD' AND i.subscription_id IS NULL
 AND s.status IN ('TRIAL','ACTIVE') AND s.price=(r.terms->>'recurring')::numeric
 AND neroxa_preacceptance.qualification_matches(r.contract_id,r.evidence_sha256))
$link$;
CREATE OR REPLACE FUNCTION neroxa_preacceptance.guard_closed_preparation() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 IF TG_OP='INSERT' THEN
  PERFORM neroxa_preacceptance.bound_signed_document(NEW.contract_id);
  IF NEW.state IS DISTINCT FROM 'RESERVED' OR NEW.subscription_id IS NOT NULL
  THEN RAISE EXCEPTION 'CLOSED_PREPARATION_ONLY' USING ERRCODE='42501'; END IF;
 ELSE
  IF (NEW.contract_id,NEW.client_id,NEW.plan_id,NEW.contract_version,NEW.terms,NEW.host,NEW.expires_at,NEW.prepared_by,NEW.prepared_at)
    IS DISTINCT FROM
    (OLD.contract_id,OLD.client_id,OLD.plan_id,OLD.contract_version,OLD.terms,OLD.host,OLD.expires_at,OLD.prepared_by,OLD.prepared_at)
  THEN RAISE EXCEPTION 'RESERVATION_IDENTITY_IMMUTABLE' USING ERRCODE='42501'; END IF;
  IF NEW.state IS NOT DISTINCT FROM OLD.state THEN
   IF (NEW.evidence_sha256,NEW.ready_at,NEW.accepted_at,NEW.accepted_by,NEW.subscription_id)
    IS DISTINCT FROM (OLD.evidence_sha256,OLD.ready_at,OLD.accepted_at,OLD.accepted_by,OLD.subscription_id)
   THEN RAISE EXCEPTION 'RESERVATION_EVIDENCE_IMMUTABLE' USING ERRCODE='42501'; END IF;
   RETURN NEW;
  END IF;
  IF OLD.state IN ('RESERVED','READY_FOR_ACCEPTANCE','ACCEPTED') AND NEW.state='REVOKED'
   AND (NEW.evidence_sha256,NEW.ready_at,NEW.accepted_at,NEW.accepted_by,NEW.subscription_id)
    IS NOT DISTINCT FROM (OLD.evidence_sha256,OLD.ready_at,OLD.accepted_at,OLD.accepted_by,OLD.subscription_id)
  THEN RETURN NEW; END IF;
  IF NOT neroxa_preacceptance.qualification_matches(NEW.contract_id,NEW.evidence_sha256)
   OR NEW.ready_at IS NULL OR NEW.expires_at<=clock_timestamp()
   OR NOT ((OLD.state='RESERVED' AND NEW.state='READY_FOR_ACCEPTANCE'
      AND NEW.accepted_at IS NULL AND NEW.accepted_by IS NULL AND NEW.subscription_id IS NULL)
    OR (OLD.state='READY_FOR_ACCEPTANCE' AND NEW.state='ACCEPTED'
      AND NEW.accepted_at IS NOT NULL AND NEW.accepted_by IS NOT NULL AND NEW.subscription_id IS NULL)
    OR (OLD.state='ACCEPTED' AND NEW.state='STARTING_BILLING' AND NEW.subscription_id IS NULL)
    OR (OLD.state='STARTING_BILLING' AND NEW.state='BILLING_STARTED' AND NEW.subscription_id IS NOT NULL))
   OR (OLD.state<>'RESERVED' AND (NEW.evidence_sha256,NEW.ready_at) IS DISTINCT FROM (OLD.evidence_sha256,OLD.ready_at))
   OR (OLD.state IN ('ACCEPTED','STARTING_BILLING') AND (NEW.accepted_by,NEW.accepted_at) IS DISTINCT FROM (OLD.accepted_by,OLD.accepted_at))
  THEN RAISE EXCEPTION 'VERIFIED_ENVIRONMENT_REQUIRED' USING ERRCODE='42501'; END IF;
 END IF;
 RETURN NEW;
END $fn$;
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
     (OLD.id IS DISTINCT FROM NEW.id OR OLD.system_type IS DISTINCT FROM NEW.system_type
      OR (OLD.subscription_id IS DISTINCT FROM NEW.subscription_id AND NOT neroxa_preacceptance.native_link_allowed(OLD.id,OLD.subscription_id,NEW.subscription_id))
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
CREATE OR REPLACE FUNCTION neroxa_preacceptance.guard_native_preparation() RETURNS trigger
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
  IF (NEW.id,NEW.organization_id,NEW.plan_id,NEW.system_id,NEW.system_type,NEW.slug,NEW.name,NEW.status)
    IS DISTINCT FROM (OLD.id,OLD.organization_id,OLD.plan_id,OLD.system_id,OLD.system_type,OLD.slug,OLD.name,OLD.status)
  OR (NEW.subscription_id IS DISTINCT FROM OLD.subscription_id AND NOT neroxa_preacceptance.native_link_allowed(OLD.id,OLD.subscription_id,NEW.subscription_id))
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

CREATE FUNCTION neroxa_preacceptance.convert_accepted_native(cid uuid,expected_instance uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $convert$
DECLARE u uuid:=neroxa_preacceptance.platform_actor(); doc jsonb; r neroxa_preacceptance.reservations;
 n neroxa_preacceptance.native_preparations; i public.neroxa_system_instances; x neroxa_preacceptance.native_conversions; sid uuid;
BEGIN
 doc:=neroxa_preacceptance.bound_signed_document(cid);
 SELECT * INTO STRICT r FROM neroxa_preacceptance.reservations WHERE contract_id=cid FOR UPDATE;
 SELECT * INTO STRICT n FROM neroxa_preacceptance.native_preparations WHERE contract_id=cid;
 IF expected_instance IS DISTINCT FROM n.instance_id OR r.state NOT IN ('ACCEPTED','BILLING_STARTED')
 OR NOT neroxa_preacceptance.qualification_matches(cid,r.evidence_sha256)
 THEN RAISE EXCEPTION 'ACCEPTED_NATIVE_REQUIRED' USING ERRCODE='42501'; END IF;
 sid:=neroxa_preacceptance.start_billing(cid);
 PERFORM 1 FROM public.neroxa_subscriptions WHERE id=sid AND contract_id=cid AND organization_id=r.client_id AND plan_id=r.plan_id
 AND status IN ('TRIAL','ACTIVE') AND price=(r.terms->>'recurring')::numeric FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'CONVERSION_SUBSCRIPTION_MISMATCH'; END IF;
 SELECT * INTO STRICT i FROM public.neroxa_system_instances WHERE id=n.instance_id FOR UPDATE NOWAIT;
 IF i.status IS DISTINCT FROM 'PROVISIONING' OR i.organization_id IS DISTINCT FROM r.client_id
 OR i.plan_id IS DISTINCT FROM r.plan_id OR i.system_id IS DISTINCT FROM (r.terms->>'system_id')::uuid
 OR i.system_type IS DISTINCT FROM 'FOOD'
 THEN RAISE EXCEPTION 'CONVERSION_INSTANCE_MISMATCH'; END IF;
 SELECT * INTO x FROM neroxa_preacceptance.native_conversions WHERE contract_id=cid;
 IF FOUND THEN
  IF x.instance_id IS DISTINCT FROM i.id OR x.subscription_id IS DISTINCT FROM sid OR i.subscription_id IS DISTINCT FROM sid
  THEN RAISE EXCEPTION 'CONVERSION_CONFLICT'; END IF;
 ELSE
  IF i.subscription_id IS NOT NULL THEN RAISE EXCEPTION 'CONVERSION_CONFLICT'; END IF;
  INSERT INTO neroxa_preacceptance.native_conversions(contract_id,instance_id,subscription_id,converted_by)
  VALUES(cid,i.id,sid,u);
  UPDATE public.neroxa_system_instances SET subscription_id=sid WHERE id=i.id;
  IF NOT EXISTS(SELECT 1 FROM public.neroxa_system_instances WHERE id=i.id AND subscription_id=sid AND status='PROVISIONING')
  THEN RAISE EXCEPTION 'CONVERSION_READBACK_MISMATCH'; END IF;
 END IF;
 RETURN jsonb_build_object('instance_id',i.id,'subscription_id',sid,'instance_status','PROVISIONING',
  'billing_started',true,'admission','CLOSED');
END $convert$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA neroxa_preacceptance FROM PUBLIC,anon,authenticated,service_role;
-- Native jobs, domain and membership remain closed.
