-- Focused disposable tests; no real signature, payment or acceptance.
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000001',true),set_config('fixture.session','20000000-0000-4000-8000-000000000001',true);
INSERT INTO public.neroxa_proposals(id,client_id,plan_id,system_id,status,commercial_model,billing_period,recurring_value,setup_value,currency,version,custom_scope,custom_scope_version,title,notes,valid_until)
VALUES('60000000-0000-4000-8000-000000000004','30000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','DRAFT','SUBSCRIPTION','MONTHLY',99.90,149.90,'BRL',1,'["assist_textual","catalogo","central","cozinha","pdv","tv"]',1,'Synthetic proposal','Synthetic terms',current_date+1);
UPDATE public.neroxa_proposals SET status='SENT' WHERE id='60000000-0000-4000-8000-000000000004';
DO $$ BEGIN
 BEGIN UPDATE public.neroxa_proposals SET status='ACCEPTED' WHERE id='60000000-0000-4000-8000-000000000004'; RAISE EXCEPTION 'direct proposal accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.review_proposal('60000000-0000-4000-8000-000000000004'); RAISE EXCEPTION 'platform accepted for client' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000003',true),set_config('fixture.session','20000000-0000-4000-8000-000000000003',true);
DO $$ BEGIN
 BEGIN PERFORM neroxa_preacceptance.review_proposal('60000000-0000-4000-8000-000000000004'); RAISE EXCEPTION 'foreign tenant review passed' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000002',true),set_config('fixture.session','20000000-0000-4000-8000-000000000002',true);
DO $$
DECLARE p uuid:='60000000-0000-4000-8000-000000000004'; doc jsonb:=neroxa_preacceptance.review_proposal(p);
BEGIN
 BEGIN PERFORM neroxa_preacceptance.decide_proposal(p,doc||'{"version":2}','ACCEPTED',true); RAISE EXCEPTION 'stale proposal accepted' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'PROPOSAL_CONFIRMATION_REQUIRED' THEN RAISE; END IF; END;
 PERFORM neroxa_preacceptance.decide_proposal(p,doc,'ACCEPTED',true);
 PERFORM neroxa_preacceptance.decide_proposal(p,doc,'ACCEPTED',true);
END $$;
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000001',true),set_config('fixture.session','20000000-0000-4000-8000-000000000001',true);
INSERT INTO public.neroxa_contracts(id,client_id,proposal_id,plan_id,system_id,status,signature_status,commercial_model,billing_period,recurring_value,setup_value,currency,version,custom_scope,custom_scope_version,title)
SELECT '70000000-0000-4000-8000-000000000004',client_id,id,plan_id,system_id,'DRAFT','NOT_SENT',commercial_model,billing_period,recurring_value,setup_value,currency,1,custom_scope,custom_scope_version,title FROM public.neroxa_proposals WHERE id='60000000-0000-4000-8000-000000000004';
DO $instrument_test$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; body text:='Synthetic instrument for laboratory tests only. Setup BRL 149.90 once; recurring BRL 99.90 only after documented operational acceptance. This text is not a contract.'; h text;
BEGIN
 BEGIN PERFORM neroxa_preacceptance.issue_contract(c); RAISE EXCEPTION 'issued without instrument' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'INSTRUMENT_REQUIRED' THEN RAISE; END IF; END;
 BEGIN PERFORM neroxa_preacceptance.register_instrument(c,2,body,'fixture-only'); RAISE EXCEPTION 'wrong version registered' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'INSTRUMENT_DRAFT_REQUIRED' THEN RAISE; END IF; END;
 BEGIN PERFORM neroxa_preacceptance.register_instrument(c,1,body||' [a pactuar]','fixture-only'); RAISE EXCEPTION 'placeholder registered' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'INSTRUMENT_INCOMPLETE' THEN RAISE; END IF; END;
 h:=neroxa_preacceptance.register_instrument(c,1,body,'fixture-only');
 IF h IS DISTINCT FROM encode(sha256(convert_to(body,'UTF8')),'hex') OR h IS DISTINCT FROM neroxa_preacceptance.register_instrument(c,1,body,'fixture-only') THEN RAISE EXCEPTION 'instrument digest mismatch'; END IF;
 BEGIN PERFORM neroxa_preacceptance.register_instrument(c,1,body||' Changed.','fixture-only'); RAISE EXCEPTION 'instrument replaced' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'INSTRUMENT_IMMUTABLE' THEN RAISE; END IF; END;
 BEGIN UPDATE neroxa_preacceptance.contract_instruments SET body=contract_instruments.body||' Changed.' WHERE contract_id=c; RAISE EXCEPTION 'instrument edited' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'INSTRUMENT_IMMUTABLE' THEN RAISE; END IF; END;
 IF has_function_privilege('authenticated','neroxa_preacceptance.register_instrument(uuid,integer,text,text)','EXECUTE') OR has_function_privilege('service_role','neroxa_preacceptance.register_instrument(uuid,integer,text,text)','EXECUTE') THEN RAISE EXCEPTION 'instrument registration exposed'; END IF;
END $instrument_test$;
DO $$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; doc jsonb:=neroxa_preacceptance.issue_contract(c);
BEGIN
 IF doc IS DISTINCT FROM neroxa_preacceptance.issue_contract(c) THEN RAISE EXCEPTION 'issue replay changed document'; END IF;
 IF doc->'instrument'->>'sha256' IS DISTINCT FROM encode(sha256(convert_to(doc->'instrument'->>'body','UTF8')),'hex') THEN RAISE EXCEPTION 'packet lost full instrument'; END IF;
 BEGIN UPDATE public.neroxa_contracts SET signature_status='PENDING_NEROXA' WHERE id=c; RAISE EXCEPTION 'direct signature passed' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.provider_sign(c,doc,'Synthetic Admin','Responsible',true); RAISE EXCEPTION 'provider signed first' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'PROVIDER_SIGNATURE_CONFIRMATION_REQUIRED' THEN RAISE; END IF; END;
 BEGIN UPDATE public.neroxa_contracts SET title='Changed' WHERE id=c; RAISE EXCEPTION 'issued title changed' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'CUSTOM_DOCUMENT_FROZEN' THEN RAISE; END IF; END;
END $$;
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000002',true),set_config('fixture.session','20000000-0000-4000-8000-000000000002',true);
DO $$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; doc jsonb:=neroxa_preacceptance.review_contract(c);
BEGIN
 BEGIN PERFORM neroxa_preacceptance.customer_sign(c,doc,'Synthetic Owner',false); RAISE EXCEPTION 'implicit signature passed' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'CUSTOMER_SIGNATURE_CONFIRMATION_REQUIRED' THEN RAISE; END IF; END;
 BEGIN PERFORM neroxa_preacceptance.customer_sign(c,jsonb_set(doc,'{instrument,body}','"Changed"'),'Synthetic Owner',true); RAISE EXCEPTION 'changed instrument signed' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'CUSTOMER_SIGNATURE_CONFIRMATION_REQUIRED' THEN RAISE; END IF; END;
 PERFORM neroxa_preacceptance.customer_sign(c,doc,'Synthetic Owner',true);
 PERFORM neroxa_preacceptance.customer_sign(c,doc,'Synthetic Owner',true);
END $$;
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000001',true),set_config('fixture.session','20000000-0000-4000-8000-000000000001',true);
DO $$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; doc jsonb:=neroxa_preacceptance.contract_document(c);
BEGIN
 BEGIN PERFORM public.sign_neroxa_contract(c,'Synthetic Admin','Responsible'); RAISE EXCEPTION 'legacy provider signature passed' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM neroxa_preacceptance.provider_sign(c,doc,'Synthetic Admin','Responsible',true);
 PERFORM neroxa_preacceptance.provider_sign(c,doc,'Synthetic Admin','Responsible',true);
 IF (SELECT count(*) FROM public.neroxa_contract_signatures WHERE contract_id=c)<>2
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_contracts WHERE id=c AND status='DRAFT' AND signature_status='SIGNED')
 OR (neroxa_preacceptance.signed_terms(c)->>'recurring')::numeric<>99.90
 OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE contract_id=c)
 OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
 OR (SELECT count(*) FROM neroxa_preacceptance.proposal_decisions)<>1
 OR (SELECT count(*) FROM public.neroxa_audit_logs WHERE resource_id=c)<>3
 OR has_schema_privilege('authenticated','neroxa_preacceptance','USAGE')
 OR has_function_privilege('authenticated','neroxa_preacceptance.customer_sign(uuid,jsonb,text,boolean)','EXECUTE')
 THEN RAISE EXCEPTION 'signature review readback mismatch'; END IF;
END $$;
-- Run after signature assertions in the same disposable transaction.
-- Simulate PostgREST verified-claims context. No real JWTs or accounts.
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
 SELECT (nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub')::uuid
$$;
CREATE OR REPLACE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$
 SELECT nullif(current_setting('request.jwt.claims',true),'')::jsonb
$$;
CREATE TEMP TABLE bridge_fixture AS SELECT
 jsonb_build_object('sub','10000000-0000-4000-8000-000000000002','session_id','20000000-0000-4000-8000-000000000002','role','authenticated','aud','authenticated','iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1','aal','aal2','exp',floor(extract(epoch FROM clock_timestamp())+3600)::bigint) AS claims;
GRANT SELECT ON bridge_fixture TO service_role;
DO $$ BEGIN
 IF has_function_privilege('authenticated','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('anon','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 OR NOT has_function_privilege('service_role','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'transport ACL mismatch'; END IF;
END $$;
SET LOCAL ROLE service_role;
SELECT set_config('request.jwt.claims','{"role":"service_role"}',true);
DO $$
DECLARE c uuid:='70000000-0000-4000-8000-000000000004'; claims jsonb; doc jsonb; result jsonb;
BEGIN
 SELECT b.claims INTO STRICT claims FROM bridge_fixture b;
 doc:=public.neroxa_custom_commercial_dispatch_v1(claims,'review_contract',c,'{}');
 IF doc->>'contract_id' IS DISTINCT FROM c::text OR doc->'proposal'->>'recurring_start' IS DISTINCT FROM 'AFTER_DOCUMENTED_OPERATIONAL_ACCEPTANCE' THEN RAISE EXCEPTION 'transport readback mismatch'; END IF;
 result:=public.neroxa_custom_commercial_dispatch_v1(claims,'customer_sign',c,jsonb_build_object('expected',doc,'name','Synthetic Owner','confirmed',true));
 IF result IS DISTINCT FROM '{"ok":true}'::jsonb THEN RAISE EXCEPTION 'transport replay mismatch'; END IF;
 BEGIN
  PERFORM public.neroxa_custom_commercial_dispatch_v1(claims||'{"sub":"10000000-0000-4000-8000-000000000003","session_id":"20000000-0000-4000-8000-000000000003"}','review_contract',c,'{}');
  RAISE EXCEPTION 'foreign customer passed' USING ERRCODE='P0002';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM public.neroxa_custom_commercial_dispatch_v1(claims||'{"exp":1}','review_contract',c,'{}');
  RAISE EXCEPTION 'expired claims passed' USING ERRCODE='P0002';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM public.neroxa_custom_commercial_dispatch_v1(claims,'start_billing',c,'{}');
  RAISE EXCEPTION 'billing exposed' USING ERRCODE='P0002';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF current_setting('request.jwt.claims',true) IS DISTINCT FROM '{"role":"service_role"}' THEN RAISE EXCEPTION 'claims leaked'; END IF;
END $$;
RESET ROLE;
\echo PROMISSAO_COMMERCIAL_TRANSPORT_REVIEW_PASS

\echo PROMISSAO_CUSTOM_SIGNATURE_REVIEW_PASS
-- Transaction continues into preparation.test.sql, which rolls back.
