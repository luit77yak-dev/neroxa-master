-- Continue the clean end-to-end signature rehearsal in the same transaction.
-- JWT context now uses the request.jwt.claims fixture from signature.test.sql.
SELECT set_config('request.jwt.claims',jsonb_build_object(
 'sub','10000000-0000-4000-8000-000000000001','session_id','20000000-0000-4000-8000-000000000001',
 'role','authenticated','aud','authenticated','iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1',
 'aal','aal2','exp',floor(extract(epoch FROM clock_timestamp())+3600)::bigint)::text,true);
DO $prep$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; org uuid:='30000000-0000-4000-8000-000000000001'; w timestamptz:=clock_timestamp()+interval '1 day'; m jsonb;
BEGIN
 BEGIN
  PERFORM neroxa_preacceptance.prepare('70000000-0000-4000-8000-000000000001',w);
  RAISE EXCEPTION 'unbound historical signature accepted' USING ERRCODE='P0002';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'BILATERAL_PACKET_REQUIRED' THEN RAISE; END IF; END;
 BEGIN
  PERFORM neroxa_preacceptance.prepare_closed_environment(c,'30000000-0000-4000-8000-000000000002',w);
  RAISE EXCEPTION 'wrong tenant prepared' USING ERRCODE='P0002';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 m:=neroxa_preacceptance.prepare_closed_environment(c,org,w);
 IF m IS DISTINCT FROM neroxa_preacceptance.prepare_closed_environment(c,org,w)
 OR m IS DISTINCT FROM neroxa_preacceptance.review_closed_environment(c)
 OR m->>'state' IS DISTINCT FROM 'PREPARED_CLOSED' OR m->>'host' IS DISTINCT FROM 'promissao.neroxa.ia.br'
 OR m->>'admission' IS DISTINCT FROM 'CLOSED' OR m->'billing_started' IS DISTINCT FROM 'false'::jsonb
 OR m->'native_instance_created' IS DISTINCT FROM 'false'::jsonb
 OR m->'installation_verified' IS DISTINCT FROM 'false'::jsonb
 OR m->'application'->>'sha256' IS DISTINCT FROM '50205f7c7cadbd49d226b5d2d4da25d399f0042847cf2a18c259553cac8f7b45'
 OR m->'sql'->>'sha256' IS DISTINCT FROM '87535cdc362a57a6f3f1c0d85f497a2628c6ead314eaf8fc6422ae7496c3248a'
 OR (SELECT count(*) FROM neroxa_preacceptance.closed_preparations)<>1
 THEN RAISE EXCEPTION 'closed preparation readback mismatch'; END IF;
 BEGIN PERFORM neroxa_preacceptance.mark_ready(c,repeat('a',64)); RAISE EXCEPTION 'digest alone admitted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.start_billing(c); RAISE EXCEPTION 'early billing started' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'ACCEPTANCE_REQUIRED' THEN RAISE; END IF; END;
 IF EXISTS(SELECT 1 FROM public.neroxa_subscriptions) OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
 OR (SELECT count(*) FROM public.neroxa_system_domains)<>1
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_system_domains WHERE domain='food.neroxa.ia.br')
 OR has_function_privilege('authenticated','neroxa_preacceptance.prepare_closed_environment(uuid,uuid,timestamptz)','EXECUTE')
 OR has_function_privilege('service_role','neroxa_preacceptance.prepare_closed_environment(uuid,uuid,timestamptz)','EXECUTE')
 THEN RAISE EXCEPTION 'closed preparation modified financial or domain state'; END IF;
END $prep$;
-- Native allocation tests, still inside the same disposable signed-contract transaction.
-- The caller is the authenticated platform fixture; no production identities.
DO $native_test$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; m jsonb; n jsonb; iid uuid; before_path text;
BEGIN
 m:=neroxa_preacceptance.review_closed_environment(c);
 BEGIN PERFORM neroxa_preacceptance.allocate_native_preparation(c,gen_random_uuid()); RAISE EXCEPTION 'wrong preparation admitted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 before_path:=coalesce(current_setting('neroxa.implementation_write_path',true),'');
 n:=neroxa_preacceptance.allocate_native_preparation(c,(m->>'preparation_id')::uuid);
 iid:=(n->>'instance_id')::uuid;
 IF n IS DISTINCT FROM neroxa_preacceptance.allocate_native_preparation(c,(m->>'preparation_id')::uuid)
 OR n->>'native_status' IS DISTINCT FROM 'PROVISIONING' OR n->>'admission' IS DISTINCT FROM 'CLOSED'
 OR n->'subscription_id' IS DISTINCT FROM 'null'::jsonb
 OR coalesce(current_setting('neroxa.implementation_write_path',true),'') IS DISTINCT FROM before_path
 OR (SELECT count(*) FROM neroxa_preacceptance.native_preparations)<>1
 OR (SELECT count(*) FROM public.neroxa_system_instances)<>1
 THEN RAISE EXCEPTION 'native allocation readback mismatch'; END IF;
 BEGIN UPDATE public.neroxa_system_instances SET status='ACTIVE' WHERE id=iid; RAISE EXCEPTION 'native active before acceptance' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE public.neroxa_system_instances SET name='changed' WHERE id=iid; RAISE EXCEPTION 'native identity changed' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO public.neroxa_system_domains(domain,system_instance_id) VALUES('promissao.neroxa.ia.br',iid); RAISE EXCEPTION 'domain admitted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO public.neroxa_instance_members(instance_id,user_id,role) VALUES(iid,'10000000-0000-4000-8000-000000000002','OWNER'); RAISE EXCEPTION 'member admitted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO public.neroxa_provisioning_jobs(organization_id,system_instance_id,action) VALUES((m->>'client_id')::uuid,iid,'PROVISION_INSTANCE'); RAISE EXCEPTION 'job admitted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN DELETE FROM public.neroxa_system_instances WHERE id=iid; RAISE EXCEPTION 'native deleted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF EXISTS(SELECT 1 FROM public.neroxa_subscriptions) OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
 OR EXISTS(SELECT 1 FROM public.neroxa_provisioning_jobs) OR EXISTS(SELECT 1 FROM public.neroxa_instance_members)
 OR (SELECT count(*) FROM public.neroxa_system_domains)<>1
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_system_domains WHERE domain='food.neroxa.ia.br')
 OR has_function_privilege('authenticated','neroxa_preacceptance.allocate_native_preparation(uuid,uuid)','EXECUTE')
 OR has_function_privilege('service_role','neroxa_preacceptance.allocate_native_preparation(uuid,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'native allocation containment failed'; END IF;
END $native_test$;
\echo PROMISSAO_NATIVE_ALLOCATION_REVIEW_PASS

SELECT set_config('request.jwt.claims',jsonb_build_object(
 'sub','10000000-0000-4000-8000-000000000002','session_id','20000000-0000-4000-8000-000000000002',
 'role','authenticated','aud','authenticated','iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1',
 'aal','aal2','exp',floor(extract(epoch FROM clock_timestamp())+3600)::bigint)::text,true);
DO $owner_test$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004';
BEGIN
 BEGIN PERFORM neroxa_preacceptance.accept(c,1,repeat('a',64),true); RAISE EXCEPTION 'unready environment accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.review_closed_environment(c); RAISE EXCEPTION 'customer accessed installer metadata' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $owner_test$;
SELECT set_config('request.jwt.claims',jsonb_build_object(
 'sub','10000000-0000-4000-8000-000000000001','session_id','20000000-0000-4000-8000-000000000001',
 'role','authenticated','aud','authenticated','iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1',
 'aal','aal2','exp',floor(extract(epoch FROM clock_timestamp())+3600)::bigint)::text,true);
SAVEPOINT revoke_rehearsal;
DO $revoke_test$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004';
BEGIN
 PERFORM neroxa_preacceptance.revoke(c);
 BEGIN PERFORM neroxa_preacceptance.review_closed_environment(c); RAISE EXCEPTION 'revoked preparation reviewed' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'RESERVATION_NOT_AVAILABLE' THEN RAISE; END IF; END;
 IF EXISTS(SELECT 1 FROM public.neroxa_subscriptions) OR EXISTS(SELECT 1 FROM public.neroxa_billing_records) THEN RAISE EXCEPTION 'revocation charged'; END IF;
END $revoke_test$;
ROLLBACK TO SAVEPOINT revoke_rehearsal;
\echo PROMISSAO_CLOSED_PREPARATION_REVIEW_PASS
-- Final rollback in conversion.test.sql.
