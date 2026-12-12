-- Synthetic CI only; never ingest this receipt into a real database.
DO $before$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; iid uuid;
BEGIN
 SELECT instance_id INTO STRICT iid FROM neroxa_preacceptance.native_preparations WHERE contract_id=c;
 BEGIN PERFORM neroxa_preacceptance.convert_accepted_native(c,iid); RAISE EXCEPTION 'unaccepted converted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.mark_ready(c,repeat('a',64)); RAISE EXCEPTION 'unverified digest accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $before$;
INSERT INTO public.neroxa_platform_members(user_id,active,role) VALUES('10000000-0000-4000-8000-000000000004',true,'ADMIN');
INSERT INTO neroxa_preacceptance.qualification_receipts(contract_id,instance_id,manifest_sha256,instrument_sha256,evidence_sha256,verified_by,verification_reference)
SELECT p.contract_id,n.instance_id,encode(sha256(convert_to(p.manifest::text,'UTF8')),'hex'),p.instrument_sha256,repeat('a',64),'10000000-0000-4000-8000-000000000004','SYNTHETIC CI ONLY'
FROM neroxa_preacceptance.closed_preparations p JOIN neroxa_preacceptance.native_preparations n USING(contract_id);
DO $ready$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004';
BEGIN
 BEGIN PERFORM neroxa_preacceptance.mark_ready(c,repeat('b',64)); RAISE EXCEPTION 'wrong receipt accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM neroxa_preacceptance.mark_ready(c,repeat('a',64));
 IF EXISTS(SELECT 1 FROM public.neroxa_subscriptions) OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
 THEN RAISE EXCEPTION 'qualification alone charged'; END IF;
END $ready$;
SELECT set_config('request.jwt.claims',jsonb_build_object(
 'sub','10000000-0000-4000-8000-000000000002','session_id','20000000-0000-4000-8000-000000000002',
 'role','authenticated','aud','authenticated','iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1',
 'aal','aal2','exp',floor(extract(epoch FROM clock_timestamp())+3600)::bigint)::text,true);
DO $accepted$
BEGIN
 PERFORM neroxa_preacceptance.accept('70000000-0000-4000-8000-000000000004',1,repeat('a',64),true);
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
ROLLBACK;
\echo PROMISSAO_NATIVE_CONVERSION_REVIEW_PASS
