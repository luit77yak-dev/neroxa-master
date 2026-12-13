-- Synthetic CI only; never ingest this receipt into a real database.
DO $before$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; iid uuid;
BEGIN
 SELECT instance_id INTO STRICT iid FROM neroxa_preacceptance.native_preparations WHERE contract_id=c;
 BEGIN PERFORM neroxa_preacceptance.convert_accepted_native(c,iid); RAISE EXCEPTION 'unaccepted converted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.mark_ready(c,repeat('a',64)); RAISE EXCEPTION 'unverified digest accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $before$;
-- Synthetic reviewer assignment and report; no external evidence is claimed.
INSERT INTO public.neroxa_platform_members(user_id,active,role) VALUES('10000000-0000-4000-8000-000000000004',true,'ADMIN');
INSERT INTO neroxa_preacceptance.qualification_reviewers(contract_id,reviewer_id,instance_id,manifest_sha256,expires_at)
SELECT p.contract_id,'10000000-0000-4000-8000-000000000004',n.instance_id,encode(sha256(convert_to(p.manifest::text,'UTF8')),'hex'),r.expires_at
FROM neroxa_preacceptance.closed_preparations p JOIN neroxa_preacceptance.native_preparations n USING(contract_id)
JOIN neroxa_preacceptance.reservations r USING(contract_id);
CREATE TEMP TABLE synthetic_report AS
SELECT jsonb_build_object('environment','CONTROLLED_HOMOLOGATION','reference','SYNTHETIC CI ONLY',
 'summary','Synthetic fixture, not evidence of real operational qualification.',
 'checks',jsonb_object_agg(k,jsonb_build_object('result','PASS','evidence','Synthetic CI only'))) AS report
FROM unnest(ARRAY['isolation','sessions','scope','persistence','devices','payment_boundary','training']) k;
DO $reject_preparer$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; iid uuid; doc jsonb;
BEGIN
 SELECT instance_id INTO STRICT iid FROM neroxa_preacceptance.native_preparations WHERE contract_id=c;
 SELECT report INTO STRICT doc FROM synthetic_report;
 BEGIN PERFORM neroxa_preacceptance.record_qualification_report(c,iid,doc); RAISE EXCEPTION 'preparer qualified' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $reject_preparer$;
SELECT set_config('request.jwt.claims',jsonb_build_object(
 'sub','10000000-0000-4000-8000-000000000004','session_id','20000000-0000-4000-8000-000000000004',
 'role','authenticated','aud','authenticated','iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1',
 'aal','aal2','exp',floor(extract(epoch FROM clock_timestamp())+3600)::bigint)::text,true);
DO $record$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; iid uuid; doc jsonb; h text;
BEGIN
 SELECT instance_id INTO STRICT iid FROM neroxa_preacceptance.native_preparations WHERE contract_id=c;
 SELECT report INTO STRICT doc FROM synthetic_report;
 BEGIN PERFORM neroxa_preacceptance.record_qualification_report(c,iid,doc-'checks'); RAISE EXCEPTION 'incomplete report accepted' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'INVALID_QUALIFICATION_REPORT' THEN RAISE; END IF; END;
 h:=neroxa_preacceptance.record_qualification_report(c,iid,doc);
 IF h IS DISTINCT FROM neroxa_preacceptance.record_qualification_report(c,iid,doc) THEN RAISE EXCEPTION 'qualification replay changed'; END IF;
END $record$;
SELECT set_config('request.jwt.claims',jsonb_build_object(
 'sub','10000000-0000-4000-8000-000000000001','session_id','20000000-0000-4000-8000-000000000001',
 'role','authenticated','aud','authenticated','iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1',
 'aal','aal2','exp',floor(extract(epoch FROM clock_timestamp())+3600)::bigint)::text,true);
DO $ready$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004';
BEGIN
 BEGIN PERFORM neroxa_preacceptance.mark_ready(c,repeat('b',64)); RAISE EXCEPTION 'wrong receipt accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM neroxa_preacceptance.mark_ready(c,(SELECT report_sha256 FROM neroxa_preacceptance.qualification_reports WHERE contract_id=c));
 IF EXISTS(SELECT 1 FROM public.neroxa_subscriptions) OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
 THEN RAISE EXCEPTION 'qualification alone charged'; END IF;
END $ready$;
SELECT set_config('request.jwt.claims',jsonb_build_object(
 'sub','10000000-0000-4000-8000-000000000002','session_id','20000000-0000-4000-8000-000000000002',
 'role','authenticated','aud','authenticated','iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1',
 'aal','aal2','exp',floor(extract(epoch FROM clock_timestamp())+3600)::bigint)::text,true);
DO $accepted$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; doc jsonb; result jsonb;
BEGIN
 doc:=neroxa_preacceptance.operational_document(c);
 BEGIN PERFORM neroxa_preacceptance.confirm_operational_document(c,doc||'{"contract_version":2}',true); RAISE EXCEPTION 'stale operational document accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.confirm_operational_document(c,doc,false); RAISE EXCEPTION 'implicit acceptance passed' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 result:=neroxa_preacceptance.confirm_operational_document(c,doc,true);
 IF result->'accepted' IS DISTINCT FROM 'true'::jsonb OR result IS DISTINCT FROM neroxa_preacceptance.confirm_operational_document(c,doc,true) THEN RAISE EXCEPTION 'acceptance readback failed'; END IF;
 IF EXISTS(SELECT 1 FROM public.neroxa_subscriptions) OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
 THEN RAISE EXCEPTION 'acceptance alone charged'; END IF;
END $accepted$;
SELECT set_config('request.jwt.claims',jsonb_build_object(
 'sub','10000000-0000-4000-8000-000000000001','session_id','20000000-0000-4000-8000-000000000001',
 'role','authenticated','aud','authenticated','iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1',
 'aal','aal2','exp',floor(extract(epoch FROM clock_timestamp())+3600)::bigint)::text,true);
DO $converted$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; iid uuid; sid uuid; a jsonb;
BEGIN
 SELECT instance_id INTO STRICT iid FROM neroxa_preacceptance.native_preparations WHERE contract_id=c;
 BEGIN PERFORM neroxa_preacceptance.convert_accepted_native(c,gen_random_uuid()); RAISE EXCEPTION 'wrong instance converted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 a:=neroxa_preacceptance.convert_accepted_native(c,iid);
 sid:=(a->>'subscription_id')::uuid;
 IF a IS DISTINCT FROM neroxa_preacceptance.convert_accepted_native(c,iid)
 OR (SELECT count(*) FROM public.neroxa_subscriptions)<>1 OR (SELECT count(*) FROM public.neroxa_billing_records)<>1
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE id=sid AND status='TRIAL' AND price=99.90)
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_billing_records WHERE subscription_id=sid AND amount=99.90 AND status='PENDING' AND paid_at IS NULL)
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_system_instances WHERE id=iid AND subscription_id=sid AND status='PROVISIONING')
 OR EXISTS(SELECT 1 FROM public.neroxa_provisioning_jobs) OR EXISTS(SELECT 1 FROM public.neroxa_instance_members)
 THEN RAISE EXCEPTION 'conversion readback mismatch'; END IF;
 BEGIN UPDATE public.neroxa_system_instances SET subscription_id=NULL WHERE id=iid; RAISE EXCEPTION 'instance unlinked' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE public.neroxa_system_instances SET status='ACTIVE' WHERE id=iid; RAISE EXCEPTION 'trial activated' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF has_function_privilege('authenticated','neroxa_preacceptance.convert_accepted_native(uuid,uuid)','EXECUTE')
 OR has_function_privilege('service_role','neroxa_preacceptance.convert_accepted_native(uuid,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'conversion exposed'; END IF;
END $converted$;
-- Synthetic conversion chain only, still in the disposable transaction.
DO $preflight_test$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; iid uuid; result jsonb; claims text;
BEGIN
 SELECT instance_id INTO STRICT iid FROM neroxa_preacceptance.native_preparations WHERE contract_id=c;
 result:=neroxa_preacceptance.native_admission_preflight(c,iid);
 IF result->>'subscription_status' IS DISTINCT FROM 'TRIAL'
 OR result->>'instance_status' IS DISTINCT FROM 'PROVISIONING'
 OR NOT (result->'blockers')?&ARRAY['ACTIVE_MATCHING_SUBSCRIPTION_REQUIRED','OFFICIAL_STRUCTURAL_READINESS_REQUIRED','TRAINING_WINDOW_CLOSURE_REQUIRED']
 OR result->'admission_authorized' IS DISTINCT FROM 'false'::jsonb
 OR result->'mutations' IS DISTINCT FROM 'false'::jsonb
 OR result->'observed_prerequisites_met' IS DISTINCT FROM 'false'::jsonb
 THEN RAISE EXCEPTION 'preflight failed to detect trial and closed admission'; END IF;
 IF result IS DISTINCT FROM neroxa_preacceptance.native_admission_preflight(c,iid)
 THEN RAISE EXCEPTION 'preflight unstable'; END IF;
 BEGIN
  PERFORM neroxa_preacceptance.native_admission_preflight(c,gen_random_uuid());
  RAISE EXCEPTION 'foreign instance accepted' USING ERRCODE='P0002';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claims',(claims::jsonb||'{"aal":"aal1"}'::jsonb)::text,true);
 BEGIN
  PERFORM neroxa_preacceptance.native_admission_preflight(c,iid);
  RAISE EXCEPTION 'aal1 accepted' USING ERRCODE='P0002';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claims',claims,true);
 IF has_function_privilege('anon','neroxa_preacceptance.native_admission_preflight(uuid,uuid)','EXECUTE')
 OR has_function_privilege('authenticated','neroxa_preacceptance.native_admission_preflight(uuid,uuid)','EXECUTE')
 OR has_function_privilege('service_role','neroxa_preacceptance.native_admission_preflight(uuid,uuid)','EXECUTE')
 OR (SELECT count(*) FROM public.neroxa_subscriptions)<>1
 OR (SELECT count(*) FROM public.neroxa_billing_records)<>1
 OR EXISTS(SELECT 1 FROM public.neroxa_provisioning_jobs)
 OR EXISTS(SELECT 1 FROM public.neroxa_instance_members)
 THEN RAISE EXCEPTION 'preflight exposure or side effect'; END IF;
END $preflight_test$;
\echo PROMISSAO_NATIVE_ADMISSION_PREFLIGHT_PASS
ROLLBACK;
\echo PROMISSAO_NATIVE_CONVERSION_REVIEW_PASS
