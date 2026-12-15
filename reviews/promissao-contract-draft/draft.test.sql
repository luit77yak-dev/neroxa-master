-- Isolated fixture only. Synthetic claims and grants NEVER go to production.
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM neroxa_preacceptance.contract_draft_authorizations)
 OR has_function_privilege('anon','neroxa_preacceptance.create_contract_draft_v1(jsonb,uuid,uuid)','EXECUTE')
 OR has_function_privilege('authenticated','neroxa_preacceptance.create_contract_draft_v1(jsonb,uuid,uuid)','EXECUTE')
 OR has_function_privilege('service_role','neroxa_preacceptance.create_contract_draft_v1(jsonb,uuid,uuid)','EXECUTE')
 OR has_function_privilege('neroxa_promissao_runtime','neroxa_preacceptance.create_contract_draft_v1(jsonb,uuid,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'INSTALL_NOT_CLOSED'; END IF;
END $$;
GRANT USAGE ON SCHEMA neroxa_preacceptance TO neroxa_promissao_runtime;
GRANT EXECUTE ON FUNCTION neroxa_preacceptance.create_contract_draft_v1(jsonb,uuid,uuid) TO neroxa_promissao_runtime;
CREATE FUNCTION public.fixture_claims() RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('sub','10000000-0000-4000-8000-000000000001','session_id','20000000-0000-4000-8000-000000000001','role','authenticated','aud','authenticated','iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1','aal','aal2','exp',floor(extract(epoch FROM clock_timestamp())+3600)::bigint)
$$;
CREATE FUNCTION public.fixture_deny(claims jsonb,pid uuid DEFAULT '60000000-0000-4000-8000-000000000001',org uuid DEFAULT '30000000-0000-4000-8000-000000000001') RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 PERFORM neroxa_preacceptance.create_contract_draft_v1(claims,pid,org);
 RAISE EXCEPTION 'FIXTURE_UNEXPECTED_AUTHORIZATION' USING ERRCODE='P0002';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END $$;
SET SESSION AUTHORIZATION neroxa_promissao_runtime;
SELECT public.fixture_deny(public.fixture_claims());
RESET SESSION AUTHORIZATION;
INSERT INTO neroxa_preacceptance.contract_draft_authorizations
VALUES('60000000-0000-4000-8000-000000000001','70000000-0000-4000-8000-000000000099','30000000-0000-4000-8000-000000000001',
 '10000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001',
 neroxa_preacceptance.proposal_document('60000000-0000-4000-8000-000000000001'),'SYNTHETIC ONLY',now()-interval '1 minute',now()+interval '1 hour',NULL);

SET SESSION AUTHORIZATION neroxa_promissao_runtime;
SELECT public.fixture_deny(public.fixture_claims()||'{"aal":"aal1"}');
SELECT public.fixture_deny(public.fixture_claims()||'{"session_id":"20000000-0000-4000-8000-000000000003"}');
SELECT public.fixture_deny(public.fixture_claims()||'{"sub":"10000000-0000-4000-8000-000000000002","session_id":"20000000-0000-4000-8000-000000000002"}');
SELECT public.fixture_deny(public.fixture_claims()||'{"exp":1}');
SELECT public.fixture_deny(public.fixture_claims(),'60000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000002');
SELECT public.fixture_deny(public.fixture_claims(),'60000000-0000-4000-8000-000000000002');
RESET SESSION AUTHORIZATION;
UPDATE neroxa_preacceptance.contract_draft_authorizations SET revoked_at=now();
SET SESSION AUTHORIZATION neroxa_promissao_runtime;
SELECT public.fixture_deny(public.fixture_claims());
RESET SESSION AUTHORIZATION;
UPDATE neroxa_preacceptance.contract_draft_authorizations SET revoked_at=NULL,starts_at=now()-interval '2 hours',expires_at=now()-interval '1 hour';
SET SESSION AUTHORIZATION neroxa_promissao_runtime;
SELECT public.fixture_deny(public.fixture_claims());
RESET SESSION AUTHORIZATION;
UPDATE neroxa_preacceptance.contract_draft_authorizations SET starts_at=now()-interval '1 minute',expires_at=now()+interval '1 hour',document='{}';
SET SESSION AUTHORIZATION neroxa_promissao_runtime;
SELECT public.fixture_deny(public.fixture_claims());
RESET SESSION AUTHORIZATION;
UPDATE neroxa_preacceptance.contract_draft_authorizations SET document=neroxa_preacceptance.proposal_document(proposal_id);
UPDATE auth.sessions SET not_after=now()-interval '1 second' WHERE id='20000000-0000-4000-8000-000000000001';
SET SESSION AUTHORIZATION neroxa_promissao_runtime;
SELECT public.fixture_deny(public.fixture_claims());
RESET SESSION AUTHORIZATION;
UPDATE auth.sessions SET not_after=NULL WHERE id='20000000-0000-4000-8000-000000000001';
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM public.neroxa_contracts) OR EXISTS(SELECT 1 FROM public.neroxa_audit_logs)
 THEN RAISE EXCEPTION 'DENIAL_SIDE_EFFECT'; END IF;
END $$;

SET SESSION AUTHORIZATION neroxa_promissao_runtime;
DO $test$
DECLARE c jsonb;
BEGIN
 c:=neroxa_preacceptance.create_contract_draft_v1(public.fixture_claims(),'60000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001');
 IF c->>'id' IS DISTINCT FROM '70000000-0000-4000-8000-000000000099' OR c->>'status' IS DISTINCT FROM 'DRAFT'
 OR c->>'signature_status' IS DISTINCT FROM 'NOT_SENT' OR c->'billing_started' IS DISTINCT FROM 'false'::jsonb
 OR c IS DISTINCT FROM neroxa_preacceptance.create_contract_draft_v1(public.fixture_claims(),'60000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001')
 THEN RAISE EXCEPTION 'DRAFT_RECEIPT_MISMATCH'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
DO $test$
BEGIN
 IF (SELECT count(*) FROM public.neroxa_contracts)<>1 OR (SELECT count(*) FROM public.neroxa_audit_logs)<>1
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_contracts c JOIN public.neroxa_proposals p ON p.id=c.proposal_id WHERE c.recurring_value=p.recurring_value AND c.setup_value=p.setup_value AND c.custom_scope=p.custom_scope AND c.signature_status='NOT_SENT' AND c.status='DRAFT' AND c.issued_at IS NULL)
 OR EXISTS(SELECT 1 FROM public.neroxa_plans WHERE active)
 OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions)
 OR EXISTS(SELECT 1 FROM public.neroxa_system_instances)
 OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
 THEN RAISE EXCEPTION 'DRAFT_BOUNDARY_FAILED'; END IF;
 BEGIN UPDATE public.neroxa_contracts SET signature_status='PENDING_CUSTOMER'; RAISE EXCEPTION 'ISSUANCE_OPEN' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN DELETE FROM public.neroxa_contracts; RAISE EXCEPTION 'DELETE_OPEN' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO public.neroxa_subscriptions(plan_id) VALUES('50000000-0000-4000-8000-000000000001'); RAISE EXCEPTION 'SUBSCRIPTION_OPEN' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO public.neroxa_system_instances(plan_id) VALUES('50000000-0000-4000-8000-000000000001'); RAISE EXCEPTION 'INSTANCE_OPEN' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
\echo CONTRACT_DRAFT_FOCUSED_FIXTURE_PASS
