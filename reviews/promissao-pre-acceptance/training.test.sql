-- Disposable synthetic chain. Exercise the isolated training before acceptance.
DO $open$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; iid uuid; w timestamptz:=clock_timestamp()+interval '1 hour';
BEGIN
 SELECT instance_id INTO STRICT iid FROM neroxa_preacceptance.native_preparations WHERE contract_id=c;
 BEGIN PERFORM neroxa_preacceptance.open_training(c,iid,'10000000-0000-4000-8000-000000000003',w); RAISE EXCEPTION 'foreign owner assigned' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM neroxa_preacceptance.open_training(c,iid,'10000000-0000-4000-8000-000000000002',w);
 PERFORM neroxa_preacceptance.open_training(c,iid,'10000000-0000-4000-8000-000000000002',w);
 BEGIN PERFORM neroxa_preacceptance.training_dispatch(c,'training_snapshot','{}'); RAISE EXCEPTION 'platform entered' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $open$;
CREATE TEMP TABLE training_claims AS SELECT claims FROM bridge_fixture;
GRANT SELECT ON training_claims TO service_role;
SET LOCAL ROLE service_role;
DO $training_test$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; claims jsonb; b jsonb; a jsonb; oid uuid; s text; t text;
BEGIN
 SELECT x.claims INTO STRICT claims FROM training_claims x;
 BEGIN PERFORM public.neroxa_custom_commercial_dispatch_v1(claims||'{"sub":"10000000-0000-4000-8000-000000000003","session_id":"20000000-0000-4000-8000-000000000003"}','training_snapshot',c,'{}'); RAISE EXCEPTION 'foreign user entered' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.neroxa_custom_commercial_dispatch_v1(claims||'{"exp":1}','training_snapshot',c,'{}'); RAISE EXCEPTION 'expired JWT entered' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF public.neroxa_custom_commercial_dispatch_v1(claims,'training_quote',c,'{"items":[{"product":"meio-a-meio","quantity":2}]}') IS DISTINCT FROM '{"unit_price":42,"line_total":84}'::jsonb THEN RAISE EXCEPTION 'training quote mismatch'; END IF;
 BEGIN PERFORM public.neroxa_custom_commercial_dispatch_v1(claims,'training_quote',c,'{"items":[{"product":"calabresa","quantity":1,"unit_cents":1}]}'); RAISE EXCEPTION 'untrusted quote price accepted' USING ERRCODE='P0002'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF jsonb_array_length(public.neroxa_custom_commercial_dispatch_v1(claims,'training_snapshot',c,'{}')->'orders')<>0 THEN RAISE EXCEPTION 'quote created order'; END IF;
 b:=jsonb_build_object('request_id',gen_random_uuid(),'items','[{"product":"meio-a-meio","quantity":2},{"product":"calabresa","quantity":1}]'::jsonb);
 a:=public.neroxa_custom_commercial_dispatch_v1(claims,'training_create',c,b);
 IF a IS DISTINCT FROM public.neroxa_custom_commercial_dispatch_v1(claims,'training_create',c,b) OR jsonb_array_length(a->'orders')<>1 OR a->'orders'->0->'items' IS DISTINCT FROM '[{"product":"meio-a-meio","quantity":2,"unit_cents":4200},{"product":"calabresa","quantity":1,"unit_cents":4000}]'::jsonb OR a->'billing'<>'false'::jsonb
 THEN RAISE EXCEPTION 'training creation/replay mismatch'; END IF;
 oid:=(a->'orders'->0->>'id')::uuid;
 IF a->'assist_enabled' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'assist scope missing'; END IF;
 BEGIN PERFORM public.neroxa_custom_commercial_dispatch_v1(claims,'training_create',c,jsonb_build_object('request_id',gen_random_uuid(),'items','[{"product":"calabresa","quantity":1},{"product":"unknown","quantity":1}]'::jsonb)); RAISE EXCEPTION 'invalid cart accepted' USING ERRCODE='P0002'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.neroxa_custom_commercial_dispatch_v1(claims,'training_create',c,jsonb_build_object('request_id',gen_random_uuid(),'items','[{"product":"frango","quantity":1,"unit_cents":1}]'::jsonb)); RAISE EXCEPTION 'caller supplied price accepted' USING ERRCODE='P0002'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.neroxa_custom_commercial_dispatch_v1(claims,'training_create',c,jsonb_set(b,'{items,0,quantity}','3')); RAISE EXCEPTION 'changed replay accepted' USING ERRCODE='P0002'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.neroxa_custom_commercial_dispatch_v1(claims,'training_create',c,b||'{"payment":"PIX"}'); RAISE EXCEPTION 'payment accepted' USING ERRCODE='P0002'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.neroxa_custom_commercial_dispatch_v1(claims,'training_advance',c,jsonb_build_object('order_id',oid,'expected_status','RECEIVED','next_status','READY')); RAISE EXCEPTION 'invalid transition accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 s:='RECEIVED';
 FOREACH t IN ARRAY ARRAY['CONFIRMED','PREPARING','READY'] LOOP
  a:=public.neroxa_custom_commercial_dispatch_v1(claims,'training_advance',c,jsonb_build_object('order_id',oid,'expected_status',s,'next_status',t));
  IF a->'orders'->0->>'status' IS DISTINCT FROM t THEN RAISE EXCEPTION 'training transition mismatch'; END IF;
  s:=t;
 END LOOP;
 a:=public.neroxa_custom_commercial_dispatch_v1(claims,'training_snapshot',c,'{}');
 IF a->'orders'->0->>'status'<>'READY' THEN RAISE EXCEPTION 'training persistence mismatch'; END IF;
 a:=public.neroxa_custom_commercial_dispatch_v1(claims,'training_tv',c,'{}');
 IF a->'orders' IS DISTINCT FROM '[{"number":1,"status":"READY"}]'::jsonb THEN RAISE EXCEPTION 'TV projection mismatch'; END IF;
END $training_test$;
RESET ROLE;
SAVEPOINT revoked_training;
SELECT set_config('request.jwt.claims',(SELECT claims||'{"sub":"10000000-0000-4000-8000-000000000001","session_id":"20000000-0000-4000-8000-000000000001"}'::jsonb FROM training_claims)::text,true);
DO $revoke_training$
BEGIN
 PERFORM neroxa_preacceptance.close_training('70000000-0000-4000-8000-000000000004');
END $revoke_training$;
SET LOCAL ROLE service_role;
DO $denied$
BEGIN
 BEGIN PERFORM public.neroxa_custom_commercial_dispatch_v1((SELECT claims FROM training_claims),'training_snapshot','70000000-0000-4000-8000-000000000004','{}'); RAISE EXCEPTION 'revoked window entered' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $denied$;
RESET ROLE;
ROLLBACK TO SAVEPOINT revoked_training;
DO $contain$
BEGIN
 IF (SELECT count(*) FROM neroxa_preacceptance.training_orders)<>1
 OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions) OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
 OR EXISTS(SELECT 1 FROM public.neroxa_instance_members) OR EXISTS(SELECT 1 FROM public.neroxa_provisioning_jobs)
 OR has_function_privilege('service_role','neroxa_preacceptance.open_training(uuid,uuid,uuid,timestamptz)','EXECUTE')
 OR has_table_privilege('authenticated','neroxa_preacceptance.training_orders','SELECT')
 THEN RAISE EXCEPTION 'training containment failed'; END IF;
END $contain$;
SELECT set_config('request.jwt.claims',(SELECT claims||'{"sub":"10000000-0000-4000-8000-000000000001","session_id":"20000000-0000-4000-8000-000000000001"}'::jsonb FROM training_claims)::text,true);
\echo PROMISSAO_ISOLATED_TRAINING_PASS
