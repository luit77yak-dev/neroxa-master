-- HOLD: service-only commercial bridge. No public/browser execution.
-- Caller is the existing authenticated Master server, not a browser.
-- Verified claims are supplied by that trusted server; never by the browser.
-- Independent authorization of the exact issued packet and two named parties.
-- HOLD: empty by default. No API for creating or modifying approvals.
CREATE TABLE neroxa_preacceptance.signature_authorizations(
 contract_id uuid PRIMARY KEY REFERENCES public.neroxa_contracts(id) ON DELETE RESTRICT,
 document jsonb NOT NULL CHECK(jsonb_typeof(document)='object'),
 customer_id uuid NOT NULL REFERENCES auth.users(id),
 provider_id uuid NOT NULL REFERENCES auth.users(id),
 customer_name text NOT NULL CHECK(length(btrim(customer_name)) BETWEEN 3 AND 300),
 provider_name text NOT NULL CHECK(length(btrim(provider_name)) BETWEEN 3 AND 300),
 provider_role text NOT NULL CHECK(length(btrim(provider_role)) BETWEEN 2 AND 100),
 review_reference text NOT NULL CHECK(length(btrim(review_reference)) BETWEEN 3 AND 300),
 expires_at timestamptz NOT NULL,
 revoked_at timestamptz,
 CHECK(customer_id<>provider_id)
);
ALTER TABLE neroxa_preacceptance.signature_authorizations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_preacceptance.signature_authorizations FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION neroxa_preacceptance.signature_authorized(
 cid uuid, expected jsonb, party text, signer_name text, signer_role text, writing boolean
) RETURNS boolean
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $gate$
DECLARE u uuid; c public.neroxa_contracts; a neroxa_preacceptance.signature_authorizations;
 packet neroxa_preacceptance.contract_packets;
BEGIN
 IF auth.jwt()->>'aal' IS DISTINCT FROM 'aal2' OR party IS NULL OR party NOT IN ('CUSTOMER','NEROXA')
 OR writing IS NULL OR expected IS NULL THEN RETURN false; END IF;
 u:=neroxa_preacceptance.actor();
 IF writing THEN
  SELECT * INTO c FROM public.neroxa_contracts WHERE id=cid FOR UPDATE;
 ELSE
  SELECT * INTO c FROM public.neroxa_contracts WHERE id=cid FOR SHARE;
 END IF;
 IF NOT FOUND OR c.status IS DISTINCT FROM 'DRAFT' THEN RETURN false; END IF;
 SELECT * INTO packet FROM neroxa_preacceptance.contract_packets WHERE contract_id=cid FOR SHARE;
 IF NOT FOUND OR packet.document IS DISTINCT FROM expected THEN RETURN false; END IF;
 SELECT * INTO a FROM neroxa_preacceptance.signature_authorizations WHERE contract_id=cid FOR SHARE;
 IF NOT FOUND OR a.revoked_at IS NOT NULL OR a.expires_at<=clock_timestamp()
 OR a.document IS DISTINCT FROM expected THEN RETURN false; END IF;
 IF party='CUSTOMER' THEN
  IF u IS DISTINCT FROM a.customer_id OR (writing AND btrim(signer_name) IS DISTINCT FROM a.customer_name)
  THEN RETURN false; END IF;
  IF neroxa_preacceptance.customer_actor(c.client_id) IS DISTINCT FROM u THEN RETURN false; END IF;
  RETURN c.signature_status='PENDING_CUSTOMER' OR
   (writing AND packet.customer_by=u AND c.signature_status IN ('PENDING_NEROXA','SIGNED'));
 ELSE
  IF u IS DISTINCT FROM a.provider_id OR packet.customer_by IS DISTINCT FROM a.customer_id
  OR (writing AND (btrim(signer_name) IS DISTINCT FROM a.provider_name OR btrim(signer_role) IS DISTINCT FROM a.provider_role))
  THEN RETURN false; END IF;
  IF neroxa_preacceptance.platform_actor() IS DISTINCT FROM u THEN RETURN false; END IF;
  RETURN c.signature_status='PENDING_NEROXA' OR
   (writing AND packet.neroxa_by=u AND c.signature_status='SIGNED');
 END IF;
END $gate$;
REVOKE ALL ON FUNCTION neroxa_preacceptance.signature_authorized(uuid,jsonb,text,text,text,boolean) FROM PUBLIC,anon,authenticated,service_role;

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
   WHEN 'review_contract' THEN
    result:=neroxa_preacceptance.review_contract(p_id);
    result:=jsonb_build_object('document',result,'signingAvailable',coalesce(neroxa_preacceptance.signature_authorized(p_id,result,'CUSTOMER',NULL,NULL,false),false));
   WHEN 'review_provider_contract' THEN
    PERFORM neroxa_preacceptance.platform_actor();
    SELECT document INTO STRICT result FROM neroxa_preacceptance.contract_packets WHERE contract_id=p_id;
    IF result IS DISTINCT FROM neroxa_preacceptance.contract_document(p_id) THEN RAISE EXCEPTION 'CONTRACT_PACKET_CONFLICT'; END IF;
    result:=jsonb_build_object('document',result,'signingAvailable',coalesce(neroxa_preacceptance.signature_authorized(p_id,result,'NEROXA',NULL,NULL,false),false));
   WHEN 'customer_sign' THEN
    IF neroxa_preacceptance.signature_authorized(p_id,p_payload->'expected','CUSTOMER',p_payload->>'name',NULL,true) IS DISTINCT FROM true
    THEN RAISE EXCEPTION 'SIGNATURE_AUTHORIZATION_REQUIRED' USING ERRCODE='42501'; END IF;
    PERFORM neroxa_preacceptance.customer_sign(p_id,p_payload->'expected',p_payload->>'name',p_payload->'confirmed'='true'::jsonb);
    result:=jsonb_build_object('ok',true);
   WHEN 'provider_sign' THEN
    IF neroxa_preacceptance.signature_authorized(p_id,p_payload->'expected','NEROXA',p_payload->>'name',p_payload->>'signerRole',true) IS DISTINCT FROM true
    THEN RAISE EXCEPTION 'SIGNATURE_AUTHORIZATION_REQUIRED' USING ERRCODE='42501'; END IF;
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
