-- HOLD: service-only commercial bridge. No public/browser execution.
-- Caller is the existing authenticated Master server, not a browser.
-- Verified claims are supplied by that trusted server; never by the browser.
CREATE FUNCTION public.neroxa_custom_commercial_dispatch_v1(p_claims jsonb,p_action text,p_id uuid,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE prior text; result jsonb; u uuid;
BEGIN
 IF current_setting('role',true) IS DISTINCT FROM 'service_role' THEN
  RAISE EXCEPTION 'COMMERCIAL_SERVER_REQUIRED' USING ERRCODE='42501';
 END IF;
 IF p_id IS NULL OR jsonb_typeof(p_claims) IS DISTINCT FROM 'object' OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
 OR octet_length(p_claims::text)>4096 OR octet_length(p_payload::text)>65536
 OR p_claims->>'role' IS DISTINCT FROM 'authenticated'
 OR p_claims->>'aud' IS DISTINCT FROM 'authenticated'
 OR p_claims->>'iss' IS DISTINCT FROM 'https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1'
 OR coalesce(p_claims->>'sub','') !~ '^[0-9a-fA-F-]{36}$'
 OR (p_claims - ARRAY['sub','session_id','role','aud','iss','aal','exp'])<>'{}'::jsonb
 THEN RAISE EXCEPTION 'COMMERCIAL_SESSION_REQUIRED' USING ERRCODE='42501'; END IF;
 prior:=current_setting('request.jwt.claims',true);
 BEGIN
  PERFORM set_config('request.jwt.claims',p_claims::text,true);
  u:=neroxa_preacceptance.actor();
  IF u IS DISTINCT FROM (p_claims->>'sub')::uuid THEN RAISE EXCEPTION 'COMMERCIAL_SESSION_REQUIRED' USING ERRCODE='42501'; END IF;
  CASE p_action
   WHEN 'review_proposal' THEN result:=neroxa_preacceptance.review_proposal(p_id);
   WHEN 'decide_proposal' THEN
    PERFORM neroxa_preacceptance.decide_proposal(p_id,p_payload->'expected',p_payload->>'decision',p_payload->'confirmed'='true'::jsonb);
    result:=jsonb_build_object('ok',true);
   WHEN 'issue_contract' THEN result:=neroxa_preacceptance.issue_contract(p_id);
   WHEN 'review_contract' THEN result:=neroxa_preacceptance.review_contract(p_id);
   WHEN 'review_provider_contract' THEN
    PERFORM neroxa_preacceptance.platform_actor();
    SELECT document INTO STRICT result FROM neroxa_preacceptance.contract_packets WHERE contract_id=p_id;
    IF result IS DISTINCT FROM neroxa_preacceptance.contract_document(p_id) THEN RAISE EXCEPTION 'CONTRACT_PACKET_CONFLICT'; END IF;
   WHEN 'customer_sign' THEN
    PERFORM neroxa_preacceptance.customer_sign(p_id,p_payload->'expected',p_payload->>'name',p_payload->'confirmed'='true'::jsonb);
    result:=jsonb_build_object('ok',true);
   WHEN 'provider_sign' THEN
    PERFORM neroxa_preacceptance.provider_sign(p_id,p_payload->'expected',p_payload->>'name',p_payload->>'signerRole',p_payload->'confirmed'='true'::jsonb);
    result:=jsonb_build_object('ok',true);
   WHEN 'review_operational' THEN result:=neroxa_preacceptance.operational_document(p_id);
   WHEN 'accept_operational' THEN
    result:=neroxa_preacceptance.confirm_operational_document(p_id,p_payload->'expected',p_payload->'confirmed'='true'::jsonb);
   WHEN 'training_snapshot' THEN result:=neroxa_preacceptance.training_dispatch(p_id,p_action,p_payload);
   WHEN 'training_tv' THEN result:=neroxa_preacceptance.training_dispatch(p_id,p_action,p_payload);
   WHEN 'training_create' THEN result:=neroxa_preacceptance.training_dispatch(p_id,p_action,p_payload);
   WHEN 'training_quote' THEN result:=neroxa_preacceptance.training_dispatch(p_id,p_action,p_payload);
   WHEN 'training_advance' THEN result:=neroxa_preacceptance.training_dispatch(p_id,p_action,p_payload);
   ELSE RAISE EXCEPTION 'COMMERCIAL_ACTION_NOT_ALLOWED' USING ERRCODE='42501';
  END CASE;
  PERFORM set_config('request.jwt.claims',coalesce(prior,''),true);
  RETURN result;
 EXCEPTION WHEN OTHERS THEN
  PERFORM set_config('request.jwt.claims',coalesce(prior,''),true);
  RAISE;
 END;
END $$;
REVOKE ALL ON FUNCTION public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb) TO service_role;
-- No grants to private schema, no generic execution, no billing or admission operation.
