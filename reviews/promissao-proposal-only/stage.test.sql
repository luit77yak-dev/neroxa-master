-- Disposable database only. No actual identities or production grants.
-- Replace synthetic auth helpers to consume the same claims as the real dispatcher.
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$SELECT (nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub')::uuid$$;
CREATE OR REPLACE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$SELECT nullif(current_setting('request.jwt.claims',true),'')::jsonb$$;
ALTER TABLE public.neroxa_proposals ADD COLUMN IF NOT EXISTS sent_at timestamptz;
CREATE TEMP TABLE stage_lab AS
SELECT '61000000-0000-4000-8000-000000000099'::uuid AS pid,id AS plan_id FROM public.neroxa_plans WHERE slug='food-personalizado';
INSERT INTO neroxa_preacceptance.negotiated_draft_authorizations(proposal_id,client_id,plan_id,owner_id,actor_id,review_reference,valid_until,expires_at)
SELECT pid,'30000000-0000-4000-8000-000000000001',plan_id,'10000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','SYNTHETIC ONLY',current_date+1,clock_timestamp()+interval '1 hour' FROM stage_lab;
DO $closed$
BEGIN
 IF has_function_privilege('service_role','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('authenticated','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('anon','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'STAGE_RUNTIME_NOT_CLOSED'; END IF;
END $closed$;
-- Temporary grant applies ONLY inside this disposable fixture; rolled back.
GRANT EXECUTE ON FUNCTION public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb) TO service_role;
SET LOCAL ROLE service_role;
DO $flow$
DECLARE pid uuid:='61000000-0000-4000-8000-000000000099'; admin jsonb; owner jsonb; foreign_owner jsonb; d jsonb; receipt jsonb;
BEGIN
 admin:=jsonb_build_object('sub','10000000-0000-4000-8000-000000000001','session_id','20000000-0000-4000-8000-000000000001','role','authenticated','aud','authenticated','iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1','aal','aal2','exp',floor(extract(epoch FROM clock_timestamp())+3600)::bigint);
 owner:=admin||'{"sub":"10000000-0000-4000-8000-000000000002","session_id":"20000000-0000-4000-8000-000000000002"}'::jsonb;
 foreign_owner:=admin||'{"sub":"10000000-0000-4000-8000-000000000003","session_id":"20000000-0000-4000-8000-000000000003"}'::jsonb;
 BEGIN
  PERFORM public.neroxa_custom_commercial_dispatch_v1(admin,'create_proposal_draft',gen_random_uuid(),'{}');
  RAISE EXCEPTION 'UNAUTHORIZED_DRAFT' USING ERRCODE='P0002';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM public.neroxa_custom_commercial_dispatch_v1(admin||'{"aal":"aal1"}','create_proposal_draft',pid,'{}');
  RAISE EXCEPTION 'AAL1_DRAFT' USING ERRCODE='P0002';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 d:=public.neroxa_custom_commercial_dispatch_v1(admin,'create_proposal_draft',pid,'{}');
 IF d->>'status'<>'DRAFT' OR d->>'recurring_value'<>'99.90' OR (d->>'setup_value')::numeric<>149.90 OR d->'billing_started'<>'false'::jsonb THEN
  RAISE EXCEPTION 'DRAFT_MISMATCH: %',d; END IF;
 IF d IS DISTINCT FROM public.neroxa_custom_commercial_dispatch_v1(admin,'create_proposal_draft',pid,'{}') THEN RAISE EXCEPTION 'DRAFT_IDEMPOTENCY'; END IF;
 BEGIN
  PERFORM public.neroxa_custom_commercial_dispatch_v1(owner,'send_proposal',pid,'{}');
  RAISE EXCEPTION 'OWNER_SEND' USING ERRCODE='P0002';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 receipt:=public.neroxa_custom_commercial_dispatch_v1(admin,'send_proposal',pid,'{}');
 IF receipt->>'status'<>'SENT' OR receipt->'billing_started'<>'false'::jsonb THEN RAISE EXCEPTION 'SEND_MISMATCH'; END IF;
 BEGIN
  PERFORM public.neroxa_custom_commercial_dispatch_v1(foreign_owner,'review_proposal',pid,'{}');
  RAISE EXCEPTION 'CROSS_TENANT_REVIEW' USING ERRCODE='P0002';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 d:=public.neroxa_custom_commercial_dispatch_v1(owner,'review_proposal',pid,'{}');
 IF (d->>'recurring')::numeric<>99.90 OR (d->>'setup')::numeric<>149.90 OR d->>'recurring_start'<>'AFTER_DOCUMENTED_OPERATIONAL_ACCEPTANCE' THEN RAISE EXCEPTION 'DOCUMENT_MISMATCH'; END IF;
 receipt:=public.neroxa_custom_commercial_dispatch_v1(owner,'decide_proposal',pid,jsonb_build_object('expected',d,'decision','ACCEPTED','confirmed',true));
 IF receipt->'ok'<>'true'::jsonb THEN RAISE EXCEPTION 'DECISION_MISMATCH'; END IF;
 BEGIN
  PERFORM public.neroxa_custom_commercial_dispatch_v1(admin,'issue_contract',pid,'{}');
  RAISE EXCEPTION 'CONTRACT_ACTION_ALLOWED' USING ERRCODE='P0002';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $flow$;
RESET ROLE;
DO $legacy_token$
DECLARE t uuid;
BEGIN
 SELECT public_token INTO STRICT t FROM public.neroxa_proposals WHERE id='61000000-0000-4000-8000-000000000099';
 IF public.get_neroxa_public_proposal(t) IS NOT NULL THEN RAISE EXCEPTION 'CUSTOM_PUBLIC_TOKEN_LEAK'; END IF;
 BEGIN
  PERFORM public.respond_neroxa_public_proposal(t,'REJECTED');
  RAISE EXCEPTION 'CUSTOM_PUBLIC_TOKEN_RESPONSE' USING ERRCODE='P0002';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Proposta não encontrada.' THEN RAISE; END IF; END;
END $legacy_token$;
DO $verify$
DECLARE p uuid; plan uuid;
BEGIN
 SELECT pid,plan_id INTO STRICT p,plan FROM stage_lab;
 IF (SELECT status FROM public.neroxa_proposals WHERE id=p) IS DISTINCT FROM 'ACCEPTED'
 OR (SELECT count(*) FROM neroxa_preacceptance.proposal_decisions WHERE proposal_id=p AND decision='ACCEPTED')<>1
 OR EXISTS(SELECT 1 FROM public.neroxa_plans WHERE id=plan AND active)
 OR EXISTS(SELECT 1 FROM public.neroxa_contracts WHERE plan_id=plan)
 OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE plan_id=plan)
 OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
 OR EXISTS(SELECT 1 FROM public.neroxa_system_instances WHERE plan_id=plan)
 THEN RAISE EXCEPTION 'PROPOSAL_ONLY_BOUNDARY'; END IF;
 BEGIN
  UPDATE public.neroxa_plans SET active=true WHERE id=plan;
  RAISE EXCEPTION 'PLAN_ACTIVATED' USING ERRCODE='P0002';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  UPDATE public.neroxa_proposals SET notes='tamper' WHERE id=p;
  RAISE EXCEPTION 'DIRECT_WRITE_ALLOWED' USING ERRCODE='P0002';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  UPDATE public.neroxa_contracts SET plan_id=plan WHERE id='70000000-0000-4000-8000-000000000002';
  RAISE EXCEPTION 'LEGACY_CONTRACT_REASSIGNED' USING ERRCODE='P0002';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $verify$;
ROLLBACK;
DO $rollback$
BEGIN
 IF to_regnamespace('neroxa_preacceptance') IS NOT NULL OR EXISTS(SELECT 1 FROM public.neroxa_plans WHERE slug='food-personalizado')
 THEN RAISE EXCEPTION 'STAGE_ROLLBACK_INCOMPLETE'; END IF;
END $rollback$;
\echo PROMISSAO_PROPOSAL_ONLY_SYNTHETIC_PASS
