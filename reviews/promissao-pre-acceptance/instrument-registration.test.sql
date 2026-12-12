-- Synthetic targeted test. Existing workflow transaction; undo all additions.
SAVEPOINT instrument_registration_test;
SET LOCAL timezone='UTC';
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000001',true),set_config('fixture.session','20000000-0000-4000-8000-000000000001',true);
INSERT INTO public.neroxa_proposals(id,client_id,plan_id,system_id,status,commercial_model,billing_period,recurring_value,setup_value,currency,version,custom_scope,custom_scope_version,title,notes,valid_until)
VALUES('60000000-0000-4000-8000-000000000005','30000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','DRAFT','SUBSCRIPTION','MONTHLY',99.90,149.90,'BRL',1,'["catalogo","central","cozinha","pdv","tv"]',1,'Synthetic registration proposal','Synthetic terms',current_date+1);
UPDATE public.neroxa_proposals SET status='SENT' WHERE id='60000000-0000-4000-8000-000000000005';
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000002',true),set_config('fixture.session','20000000-0000-4000-8000-000000000002',true);
SELECT neroxa_preacceptance.decide_proposal('60000000-0000-4000-8000-000000000005',neroxa_preacceptance.review_proposal('60000000-0000-4000-8000-000000000005'),'ACCEPTED',true);
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000001',true),set_config('fixture.session','20000000-0000-4000-8000-000000000001',true);
INSERT INTO public.neroxa_contracts(id,client_id,proposal_id,plan_id,system_id,status,signature_status,commercial_model,billing_period,recurring_value,setup_value,currency,version,custom_scope,custom_scope_version,title)
SELECT '70000000-0000-4000-8000-000000000005',client_id,id,plan_id,system_id,'DRAFT','NOT_SENT',commercial_model,billing_period,recurring_value,setup_value,currency,1,custom_scope,custom_scope_version,title FROM public.neroxa_proposals WHERE id='60000000-0000-4000-8000-000000000005';
DO $$ BEGIN
 IF has_function_privilege('authenticated','public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)','EXECUTE')
 OR has_function_privilege('anon','public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)','EXECUTE')
 OR has_function_privilege('service_role','public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)','EXECUTE')
 OR has_table_privilege('authenticated','neroxa_preacceptance.instrument_registration_approvals','INSERT')
 THEN RAISE EXCEPTION 'REGISTRATION_DEFAULT_NOT_CLOSED'; END IF;
END $$;
-- Synthetic, temporary grant only inside disposable savepoint.
GRANT EXECUTE ON FUNCTION public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text) TO authenticated;
SET LOCAL ROLE authenticated;
DO $test$
DECLARE c uuid:='70000000-0000-4000-8000-000000000005'; body text:=repeat('Synthetic registration document only. ',5); h text:=encode(sha256(convert_to(body,'UTF8')),'hex');
BEGIN
 BEGIN
  PERFORM public.neroxa_register_reviewed_instrument_v1(c,1,body,h);
  RAISE EXCEPTION 'unapproved registration allowed' USING ERRCODE='P0002';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET ROLE;
INSERT INTO neroxa_preacceptance.instrument_registration_approvals
SELECT c.id,'10000000-0000-4000-8000-000000000001',to_jsonb(c),neroxa_preacceptance.proposal_document(c.proposal_id),
 encode(sha256(convert_to(repeat('Synthetic registration document only. ',5),'UTF8')),'hex'),'synthetic-review',clock_timestamp()+interval '1 hour',NULL
FROM public.neroxa_contracts c WHERE c.id='70000000-0000-4000-8000-000000000005';
SET LOCAL ROLE authenticated;
DO $test$
DECLARE c uuid:='70000000-0000-4000-8000-000000000005'; body text:=repeat('Synthetic registration document only. ',5); h text:=encode(sha256(convert_to(body,'UTF8')),'hex'); r jsonb;
BEGIN
 PERFORM set_config('fixture.aal','aal1',true);
 BEGIN PERFORM public.neroxa_register_reviewed_instrument_v1(c,1,body,h); RAISE EXCEPTION 'aal1 allowed' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('fixture.aal','aal2',true);
 PERFORM set_config('fixture.actor','10000000-0000-4000-8000-000000000002',true);
 PERFORM set_config('fixture.session','20000000-0000-4000-8000-000000000002',true);
 BEGIN PERFORM public.neroxa_register_reviewed_instrument_v1(c,1,body,h); RAISE EXCEPTION 'customer allowed' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('fixture.actor','10000000-0000-4000-8000-000000000001',true);
 PERFORM set_config('fixture.session','20000000-0000-4000-8000-000000000001',true);
 BEGIN PERFORM public.neroxa_register_reviewed_instrument_v1(c,2,body,h); RAISE EXCEPTION 'wrong version allowed' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.neroxa_register_reviewed_instrument_v1(c,1,body||' changed',h); RAISE EXCEPTION 'wrong body allowed' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 r:=public.neroxa_register_reviewed_instrument_v1(c,1,body,h);
 IF r IS DISTINCT FROM public.neroxa_register_reviewed_instrument_v1(c,1,body,h)
 OR r->>'sha256' IS DISTINCT FROM h OR r->'registered' IS DISTINCT FROM 'true'::jsonb
 OR r->'issued' IS DISTINCT FROM 'false'::jsonb OR r->'signed' IS DISTINCT FROM 'false'::jsonb
 OR r->'billing' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'registration result mismatch'; END IF;
END $test$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM neroxa_preacceptance.contract_instruments WHERE contract_id='70000000-0000-4000-8000-000000000005')<>1
 OR (SELECT count(*) FROM public.neroxa_audit_logs WHERE resource_id='70000000-0000-4000-8000-000000000005' AND action='CUSTOM_INSTRUMENT_REGISTERED')<>1
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_contracts WHERE id='70000000-0000-4000-8000-000000000005' AND status='DRAFT' AND signature_status='NOT_SENT')
 OR EXISTS(SELECT 1 FROM public.neroxa_contract_signatures WHERE contract_id='70000000-0000-4000-8000-000000000005')
 OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE contract_id='70000000-0000-4000-8000-000000000005')
 OR EXISTS(SELECT 1 FROM public.neroxa_billing_records) THEN RAISE EXCEPTION 'registration side effect'; END IF;
END $$;
UPDATE neroxa_preacceptance.instrument_registration_approvals SET revoked_at=clock_timestamp() WHERE contract_id='70000000-0000-4000-8000-000000000005';
SET LOCAL ROLE authenticated;
DO $test$
DECLARE c uuid:='70000000-0000-4000-8000-000000000005'; body text:=repeat('Synthetic registration document only. ',5); h text:=encode(sha256(convert_to(body,'UTF8')),'hex');
BEGIN
 BEGIN PERFORM public.neroxa_register_reviewed_instrument_v1(c,1,body,h); RAISE EXCEPTION 'revoked approval allowed' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET ROLE;
ROLLBACK TO SAVEPOINT instrument_registration_test;
RELEASE SAVEPOINT instrument_registration_test;
\echo PROMISSAO_AUTHENTICATED_INSTRUMENT_REGISTRATION_PASS
