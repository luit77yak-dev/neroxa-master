-- HOLD: private read-only diagnostic for a future native admission procedure.
-- No authorization, DML, transport, payment or changes to existing guards.
-- Run only in the disposable review chain. Not part of artifact 16641184371.
CREATE FUNCTION neroxa_preacceptance.native_admission_preflight(cid uuid, expected_instance uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $preflight$
DECLARE u uuid:=neroxa_preacceptance.platform_actor();
 r neroxa_preacceptance.reservations;
 n neroxa_preacceptance.native_preparations;
 i public.neroxa_system_instances;
 s public.neroxa_subscriptions;
 p public.neroxa_plans;
 reasons text[]:=ARRAY[]::text[];
BEGIN
 IF auth.jwt()->>'aal' IS DISTINCT FROM 'aal2' THEN
  RAISE EXCEPTION 'ADMISSION_MFA_REQUIRED' USING ERRCODE='42501';
 END IF;
 SELECT * INTO r FROM neroxa_preacceptance.reservations WHERE contract_id=cid;
 SELECT * INTO n FROM neroxa_preacceptance.native_preparations WHERE contract_id=cid;
 IF r.contract_id IS NULL OR n.contract_id IS NULL OR expected_instance IS NULL
 OR n.instance_id IS DISTINCT FROM expected_instance THEN
  RAISE EXCEPTION 'ADMISSION_SCOPE_MISMATCH' USING ERRCODE='42501';
 END IF;
 SELECT * INTO i FROM public.neroxa_system_instances WHERE id=n.instance_id;
 IF i.id IS NULL OR i.organization_id IS DISTINCT FROM r.client_id
 OR i.plan_id IS DISTINCT FROM r.plan_id OR i.system_id IS DISTINCT FROM (r.terms->>'system_id')::uuid
 OR i.system_type IS DISTINCT FROM 'FOOD' OR i.slug IS DISTINCT FROM 'promissao'
 OR r.host IS DISTINCT FROM 'promissao.neroxa.ia.br' THEN
  RAISE EXCEPTION 'ADMISSION_SCOPE_MISMATCH' USING ERRCODE='42501';
 END IF;
 IF r.state IS DISTINCT FROM 'BILLING_STARTED' OR r.accepted_at IS NULL OR r.accepted_by IS NULL THEN
  reasons:=array_append(reasons,'OPERATIONAL_ACCEPTANCE_AND_CONVERSION_REQUIRED');
 END IF;
 IF r.expires_at<=clock_timestamp() THEN
  reasons:=array_append(reasons,'RESERVATION_EXPIRED_REVIEW_REQUIRED');
 END IF;
 IF NOT coalesce(neroxa_preacceptance.qualification_matches(cid,r.evidence_sha256),false)
 OR NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.qualification_reports q
  WHERE q.contract_id=cid AND q.report_sha256=r.evidence_sha256) THEN
  reasons:=array_append(reasons,'QUALIFICATION_REQUIRED');
 END IF;
 IF NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.contract_packets k
  WHERE k.contract_id=cid AND k.customer_by=r.accepted_by AND k.neroxa_by IS NOT NULL
  AND k.neroxa_by<>k.customer_by) THEN
  reasons:=array_append(reasons,'SIGNING_OWNER_ACCEPTANCE_REQUIRED');
 END IF;
 IF NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.native_conversions x
  WHERE x.contract_id=cid AND x.instance_id=i.id AND x.subscription_id=r.subscription_id
  AND x.subscription_id=i.subscription_id) THEN
  reasons:=array_append(reasons,'EXACT_NATIVE_LINK_REQUIRED');
 END IF;
 SELECT * INTO s FROM public.neroxa_subscriptions WHERE id=i.subscription_id;
 IF s.id IS NULL OR s.status IS DISTINCT FROM 'ACTIVE'
 OR s.contract_id IS DISTINCT FROM cid OR s.organization_id IS DISTINCT FROM r.client_id
 OR s.plan_id IS DISTINCT FROM r.plan_id OR s.price IS DISTINCT FROM (r.terms->>'recurring')::numeric THEN
  reasons:=array_append(reasons,'ACTIVE_MATCHING_SUBSCRIPTION_REQUIRED');
 END IF;
 SELECT * INTO p FROM public.neroxa_plans WHERE id=r.plan_id;
 IF p.id IS NULL OR p.slug IS DISTINCT FROM 'food-personalizado' OR p.active IS DISTINCT FROM true
 OR p.system_id IS DISTINCT FROM i.system_id THEN
  reasons:=array_append(reasons,'CUSTOM_PLAN_REVIEW_REQUIRED');
 END IF;
 IF EXISTS(SELECT 1 FROM neroxa_preacceptance.training_windows w WHERE w.contract_id=cid
  AND w.revoked_at IS NULL AND w.expires_at>clock_timestamp()) THEN
  reasons:=array_append(reasons,'TRAINING_WINDOW_CLOSURE_REQUIRED');
 END IF;
 IF i.status IS DISTINCT FROM 'PROVISIONING' THEN
  reasons:=array_append(reasons,'PROVISIONING_STATE_REQUIRED');
 END IF;
 -- Official structural check deliberately remains unchanged. False is expected
 -- before real domain, owner, storefront and payment boundaries are verified.
 IF NOT coalesce(private.neroxa_food_structural_ready_v1(i.id),false) THEN
  reasons:=array_append(reasons,'OFFICIAL_STRUCTURAL_READINESS_REQUIRED');
 END IF;
 RETURN jsonb_build_object('contract_id',cid,'instance_id',i.id,
  'subscription_status',s.status,'instance_status',i.status,'blockers',to_jsonb(reasons),
  'observed_prerequisites_met',cardinality(reasons)=0,
  'admission_authorized',false,'mutations',false,'mode','REVIEW_ONLY');
END $preflight$;
REVOKE ALL ON FUNCTION neroxa_preacceptance.native_admission_preflight(uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role;
