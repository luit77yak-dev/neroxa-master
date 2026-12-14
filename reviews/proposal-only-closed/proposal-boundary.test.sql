BEGIN;
-- The closed runtime must deny execution before any fixture-only grants.
DO $closed$
BEGIN
 IF has_function_privilege('service_role','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('authenticated','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.negotiated_draft_authorizations)
 THEN RAISE EXCEPTION 'RUNTIME_NOT_CLOSED'; END IF;
END $closed$;

ALTER TABLE public.neroxa_proposals ALTER COLUMN updated_at SET DEFAULT now();
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
 $$SELECT (nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub')::uuid$$;
CREATE OR REPLACE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS
 $$SELECT nullif(current_setting('request.jwt.claims',true),'')::jsonb$$;
GRANT EXECUTE ON FUNCTION public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb) TO service_role;

DO $flow$
DECLARE
 pid uuid; capability text; status text; draft jsonb; doc jsonb;
 admin jsonb := jsonb_build_object('sub','10000000-0000-4000-8000-000000000001','session_id',
 '20000000-0000-4000-8000-000000000001','role','authenticated','aud','authenticated',
 'iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1','aal','aal2',
 'exp',floor(extract(epoch FROM clock_timestamp())+3600)::bigint);
 owner_claims jsonb := admin || '{"sub":"10000000-0000-4000-8000-000000000002","session_id":"20000000-0000-4000-8000-000000000002"}'::jsonb;
BEGIN
 FOREACH status IN ARRAY ARRAY['SENT','ACCEPTED','REJECTED'] LOOP
  pid:=gen_random_uuid();
  capability:=encode(sha256(convert_to(pid::text,'UTF8')),'hex');
  INSERT INTO neroxa_preacceptance.negotiated_draft_authorizations
  SELECT pid,'30000000-0000-4000-8000-000000000001',id,'10000000-0000-4000-8000-000000000002',
   '10000000-0000-4000-8000-000000000001','FIXTURE ONLY',current_date+1,now()+interval '1 hour',NULL
  FROM public.neroxa_plans WHERE slug='food-personalizado';
  SET LOCAL ROLE service_role;
  draft:=public.neroxa_custom_commercial_dispatch_v1(admin,'create_proposal_draft',pid,'{}');
  IF (draft->>'setup_value')::numeric IS DISTINCT FROM 149.90
   OR (draft->>'recurring_value')::numeric IS DISTINCT FROM 99.90
  THEN RAISE EXCEPTION 'TERMS_CHANGED'; END IF;
  PERFORM public.neroxa_custom_commercial_dispatch_v1(admin,'send_proposal',pid,'{}');
  doc:=public.neroxa_custom_commercial_dispatch_v1(owner_claims,'review_proposal',pid,'{}');
  IF doc->>'recurring_start' IS DISTINCT FROM 'AFTER_DOCUMENTED_OPERATIONAL_ACCEPTANCE'
  THEN RAISE EXCEPTION 'OPERATIONAL_ACCEPTANCE_MISSING'; END IF;
  IF status<>'SENT' THEN
   PERFORM public.neroxa_custom_commercial_dispatch_v1(owner_claims,'decide_proposal',pid,
    jsonb_build_object('expected',doc,'confirmed',true,'decision',status));
  END IF;
  RESET ROLE;

  -- Simulate a capability preserved from before the fence.
  INSERT INTO private.neroxa_customer_links_v1(kind,resource_id,organization_id,resource_version,token_hash,expires_at)
  VALUES('proposal',pid,'30000000-0000-4000-8000-000000000001',1,sha256(convert_to(capability,'UTF8')),now()+interval '1 hour');
  PERFORM set_config('request.jwt.claims',admin::text,true);
  SET LOCAL ROLE neroxa_commercial_master_runtime;
  IF status='SENT' THEN
   BEGIN
    PERFORM private.neroxa_issue_customer_link_v1('proposal',jsonb_build_object('id',pid));
    RAISE EXCEPTION 'CUSTOM_CAPABILITY_ISSUED' USING ERRCODE='P0002';
   EXCEPTION WHEN insufficient_privilege THEN
    IF SQLERRM <> 'Proposal unavailable' THEN RAISE; END IF;
   END;
  END IF;
  BEGIN
   PERFORM private.neroxa_customer_link_v1('proposal',jsonb_build_object('token',capability));
   RAISE EXCEPTION 'CUSTOM_CAPABILITY_READ' USING ERRCODE='P0002';
  EXCEPTION WHEN insufficient_privilege THEN
   IF SQLERRM <> 'Proposal unavailable' THEN RAISE; END IF;
  END;
  BEGIN
   PERFORM private.neroxa_customer_link_v1('respond',jsonb_build_object('token',capability,'action','REJECTED'));
   RAISE EXCEPTION 'CUSTOM_CAPABILITY_RESPONSE' USING ERRCODE='P0002';
  EXCEPTION WHEN insufficient_privilege THEN
   IF SQLERRM <> 'Proposal unavailable' THEN RAISE; END IF;
  END;
  RESET ROLE;
  IF (SELECT p.status FROM public.neroxa_proposals p WHERE p.id=pid) IS DISTINCT FROM status
  OR EXISTS(SELECT 1 FROM private.neroxa_customer_links_v1 WHERE resource_id=pid AND consumed_at IS NOT NULL)
  OR EXISTS(SELECT 1 FROM public.neroxa_contracts WHERE proposal_id=pid)
  OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
  THEN RAISE EXCEPTION 'CUSTOM_BOUNDARY_SIDE_EFFECT'; END IF;
 END LOOP;
END $flow$;
ROLLBACK;
\echo CUSTOM_LEGACY_CAPABILITIES_DENIED_PASS
