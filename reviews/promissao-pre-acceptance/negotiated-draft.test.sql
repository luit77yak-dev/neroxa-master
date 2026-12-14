-- Synthetic authorization only, rolled back before the existing conversion chain.
SAVEPOINT negotiated_draft_lab;
DO $draft_test$
DECLARE pid uuid:=gen_random_uuid(); cid uuid:='30000000-0000-4000-8000-000000000001';
 plan uuid:='50000000-0000-4000-8000-000000000001'; owner_id uuid:='10000000-0000-4000-8000-000000000002';
 actor_id uuid:='10000000-0000-4000-8000-000000000001'; d jsonb; claims text;
BEGIN
 BEGIN PERFORM neroxa_preacceptance.create_promissao_negotiated_draft(pid,cid,plan,owner_id);
  RAISE EXCEPTION 'unapproved draft created' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 INSERT INTO neroxa_preacceptance.negotiated_draft_authorizations(proposal_id,client_id,plan_id,owner_id,actor_id,review_reference,valid_until,expires_at)
 VALUES(pid,cid,plan,owner_id,actor_id,'SYNTHETIC CI ONLY',(clock_timestamp() AT TIME ZONE 'America/Sao_Paulo')::date+1,clock_timestamp()+interval '1 hour');
 BEGIN PERFORM neroxa_preacceptance.create_promissao_negotiated_draft(pid,gen_random_uuid(),plan,owner_id);
  RAISE EXCEPTION 'foreign client accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.create_promissao_negotiated_draft(pid,cid,plan,gen_random_uuid());
  RAISE EXCEPTION 'wrong owner accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 claims:=current_setting('request.jwt.claims',true);
 PERFORM set_config('request.jwt.claims',(claims::jsonb||'{"aal":"aal1"}')::text,true);
 BEGIN PERFORM neroxa_preacceptance.create_promissao_negotiated_draft(pid,cid,plan,owner_id);
  RAISE EXCEPTION 'aal1 draft accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claims',claims,true);
 UPDATE public.neroxa_plans SET active=false WHERE id=plan;
 BEGIN PERFORM neroxa_preacceptance.create_promissao_negotiated_draft(pid,cid,plan,owner_id);
  RAISE EXCEPTION 'inactive plan accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE public.neroxa_plans SET active=true WHERE id=plan;
 d:=neroxa_preacceptance.create_promissao_negotiated_draft(pid,cid,plan,owner_id);
 IF d IS DISTINCT FROM neroxa_preacceptance.create_promissao_negotiated_draft(pid,cid,plan,owner_id)
 OR d->>'status' IS DISTINCT FROM 'DRAFT' OR (d->>'recurring_value')::numeric IS DISTINCT FROM 99.90::numeric
 OR (d->>'setup_value')::numeric IS DISTINCT FROM 149.90::numeric
 OR d->'billing_started' IS DISTINCT FROM 'false'::jsonb
 OR (SELECT count(*) FROM public.neroxa_audit_logs WHERE resource_id=pid)<>1
 OR EXISTS(SELECT 1 FROM public.neroxa_contracts WHERE proposal_id=pid)
 OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions)
 OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
 OR has_function_privilege('anon','neroxa_preacceptance.create_promissao_negotiated_draft(uuid,uuid,uuid,uuid)','EXECUTE')
 OR has_function_privilege('authenticated','neroxa_preacceptance.create_promissao_negotiated_draft(uuid,uuid,uuid,uuid)','EXECUTE')
 OR has_function_privilege('service_role','neroxa_preacceptance.create_promissao_negotiated_draft(uuid,uuid,uuid,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'negotiated draft boundary failed'; END IF;
 UPDATE neroxa_preacceptance.negotiated_draft_authorizations SET revoked_at=clock_timestamp() WHERE proposal_id=pid;
 BEGIN PERFORM neroxa_preacceptance.create_promissao_negotiated_draft(pid,cid,plan,owner_id);
  RAISE EXCEPTION 'revoked authorization accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $draft_test$;
ROLLBACK TO SAVEPOINT negotiated_draft_lab;
RELEASE SAVEPOINT negotiated_draft_lab;
\echo PROMISSAO_NEGOTIATED_DRAFT_REVIEW_PASS
