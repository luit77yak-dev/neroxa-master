-- Continue the existing signed native-preparation rehearsal, synthetic data only.
DO $setup_test$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; iid uuid; d jsonb; a jsonb; b jsonb; claims text;
BEGIN
 SELECT instance_id INTO STRICT iid FROM neroxa_preacceptance.native_preparations WHERE contract_id=c;
 d:='{"timezone":"America/Sao_Paulo","street":"Rua de teste","number":"1","neighborhood":"Bairro de teste","city":"Cidade de teste","state":"GO","zip":"00000-000","pickup_instructions":"Referência sintética","weekly_hours":[{"weekday":6,"opens_at":"09:00","closes_at":"23:59"},{"weekday":0,"opens_at":"09:00","closes_at":"23:30"},{"weekday":1,"opens_at":"18:00","closes_at":"23:00"},{"weekday":2,"opens_at":"18:00","closes_at":"23:00"},{"weekday":3,"opens_at":"18:00","closes_at":"23:00"},{"weekday":4,"opens_at":"17:00","closes_at":"23:59"},{"weekday":5,"opens_at":"17:00","closes_at":"23:59"}]}';
 a:=neroxa_preacceptance.stage_closed_store_setup(c,iid,0,d);
 IF a IS DISTINCT FROM neroxa_preacceptance.stage_closed_store_setup(c,iid,0,d)
 OR a->>'revision' IS DISTINCT FROM '1' OR a->>'admission' IS DISTINCT FROM 'CLOSED'
 OR a->'native_settings_written' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'setup replay failed'; END IF;
 b:=neroxa_preacceptance.stage_closed_store_setup(c,iid,1,d||'{"number":"2"}');
 IF b->>'revision' IS DISTINCT FROM '2' OR b->>'payload_sha256'=a->>'payload_sha256' THEN RAISE EXCEPTION 'setup revision failed'; END IF;
 BEGIN PERFORM neroxa_preacceptance.stage_closed_store_setup(c,iid,1,d||'{"number":"3"}'); RAISE EXCEPTION 'stale setup accepted' USING ERRCODE='P0002'; EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.stage_closed_store_setup(c,gen_random_uuid(),2,d); RAISE EXCEPTION 'wrong instance accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.stage_closed_store_setup(c,iid,2,d||'{"pickup_enabled":true}'); RAISE EXCEPTION 'opening field accepted' USING ERRCODE='P0002'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.stage_closed_store_setup(c,iid,2,jsonb_set(d,'{weekly_hours,0,closes_at}','"01:00"')); RAISE EXCEPTION 'overnight accepted' USING ERRCODE='P0002'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.stage_closed_store_setup(c,iid,2,jsonb_set(d,'{weekly_hours,0,weekday}','0')); RAISE EXCEPTION 'duplicate day accepted' USING ERRCODE='P0002'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claims',(claims::jsonb||'{"aal":"aal1"}')::text,true);
 BEGIN PERFORM neroxa_preacceptance.stage_closed_store_setup(c,iid,2,d); RAISE EXCEPTION 'aal1 accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claims',claims,true);
 IF EXISTS(SELECT 1 FROM public.neroxa_subscriptions) OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
 OR EXISTS(SELECT 1 FROM public.neroxa_instance_members) OR EXISTS(SELECT 1 FROM public.neroxa_provisioning_jobs)
 OR EXISTS(SELECT 1 FROM public.neroxa_system_domains WHERE system_instance_id=iid)
 OR has_function_privilege('authenticated','neroxa_preacceptance.stage_closed_store_setup(uuid,uuid,integer,jsonb)','EXECUTE')
 OR has_function_privilege('service_role','neroxa_preacceptance.stage_closed_store_setup(uuid,uuid,integer,jsonb)','EXECUTE')
 OR (SELECT count(*) FROM neroxa_preacceptance.closed_store_setup)<>1
 OR (SELECT payload->'weekly_hours'->0->>'weekday' FROM neroxa_preacceptance.closed_store_setup WHERE contract_id=c) IS DISTINCT FROM '0'
 THEN RAISE EXCEPTION 'setup containment failed'; END IF;
END $setup_test$;
\echo PROMISSAO_CLOSED_STORE_SETUP_REVIEW_PASS
