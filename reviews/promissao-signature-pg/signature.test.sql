-- Disposable database only. draft.test.sql has already created one approved synthetic draft.
SET timezone='UTC';
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM neroxa_preacceptance.signature_stage_authorizations)
 OR has_function_privilege('authenticated','public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)','EXECUTE')
 OR EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='neroxa_promissao_transport'
 AND (has_function_privilege('authenticated',p.oid,'EXECUTE') OR has_function_privilege('anon',p.oid,'EXECUTE')
 OR has_function_privilege('service_role',p.oid,'EXECUTE') OR has_function_privilege('neroxa_promissao_runtime',p.oid,'EXECUTE')
 OR has_function_privilege('neroxa_promissao_owner_runtime',p.oid,'EXECUTE')))
 THEN RAISE EXCEPTION 'SIGNATURE_DEFAULT_NOT_CLOSED'; END IF;
END $$;
CREATE FUNCTION public.lab_cid() RETURNS uuid LANGUAGE sql IMMUTABLE AS $$SELECT '70000000-0000-4000-8000-000000000099'::uuid$$;
CREATE FUNCTION public.lab_org() RETURNS uuid LANGUAGE sql IMMUTABLE AS $$SELECT '30000000-0000-4000-8000-000000000001'::uuid$$;
CREATE FUNCTION public.lab_body() RETURNS text LANGUAGE sql IMMUTABLE AS $$SELECT repeat('Synthetic contract document. ',6)$$;
CREATE FUNCTION public.lab_hash() RETURNS text LANGUAGE sql IMMUTABLE AS $$SELECT encode(sha256(convert_to(public.lab_body(),'UTF8')),'hex')$$;
CREATE FUNCTION public.lab_owner_claims() RETURNS jsonb LANGUAGE sql AS $$SELECT public.fixture_claims()||'{"sub":"10000000-0000-4000-8000-000000000002","session_id":"20000000-0000-4000-8000-000000000002"}'::jsonb$$;
CREATE FUNCTION public.lab_denied(command text) RETURNS void LANGUAGE plpgsql AS $$BEGIN
 EXECUTE command; RAISE EXCEPTION 'LAB_UNEXPECTED_AUTHORIZATION' USING ERRCODE='P0002';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
-- Synthetic, local-only grants. Never part of the candidate.
GRANT EXECUTE ON FUNCTION public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text) TO authenticated;
GRANT USAGE ON SCHEMA neroxa_promissao_transport TO neroxa_promissao_runtime,neroxa_promissao_owner_runtime;
GRANT EXECUTE ON FUNCTION neroxa_promissao_transport.issue_reviewed_contract(jsonb,uuid,uuid,jsonb),
 neroxa_promissao_transport.review_provider_signature(jsonb,uuid,uuid,jsonb),neroxa_promissao_transport.sign_provider_contract(jsonb,uuid,uuid,jsonb) TO neroxa_promissao_runtime;
GRANT EXECUTE ON FUNCTION neroxa_promissao_transport.review_customer_signature(jsonb,uuid,uuid,jsonb),
 neroxa_promissao_transport.sign_customer_contract(jsonb,uuid,uuid,jsonb) TO neroxa_promissao_owner_runtime;

-- No approval or instrument: issuance must not work.
SET SESSION AUTHORIZATION neroxa_promissao_runtime;
SELECT public.lab_denied('SELECT neroxa_promissao_transport.issue_reviewed_contract(public.fixture_claims(),public.lab_cid(),public.lab_org(),''{}'')');
RESET SESSION AUTHORIZATION;
SET ROLE authenticated;
SELECT set_config('request.jwt.claims',public.fixture_claims()::text,false);
SELECT public.lab_denied('SELECT public.neroxa_register_reviewed_instrument_v1(public.lab_cid(),1,public.lab_body(),public.lab_hash())');
RESET ROLE;
INSERT INTO neroxa_preacceptance.instrument_registration_approvals(contract_id,operator_id,contract_snapshot,proposal_snapshot,body_sha256,review_reference,expires_at,session_id,starts_at)
SELECT c.id,'10000000-0000-4000-8000-000000000001',to_jsonb(c),neroxa_preacceptance.proposal_document(c.proposal_id),public.lab_hash(),'SYNTHETIC INSTRUMENT',now()+interval '1 hour','20000000-0000-4000-8000-000000000001',now()-interval '1 minute'
FROM public.neroxa_contracts c WHERE c.id=public.lab_cid();
SET ROLE authenticated;
SELECT set_config('request.jwt.claims',(public.fixture_claims()||'{"session_id":"20000000-0000-4000-8000-000000000003"}')::text,false);
SELECT public.lab_denied('SELECT public.neroxa_register_reviewed_instrument_v1(public.lab_cid(),1,public.lab_body(),public.lab_hash())');
SELECT set_config('request.jwt.claims',public.fixture_claims()::text,false);
SELECT public.lab_denied('SELECT public.neroxa_register_reviewed_instrument_v1(public.lab_cid(),1,public.lab_body()||'' changed'',public.lab_hash())');
DO $$ DECLARE r jsonb; BEGIN
 r:=public.neroxa_register_reviewed_instrument_v1(public.lab_cid(),1,public.lab_body(),public.lab_hash());
 IF r->>'sha256' IS DISTINCT FROM public.lab_hash() OR r->'billing' IS DISTINCT FROM 'false'::jsonb OR r IS DISTINCT FROM public.neroxa_register_reviewed_instrument_v1(public.lab_cid(),1,public.lab_body(),public.lab_hash()) THEN RAISE EXCEPTION 'INSTRUMENT_RECEIPT_FAILED'; END IF;
END $$;
-- A native user may not bypass the scoped issuance transport.
SELECT public.lab_denied('SELECT public.send_neroxa_contract_for_signature(public.lab_cid())');
RESET ROLE;
SELECT set_config('request.jwt.claims','',false);
INSERT INTO neroxa_preacceptance.signature_stage_authorizations
SELECT c.id,'ISSUE',c.client_id,c.proposal_id,'10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001',
 '10000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001',public.lab_hash(),to_jsonb(c),
 (SELECT value FROM public.neroxa_platform_settings WHERE key='legal_profile'),'SYNTHETIC ISSUE',now()-interval '1 minute',now()+interval '1 hour',NULL
FROM public.neroxa_contracts c WHERE c.id=public.lab_cid();
SET SESSION AUTHORIZATION neroxa_promissao_runtime;
SELECT public.lab_denied('SELECT neroxa_promissao_transport.issue_reviewed_contract(public.fixture_claims()||''{"aal":"aal1"}'',public.lab_cid(),public.lab_org(),''{}'')');
SELECT public.lab_denied('SELECT neroxa_promissao_transport.issue_reviewed_contract(public.fixture_claims(),public.lab_cid(),''30000000-0000-4000-8000-000000000002'',''{}'')');
DO $$ DECLARE r jsonb; BEGIN
 r:=neroxa_promissao_transport.issue_reviewed_contract(public.fixture_claims(),public.lab_cid(),public.lab_org(),'{}');
 IF r->>'signature_status' IS DISTINCT FROM 'PENDING_CUSTOMER' OR r->'signingAvailable' IS DISTINCT FROM 'false'::jsonb
 OR r->'billing_started' IS DISTINCT FROM 'false'::jsonb OR r IS DISTINCT FROM neroxa_promissao_transport.issue_reviewed_contract(public.fixture_claims(),public.lab_cid(),public.lab_org(),'{}')
 THEN RAISE EXCEPTION 'ISSUE_RECEIPT_FAILED'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM public.neroxa_contract_signatures) OR (SELECT count(*) FROM neroxa_preacceptance.contract_packets)<>1
 THEN RAISE EXCEPTION 'ISSUE_SIDE_EFFECT'; END IF;
END $$;
INSERT INTO neroxa_preacceptance.signature_authorizations
SELECT contract_id,document,'10000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001',
 'Synthetic Owner','Synthetic Provider','Responsible','SYNTHETIC SIGN',now()+interval '1 hour',NULL
FROM neroxa_preacceptance.contract_packets;
INSERT INTO neroxa_preacceptance.signature_stage_authorizations
SELECT c.id,v.stage,c.client_id,c.proposal_id,v.actor_id,v.session_id,
 a.customer_id,a.provider_id,public.lab_hash(),a.document,NULL,'SYNTHETIC SIGN',now()-interval '1 minute',now()+interval '1 hour',NULL
FROM public.neroxa_contracts c JOIN neroxa_preacceptance.signature_authorizations a ON a.contract_id=c.id
CROSS JOIN (VALUES ('CUSTOMER','10000000-0000-4000-8000-000000000002'::uuid,'20000000-0000-4000-8000-000000000002'::uuid),
 ('PROVIDER','10000000-0000-4000-8000-000000000001'::uuid,'20000000-0000-4000-8000-000000000001'::uuid)) v(stage,actor_id,session_id);
SET SESSION AUTHORIZATION neroxa_promissao_runtime;
SELECT public.lab_denied('SELECT neroxa_promissao_transport.review_provider_signature(public.fixture_claims(),public.lab_cid(),public.lab_org(),''{}'')');
SELECT public.lab_denied('SELECT neroxa_promissao_transport.review_customer_signature(public.fixture_claims(),public.lab_cid(),public.lab_org(),''{}'')');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION neroxa_promissao_owner_runtime;
SELECT public.lab_denied('SELECT neroxa_promissao_transport.review_customer_signature(public.fixture_claims(),public.lab_cid(),public.lab_org(),''{}'')');
SELECT public.lab_denied('SELECT neroxa_promissao_transport.review_customer_signature(public.lab_owner_claims()||''{"exp":1}'',public.lab_cid(),public.lab_org(),''{}'')');
DO $$ DECLARE r jsonb; payload jsonb; signed jsonb; BEGIN
 r:=neroxa_promissao_transport.review_customer_signature(public.lab_owner_claims(),public.lab_cid(),public.lab_org(),'{}');
 IF r->'signingAvailable' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'CUSTOMER_REVIEW_FAILED'; END IF;
 payload:=jsonb_build_object('expected',r->'document','name','Synthetic Owner','confirmed',true);
 BEGIN PERFORM neroxa_promissao_transport.sign_customer_contract(public.lab_owner_claims(),public.lab_cid(),public.lab_org(),payload||'{"confirmed":false}'); RAISE EXCEPTION 'CONFIRMATION_BYPASS' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_promissao_transport.sign_customer_contract(public.lab_owner_claims(),public.lab_cid(),public.lab_org(),payload||'{"expected":{}}'); RAISE EXCEPTION 'PACKET_BYPASS' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 signed:=neroxa_promissao_transport.sign_customer_contract(public.lab_owner_claims(),public.lab_cid(),public.lab_org(),payload);
 IF signed->>'signature_status' IS DISTINCT FROM 'PENDING_NEROXA' OR signed->>'party' IS DISTINCT FROM 'CUSTOMER'
 OR signed IS DISTINCT FROM neroxa_promissao_transport.sign_customer_contract(public.lab_owner_claims(),public.lab_cid(),public.lab_org(),payload)
 THEN RAISE EXCEPTION 'CUSTOMER_SIGNATURE_RECEIPT_FAILED'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
UPDATE neroxa_preacceptance.signature_stage_authorizations SET revoked_at=now() WHERE stage='PROVIDER';
SET SESSION AUTHORIZATION neroxa_promissao_runtime;
SELECT public.lab_denied('SELECT neroxa_promissao_transport.review_provider_signature(public.fixture_claims(),public.lab_cid(),public.lab_org(),''{}'')');
RESET SESSION AUTHORIZATION;
UPDATE neroxa_preacceptance.signature_stage_authorizations SET revoked_at=NULL WHERE stage='PROVIDER';
SET SESSION AUTHORIZATION neroxa_promissao_runtime;
DO $$ DECLARE r jsonb; payload jsonb; signed jsonb; BEGIN
 r:=neroxa_promissao_transport.review_provider_signature(public.fixture_claims(),public.lab_cid(),public.lab_org(),'{}');
 IF r->'signingAvailable' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'PROVIDER_REVIEW_FAILED'; END IF;
 payload:=jsonb_build_object('expected',r->'document','name','Synthetic Provider','signerRole','Responsible','confirmed',true);
 BEGIN PERFORM neroxa_promissao_transport.sign_provider_contract(public.fixture_claims(),public.lab_cid(),public.lab_org(),payload||'{"name":"Wrong Signer"}'); RAISE EXCEPTION 'NAME_BYPASS' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 signed:=neroxa_promissao_transport.sign_provider_contract(public.fixture_claims(),public.lab_cid(),public.lab_org(),payload);
 IF signed->>'signature_status' IS DISTINCT FROM 'SIGNED' OR signed->>'party' IS DISTINCT FROM 'NEROXA'
 OR signed->'billing_started' IS DISTINCT FROM 'false'::jsonb
 OR signed IS DISTINCT FROM neroxa_promissao_transport.sign_provider_contract(public.fixture_claims(),public.lab_cid(),public.lab_org(),payload)
 THEN RAISE EXCEPTION 'PROVIDER_SIGNATURE_RECEIPT_FAILED'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM public.neroxa_contracts)<>1
 OR (SELECT count(*) FROM public.neroxa_contract_signatures)<>2
 OR (SELECT count(*) FROM neroxa_preacceptance.contract_instruments)<>1
 OR (SELECT count(*) FROM neroxa_preacceptance.contract_packets)<>1
 OR (SELECT count(*) FROM public.neroxa_audit_logs)<>5
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_contracts c WHERE c.id=public.lab_cid() AND c.status='DRAFT' AND c.signature_status='SIGNED'
 AND c.setup_value=149.90 AND c.recurring_value=99.90 AND c.customer_signed_at IS NOT NULL AND c.neroxa_signed_at IS NOT NULL)
 OR EXISTS(SELECT 1 FROM public.neroxa_plans WHERE active) OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions)
 OR EXISTS(SELECT 1 FROM public.neroxa_system_instances) OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
 THEN RAISE EXCEPTION 'BILATERAL_BOUNDARY_FAILED'; END IF;
 BEGIN UPDATE public.neroxa_contracts SET status='ACTIVE'; RAISE EXCEPTION 'ACTIVATION_BYPASS' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE public.neroxa_contracts SET recurring_value=1; RAISE EXCEPTION 'PRICE_BYPASS' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO public.neroxa_subscriptions(plan_id) VALUES('50000000-0000-4000-8000-000000000001'); RAISE EXCEPTION 'SUBSCRIPTION_BYPASS' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO public.neroxa_system_instances(plan_id) VALUES('50000000-0000-4000-8000-000000000001'); RAISE EXCEPTION 'INSTANCE_BYPASS' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
\echo PROMISSAO_SIGNATURE_COMPOSITION_FOCUSED_PASS
