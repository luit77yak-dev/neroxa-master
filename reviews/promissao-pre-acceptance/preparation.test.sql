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
DO $revoke_test$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004';
BEGIN
 PERFORM neroxa_preacceptance.revoke(c);
 BEGIN PERFORM neroxa_preacceptance.review_closed_environment(c); RAISE EXCEPTION 'revoked preparation reviewed' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'RESERVATION_NOT_AVAILABLE' THEN RAISE; END IF; END;
 IF EXISTS(SELECT 1 FROM public.neroxa_subscriptions) OR EXISTS(SELECT 1 FROM public.neroxa_billing_records) THEN RAISE EXCEPTION 'revocation charged'; END IF;
END $revoke_test$;
ROLLBACK;
\echo PROMISSAO_CLOSED_PREPARATION_REVIEW_PASS
