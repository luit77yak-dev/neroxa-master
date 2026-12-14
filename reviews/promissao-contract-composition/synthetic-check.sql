-- Fixture only. Audit persistent side effects and scoped receipt in the SQL layer.
\set ON_ERROR_STOP on
BEGIN;
DO $guard$
BEGIN
 IF inet_server_addr() IS NOT NULL OR current_setting('port') <> '55438'
 OR NOT EXISTS (SELECT FROM pg_roles WHERE rolname='fixture_checkout_writer')
 OR NOT EXISTS(SELECT FROM neroxa_promissao_contract_review.lease WHERE approval_reference='synthetic-test-only')
 THEN RAISE EXCEPTION 'SYNTHETIC_FIXTURE_REQUIRED'; END IF;
END $guard$;
SELECT proposal_id AS pid,client_id AS org,
 jsonb_build_object('sub',operator_id,'session_id',session_id,'aal','aal2','role','authenticated','aud','authenticated',
  'iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1','exp',floor(extract(epoch FROM now()))+1800) AS claims
FROM neroxa_promissao_contract_review.lease \gset

SELECT count(*) AS audits FROM public.neroxa_audit_logs \gset
SET SESSION AUTHORIZATION neroxa_promissao_runtime;
SELECT set_config('lab.claims',:'claims',true),set_config('lab.pid',:'pid',true),set_config('lab.org',:'org',true) \gset
SELECT set_config('request.jwt.claims','{}',true) AS prior \gset
DO $proof$
DECLARE p uuid:=current_setting('lab.pid')::uuid; o uuid:=current_setting('lab.org')::uuid;
 j jsonb:=current_setting('lab.claims')::jsonb; r jsonb;
BEGIN
 r:=neroxa_promissao_contract_review.prepare(j,p,o);
 IF r IS DISTINCT FROM neroxa_promissao_contract_review.prepare(j,p,o)
 OR r->>'setup_cents' IS DISTINCT FROM '14990' OR r->>'monthly_cents' IS DISTINCT FROM '9990'
 OR r->>'monthly_due' IS DISTINCT FROM 'AFTER_EXPRESS_OPERATIONAL_ACCEPTANCE'
 OR current_setting('request.jwt.claims') IS DISTINCT FROM '{}'
 THEN RAISE EXCEPTION 'SYNTHETIC_RECEIPT_DIFFERENCE'; END IF;
 BEGIN
  PERFORM neroxa_promissao_contract_review.prepare(j,p,p);
  RAISE EXCEPTION 'SYNTHETIC_WRONG_TENANT_ALLOWED';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM neroxa_promissao_contract_review.prepare(j || jsonb_build_object('session_id',p),p,o);
  RAISE EXCEPTION 'SYNTHETIC_WRONG_SESSION_ALLOWED';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM neroxa_promissao_contract_review.prepare(j || '{"exp":1}'::jsonb,p,o);
  RAISE EXCEPTION 'SYNTHETIC_EXPIRED_SESSION_ALLOWED';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  DELETE FROM public.neroxa_proposals WHERE id=p;
  RAISE EXCEPTION 'SYNTHETIC_DIRECT_WRITE_ALLOWED';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $proof$;
RESET SESSION AUTHORIZATION;
SELECT NOT EXISTS (SELECT FROM public.neroxa_contracts WHERE proposal_id=:'pid')
 AND NOT EXISTS (SELECT FROM public.neroxa_subscriptions WHERE organization_id=:'org')
 AND NOT EXISTS (SELECT FROM public.neroxa_system_instances WHERE organization_id=:'org')
 AND NOT EXISTS (SELECT FROM public.neroxa_billing_records WHERE organization_id=:'org')
 AND (SELECT count(*) FROM public.neroxa_audit_logs)=:'audits'::bigint
 AND NOT has_function_privilege('neroxa_promissao_owner_runtime','neroxa_promissao_contract_review.prepare(jsonb,uuid,uuid)','EXECUTE')
 AND NOT has_function_privilege('neroxa_promissao_runtime','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 AS side_effects_absent \gset
\if :side_effects_absent
\echo SCOPED_CONTRACT_REVIEW_NO_SIDE_EFFECTS_PASS
\else
SELECT 1/0;
\endif
ROLLBACK;
