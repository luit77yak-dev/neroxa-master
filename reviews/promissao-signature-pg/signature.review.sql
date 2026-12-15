-- HOLD. Additive candidate after the separately approved draft.review.sql.
-- No actual authorizations, grants, signatures, installation or financial changes.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
SET LOCAL timezone='UTC';

-- Close direct native-RPC session mismatch before any future authenticated grant.
-- NOT NULL additions intentionally refuse installation if historical approval rows exist.
ALTER TABLE neroxa_preacceptance.instrument_registration_approvals
 ADD COLUMN session_id uuid NOT NULL,
 ADD COLUMN starts_at timestamptz NOT NULL,
 ADD CONSTRAINT instrument_registration_window CHECK(expires_at>starts_at AND expires_at<=starts_at+interval '24 hours');
DO $patch$
DECLARE f oid:='public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)'::regprocedure;
 src text; dst text; own oid; acl aclitem[]; cfg text[]; sd boolean;
BEGIN
 SELECT pg_get_functiondef(oid),proowner,proacl,proconfig,prosecdef INTO STRICT src,own,acl,cfg,sd FROM pg_proc WHERE oid=f;
 IF md5(src)<>'8108879554e520375a3b3f0e7f523a0f' THEN RAISE EXCEPTION 'NATIVE_REGISTRATION_PREIMAGE_CHANGED'; END IF;
 dst:=replace(src,$a$ OR a.expires_at<=clock_timestamp() OR a.body_sha256 IS DISTINCT FROM digest$a$,
 $b$ OR clock_timestamp()<a.starts_at OR a.expires_at<=clock_timestamp()
 OR auth.jwt()->>'session_id' IS DISTINCT FROM a.session_id::text
 OR a.body_sha256 IS DISTINCT FROM digest$b$);
 IF dst=src THEN RAISE EXCEPTION 'NATIVE_REGISTRATION_ANCHOR_MISSING'; END IF;
 EXECUTE dst;
 IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND pg_get_functiondef(oid)=dst AND proowner=own AND proacl IS NOT DISTINCT FROM acl AND proconfig IS NOT DISTINCT FROM cfg AND prosecdef=sd)
 THEN RAISE EXCEPTION 'NATIVE_REGISTRATION_METADATA_CHANGED'; END IF;
END $patch$;

CREATE TABLE neroxa_preacceptance.signature_stage_authorizations(
 contract_id uuid REFERENCES public.neroxa_contracts(id) ON DELETE RESTRICT,
 stage text CHECK(stage IN ('ISSUE','CUSTOMER','PROVIDER')),
 client_id uuid NOT NULL REFERENCES public.neroxa_organizations(id),
 proposal_id uuid NOT NULL REFERENCES public.neroxa_proposals(id),
 actor_id uuid NOT NULL REFERENCES auth.users(id),
 session_id uuid NOT NULL,
 customer_id uuid NOT NULL REFERENCES auth.users(id),
 provider_id uuid NOT NULL REFERENCES auth.users(id),
 instrument_sha256 text NOT NULL CHECK(instrument_sha256 ~ '^[a-f0-9]{64}$'),
 expected jsonb NOT NULL CHECK(jsonb_typeof(expected)='object'),
 legal_profile jsonb CHECK(jsonb_typeof(legal_profile)='object'),
 review_reference text NOT NULL CHECK(length(btrim(review_reference)) BETWEEN 3 AND 300),
 starts_at timestamptz NOT NULL,expires_at timestamptz NOT NULL,revoked_at timestamptz,
 PRIMARY KEY(contract_id,stage),
 CHECK(customer_id<>provider_id AND actor_id=CASE WHEN stage='CUSTOMER' THEN customer_id ELSE provider_id END),
 CHECK((stage='ISSUE')=(legal_profile IS NOT NULL)),
 CHECK(expires_at>starts_at AND expires_at<=starts_at+interval '24 hours')
);
ALTER TABLE neroxa_preacceptance.signature_stage_authorizations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_preacceptance.signature_stage_authorizations FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;

CREATE FUNCTION neroxa_preacceptance.signature_stage_authorized(cid uuid,org uuid,op text)
RETURNS neroxa_preacceptance.signature_stage_authorizations
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' SET timezone='UTC' AS $gate$
DECLARE a neroxa_preacceptance.signature_stage_authorizations; c public.neroxa_contracts;
 i neroxa_preacceptance.contract_instruments; packet neroxa_preacceptance.contract_packets; u uuid; profile jsonb; doc jsonb;
BEGIN
 IF current_user<>'postgres' OR current_setting('role',true) IS DISTINCT FROM 'none'
 OR NOT coalesce((op='CUSTOMER' AND session_user='neroxa_promissao_owner_runtime') OR
 (op IN ('ISSUE','PROVIDER') AND session_user='neroxa_promissao_runtime'),false)
 OR auth.jwt()->>'aal' IS DISTINCT FROM 'aal2' OR cid IS NULL OR org IS NULL
 THEN RAISE EXCEPTION 'SIGNATURE_STAGE_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO c FROM public.neroxa_contracts WHERE id=cid FOR UPDATE;
 IF NOT FOUND OR c.status IS DISTINCT FROM 'DRAFT' OR c.client_id IS DISTINCT FROM org
 OR c.version IS DISTINCT FROM 1 OR c.setup_value IS DISTINCT FROM 149.90::numeric
 OR c.recurring_value IS DISTINCT FROM 99.90::numeric OR c.maintenance_value IS NOT NULL
 OR c.custom_scope IS DISTINCT FROM '["assist_textual","catalogo","central","clientes","cozinha","historico","loja","pdv","registro_externo","suporte","tv"]'::jsonb
 THEN RAISE EXCEPTION 'SIGNATURE_STAGE_DENIED' USING ERRCODE='42501'; END IF;
 IF op='CUSTOMER' THEN u:=neroxa_preacceptance.customer_actor(org);
 ELSE u:=neroxa_preacceptance.platform_actor(); END IF;
 SELECT * INTO a FROM neroxa_preacceptance.signature_stage_authorizations WHERE contract_id=cid AND stage=op FOR SHARE;
 IF NOT FOUND OR a.actor_id IS DISTINCT FROM u OR a.client_id IS DISTINCT FROM org OR a.proposal_id IS DISTINCT FROM c.proposal_id
 OR auth.jwt()->>'session_id' IS DISTINCT FROM a.session_id::text OR a.revoked_at IS NOT NULL
 OR clock_timestamp()<a.starts_at OR clock_timestamp()>=a.expires_at
 THEN RAISE EXCEPTION 'SIGNATURE_STAGE_DENIED' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM auth.sessions s JOIN auth.users au ON au.id=s.user_id
 WHERE s.id=a.session_id AND s.user_id=u AND (s.not_after IS NULL OR s.not_after>clock_timestamp())
 AND au.deleted_at IS NULL AND au.email_confirmed_at IS NOT NULL AND (au.banned_until IS NULL OR au.banned_until<=clock_timestamp())
 FOR SHARE OF s,au;
 IF NOT FOUND THEN RAISE EXCEPTION 'SIGNATURE_STAGE_DENIED' USING ERRCODE='42501'; END IF;
 IF op='CUSTOMER' THEN
  PERFORM 1 FROM public.neroxa_organization_members m WHERE m.organization_id=org AND m.user_id=u AND m.active AND m.role='OWNER' FOR SHARE;
 ELSE
  PERFORM 1 FROM public.neroxa_platform_members m WHERE m.user_id=u AND m.active AND m.role IN ('ADMIN','SUPER_ADMIN') FOR SHARE;
 END IF;
 IF NOT FOUND THEN RAISE EXCEPTION 'SIGNATURE_STAGE_DENIED' USING ERRCODE='42501'; END IF;
 doc:=neroxa_preacceptance.proposal_document(c.proposal_id);
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_proposals p JOIN neroxa_preacceptance.proposal_decisions d ON d.proposal_id=p.id
 WHERE p.id=c.proposal_id AND p.status='ACCEPTED' AND p.accepted_at IS NOT NULL AND d.decision='ACCEPTED' AND d.actor_id=a.customer_id AND d.document=doc)
 OR NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.contract_draft_authorizations d WHERE d.contract_id=cid
 AND d.proposal_id=c.proposal_id AND d.client_id=org AND d.owner_id=a.customer_id AND d.actor_id=a.provider_id AND d.document=doc AND d.revoked_at IS NULL)
 THEN RAISE EXCEPTION 'SIGNATURE_STAGE_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO i FROM neroxa_preacceptance.contract_instruments WHERE contract_id=cid FOR SHARE;
 IF NOT FOUND OR i.contract_version IS DISTINCT FROM c.version OR i.proposal_snapshot IS DISTINCT FROM doc
 OR i.body_sha256 IS DISTINCT FROM a.instrument_sha256 OR i.body_sha256 IS DISTINCT FROM encode(sha256(convert_to(i.body,'UTF8')),'hex')
 THEN RAISE EXCEPTION 'SIGNATURE_STAGE_DENIED' USING ERRCODE='42501'; END IF;
 IF op='ISSUE' THEN
  SELECT value INTO profile FROM public.neroxa_platform_settings WHERE key='legal_profile' FOR SHARE;
  IF NOT FOUND OR profile IS DISTINCT FROM a.legal_profile
  THEN RAISE EXCEPTION 'SIGNATURE_STAGE_DENIED' USING ERRCODE='42501'; END IF;
  IF c.signature_status='NOT_SENT' THEN
   IF a.expected IS DISTINCT FROM to_jsonb(c) THEN RAISE EXCEPTION 'SIGNATURE_STAGE_DENIED' USING ERRCODE='42501'; END IF;
  ELSIF c.signature_status='PENDING_CUSTOMER' THEN
   SELECT * INTO packet FROM neroxa_preacceptance.contract_packets WHERE contract_id=cid FOR SHARE;
   IF NOT FOUND OR packet.issued_by IS DISTINCT FROM u OR packet.document IS DISTINCT FROM neroxa_preacceptance.contract_document(cid)
   THEN RAISE EXCEPTION 'SIGNATURE_STAGE_DENIED' USING ERRCODE='42501'; END IF;
  ELSE RAISE EXCEPTION 'SIGNATURE_STAGE_DENIED' USING ERRCODE='42501';
  END IF;
 ELSE
  SELECT * INTO packet FROM neroxa_preacceptance.contract_packets WHERE contract_id=cid FOR SHARE;
  IF NOT FOUND OR c.signature_status NOT IN ('PENDING_CUSTOMER','PENDING_NEROXA','SIGNED')
  OR packet.document IS DISTINCT FROM a.expected OR packet.document IS DISTINCT FROM neroxa_preacceptance.contract_document(cid)
  OR NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.signature_authorizations sa WHERE sa.contract_id=cid AND sa.document=packet.document
   AND sa.customer_id=a.customer_id AND sa.provider_id=a.provider_id AND sa.revoked_at IS NULL AND sa.expires_at>clock_timestamp())
  OR (op='PROVIDER' AND packet.customer_by IS DISTINCT FROM a.customer_id)
  THEN RAISE EXCEPTION 'SIGNATURE_STAGE_DENIED' USING ERRCODE='42501'; END IF;
 END IF;
 RETURN a;
END $gate$;
REVOKE ALL ON FUNCTION neroxa_preacceptance.signature_stage_authorized(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;

-- Called only by the existing SECURITY DEFINER trigger; compare the complete rows.
CREATE FUNCTION neroxa_preacceptance.signature_transition_allowed(oldrow jsonb,newrow jsonb) RETURNS boolean
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' SET timezone='UTC' AS $gate$
DECLARE op text:=current_setting('neroxa_promissao.signature_stage',true);
 a neroxa_preacceptance.signature_stage_authorizations; cid uuid:=(oldrow->>'id')::uuid;
 packet neroxa_preacceptance.contract_packets; allowed text[];
BEGIN
 IF op NOT IN ('ISSUE','CUSTOMER','PROVIDER') OR op IS NULL OR oldrow->>'status' IS DISTINCT FROM 'DRAFT'
 OR newrow->>'status' IS DISTINCT FROM 'DRAFT' THEN RETURN false; END IF;
 a:=neroxa_preacceptance.signature_stage_authorized(cid,(oldrow->>'client_id')::uuid,op);
 IF op='ISSUE' THEN
  allowed:=ARRAY['contract_number','issued_at','signature_status','signature_requested_at','neroxa_entity_type','neroxa_trade_name','neroxa_legal_name','neroxa_tax_id','neroxa_signer_name','neroxa_signer_role'];
  IF oldrow->>'signature_status' IS DISTINCT FROM 'NOT_SENT' OR newrow->>'signature_status' IS DISTINCT FROM 'PENDING_CUSTOMER'
  OR a.expected IS DISTINCT FROM oldrow OR nullif(btrim(newrow->>'contract_number'),'') IS NULL
  OR newrow->>'issued_at' IS NULL OR newrow->>'signature_requested_at' IS NULL
  OR newrow->>'neroxa_entity_type' IS DISTINCT FROM 'INDIVIDUAL'
  OR newrow->>'neroxa_legal_name' IS DISTINCT FROM btrim(a.legal_profile->>'legal_name')
  OR newrow->>'neroxa_tax_id' IS DISTINCT FROM btrim(a.legal_profile->>'tax_id')
  OR newrow->>'neroxa_signer_name' IS DISTINCT FROM btrim(a.legal_profile->>'signer_name')
  OR newrow->>'neroxa_signer_role' IS DISTINCT FROM btrim(a.legal_profile->>'signer_role')
  OR newrow->>'neroxa_trade_name' IS DISTINCT FROM coalesce(nullif(btrim(a.legal_profile->>'trade_name'),''),'Neroxa | Soluções Personalizadas')
  THEN RETURN false; END IF;
 ELSIF op='CUSTOMER' THEN
  allowed:=ARRAY['signature_status','customer_signer_name','customer_signed_at'];
  SELECT * INTO packet FROM neroxa_preacceptance.contract_packets WHERE contract_id=cid;
  IF NOT FOUND OR oldrow->>'signature_status' IS DISTINCT FROM 'PENDING_CUSTOMER' OR newrow->>'signature_status' IS DISTINCT FROM 'PENDING_NEROXA'
  OR packet.customer_by IS DISTINCT FROM a.actor_id OR packet.customer_at IS DISTINCT FROM (newrow->>'customer_signed_at')::timestamptz
  OR NOT EXISTS(SELECT 1 FROM public.neroxa_contract_signatures s WHERE s.contract_id=cid AND s.party='CUSTOMER'
   AND s.signer_user_id=a.actor_id AND s.contract_version=1 AND s.signer_name=newrow->>'customer_signer_name' AND s.signed_at=packet.customer_at)
  THEN RETURN false; END IF;
 ELSE
  allowed:=ARRAY['signature_status','neroxa_signer_user_id','neroxa_signer_name','neroxa_signer_role','neroxa_signed_at','signed_at'];
  SELECT * INTO packet FROM neroxa_preacceptance.contract_packets WHERE contract_id=cid;
  IF NOT FOUND OR oldrow->>'signature_status' IS DISTINCT FROM 'PENDING_NEROXA' OR newrow->>'signature_status' IS DISTINCT FROM 'SIGNED'
  OR packet.neroxa_by IS DISTINCT FROM a.actor_id OR newrow->>'neroxa_signer_user_id' IS DISTINCT FROM a.actor_id::text
  OR newrow->>'signed_at' IS DISTINCT FROM newrow->>'neroxa_signed_at'
  OR NOT EXISTS(SELECT 1 FROM public.neroxa_contract_signatures s WHERE s.contract_id=cid AND s.party='NEROXA'
   AND s.signer_user_id=a.actor_id AND s.contract_version=1 AND s.signer_name=newrow->>'neroxa_signer_name'
   AND s.signer_role=newrow->>'neroxa_signer_role' AND s.signed_at=(newrow->>'signed_at')::timestamptz)
  THEN RETURN false; END IF;
 END IF;
 RETURN (oldrow-allowed) IS NOT DISTINCT FROM (newrow-allowed);
END $gate$;
REVOKE ALL ON FUNCTION neroxa_preacceptance.signature_transition_allowed(jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;

-- Exact composed preimage, derived from the catalog + the approved draft patch.
DO $patch$
DECLARE f oid:='neroxa_preacceptance.proposal_stage_later_fence()'::regprocedure;
 src text; dst text; own oid; acl aclitem[]; cfg text[]; sd boolean;
BEGIN
 SELECT pg_get_functiondef(oid),proowner,proacl,proconfig,prosecdef INTO STRICT src,own,acl,cfg,sd FROM pg_proc WHERE oid=f;
 IF src IS DISTINCT FROM $expected$CREATE OR REPLACE FUNCTION neroxa_preacceptance.proposal_stage_later_fence()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE old_plan uuid; new_plan uuid;
BEGIN
 IF TG_OP<>'INSERT' THEN old_plan:=OLD.plan_id; END IF;
 IF TG_OP<>'DELETE' THEN new_plan:=NEW.plan_id; END IF;
 IF EXISTS(SELECT 1 FROM public.neroxa_plans WHERE id IN(old_plan,new_plan) AND slug='food-personalizado') THEN
  IF TG_OP='INSERT' AND TG_TABLE_SCHEMA='public' AND TG_TABLE_NAME='neroxa_contracts'
     AND neroxa_preacceptance.contract_draft_insert_allowed(to_jsonb(NEW)) THEN RETURN NEW; END IF;
  RAISE EXCEPTION 'PROPOSAL_ONLY_LATER_STAGE_CLOSED' USING ERRCODE='42501';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $function$
$expected$ THEN RAISE EXCEPTION 'COMPOSED_DRAFT_FENCE_PREIMAGE_CHANGED'; END IF;
 dst:=replace(src,$a$  RAISE EXCEPTION 'PROPOSAL_ONLY_LATER_STAGE_CLOSED' USING ERRCODE='42501';$a$,
 $b$  IF TG_OP='UPDATE' AND TG_TABLE_SCHEMA='public' AND TG_TABLE_NAME='neroxa_contracts'
     AND neroxa_preacceptance.signature_transition_allowed(to_jsonb(OLD),to_jsonb(NEW)) THEN RETURN NEW; END IF;
  RAISE EXCEPTION 'PROPOSAL_ONLY_LATER_STAGE_CLOSED' USING ERRCODE='42501';$b$);
 IF dst=src THEN RAISE EXCEPTION 'SIGNATURE_FENCE_ANCHOR_MISSING'; END IF;
 EXECUTE dst;
 IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND pg_get_functiondef(oid)=dst AND proowner=own AND proacl IS NOT DISTINCT FROM acl AND proconfig IS NOT DISTINCT FROM cfg AND prosecdef=sd)
 THEN RAISE EXCEPTION 'SIGNATURE_FENCE_METADATA_CHANGED'; END IF;
END $patch$;

-- No generic external action dispatch: this helper is inaccessible to runtime roles.
CREATE FUNCTION neroxa_preacceptance.execute_signature_stage(claims jsonb,cid uuid,org uuid,payload jsonb,op text,action text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' SET timezone='UTC' AS $execute$
DECLARE prior text; prior_stage text; a neroxa_preacceptance.signature_stage_authorizations; c public.neroxa_contracts;
 doc jsonb; available boolean:=false; result jsonb; signature_party text;
BEGIN
 IF current_user<>'postgres' OR current_setting('role',true) IS DISTINCT FROM 'none'
 OR jsonb_typeof(claims) IS DISTINCT FROM 'object' OR octet_length(claims::text)>4096
 OR (claims-ARRAY['sub','session_id','role','aud','iss','aal','exp'])<>'{}'::jsonb
 OR jsonb_typeof(payload) IS DISTINCT FROM 'object' OR octet_length(payload::text)>65536
 OR NOT coalesce((op='ISSUE' AND action='issue') OR (op IN ('CUSTOMER','PROVIDER') AND action IN ('review','sign')),false)
 THEN RAISE EXCEPTION 'SIGNATURE_STAGE_DENIED' USING ERRCODE='42501'; END IF;
 prior:=current_setting('request.jwt.claims',true);
 prior_stage:=current_setting('neroxa_promissao.signature_stage',true);
 BEGIN
  PERFORM set_config('request.jwt.claims',claims::text,true);
  a:=neroxa_preacceptance.signature_stage_authorized(cid,org,op);
  signature_party:=CASE WHEN op='CUSTOMER' THEN 'CUSTOMER' ELSE 'NEROXA' END;
  IF action IN ('issue','review') AND payload<>'{}'::jsonb THEN RAISE EXCEPTION 'SIGNATURE_STAGE_DENIED' USING ERRCODE='42501'; END IF;
  IF action='issue' THEN
   PERFORM set_config('neroxa_promissao.signature_stage',op,true);
   doc:=neroxa_preacceptance.issue_contract(cid);
  ELSIF action='review' THEN
   IF op='CUSTOMER' THEN doc:=neroxa_preacceptance.review_contract(cid);
   ELSE doc:=neroxa_preacceptance.contract_document(cid); END IF;
   available:=coalesce(neroxa_preacceptance.signature_authorized(cid,doc,signature_party,NULL,NULL,false),false);
  ELSE
   IF payload->'confirmed' IS DISTINCT FROM 'true'::jsonb OR payload->'expected' IS DISTINCT FROM a.expected
   OR jsonb_typeof(payload->'name') IS DISTINCT FROM 'string'
   OR (op='CUSTOMER' AND payload-ARRAY['confirmed','expected','name']<>'{}'::jsonb)
   OR (op='PROVIDER' AND (payload-ARRAY['confirmed','expected','name','signerRole']<>'{}'::jsonb OR jsonb_typeof(payload->'signerRole') IS DISTINCT FROM 'string'))
   OR neroxa_preacceptance.signature_authorized(cid,a.expected,signature_party,payload->>'name',payload->>'signerRole',true) IS DISTINCT FROM true
   THEN RAISE EXCEPTION 'SIGNATURE_STAGE_DENIED' USING ERRCODE='42501'; END IF;
   PERFORM set_config('neroxa_promissao.signature_stage',op,true);
   IF op='CUSTOMER' THEN PERFORM neroxa_preacceptance.customer_sign(cid,a.expected,payload->>'name',true);
   ELSE PERFORM neroxa_preacceptance.provider_sign(cid,a.expected,payload->>'name',payload->>'signerRole',true); END IF;
   doc:=neroxa_preacceptance.contract_document(cid);
  END IF;
  SELECT * INTO STRICT c FROM public.neroxa_contracts WHERE id=cid;
  IF c.status IS DISTINCT FROM 'DRAFT' OR doc->'instrument'->>'sha256' IS DISTINCT FROM a.instrument_sha256
  OR NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.contract_packets p WHERE p.contract_id=cid AND p.document=doc)
  OR (action='issue' AND c.signature_status IS DISTINCT FROM 'PENDING_CUSTOMER')
  OR (action='sign' AND ((op='CUSTOMER' AND c.signature_status NOT IN ('PENDING_NEROXA','SIGNED')) OR (op='PROVIDER' AND c.signature_status IS DISTINCT FROM 'SIGNED')))
  THEN RAISE EXCEPTION 'SIGNATURE_READBACK_FAILED'; END IF;
  IF action='sign' THEN
   IF NOT EXISTS(SELECT 1 FROM public.neroxa_contract_signatures s WHERE s.contract_id=cid AND s.party=signature_party AND s.contract_version=1 AND s.signer_user_id=a.actor_id)
   THEN RAISE EXCEPTION 'SIGNATURE_READBACK_FAILED'; END IF;
   result:=jsonb_build_object('ok',true,'contract_id',cid,'version',c.version,'sha256',a.instrument_sha256,
    'party',signature_party,'signature_status',c.signature_status,'contract_status',c.status,'billing_started',false);
  ELSE
   result:=jsonb_build_object('document',doc,'signingAvailable',available,'signature_status',c.signature_status,'contract_status',c.status,'billing_started',false);
  END IF;
  PERFORM set_config('neroxa_promissao.signature_stage',coalesce(prior_stage,''),true);
  PERFORM set_config('request.jwt.claims',coalesce(prior,''),true);
  RETURN result;
 EXCEPTION WHEN OTHERS THEN
  PERFORM set_config('neroxa_promissao.signature_stage',coalesce(prior_stage,''),true);
  PERFORM set_config('request.jwt.claims',coalesce(prior,''),true);
  RAISE;
 END;
END $execute$;
REVOKE ALL ON FUNCTION neroxa_preacceptance.execute_signature_stage(jsonb,uuid,uuid,jsonb,text,text) FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;

CREATE FUNCTION neroxa_promissao_transport.issue_reviewed_contract(claims jsonb,cid uuid,org uuid,payload jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' SET timezone='UTC'
AS $$SELECT neroxa_preacceptance.execute_signature_stage(claims,cid,org,payload,'ISSUE','issue')$$;
REVOKE ALL ON FUNCTION neroxa_promissao_transport.issue_reviewed_contract(jsonb,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;

CREATE FUNCTION neroxa_promissao_transport.review_customer_signature(claims jsonb,cid uuid,org uuid,payload jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' SET timezone='UTC'
AS $$SELECT neroxa_preacceptance.execute_signature_stage(claims,cid,org,payload,'CUSTOMER','review')$$;
REVOKE ALL ON FUNCTION neroxa_promissao_transport.review_customer_signature(jsonb,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;

CREATE FUNCTION neroxa_promissao_transport.sign_customer_contract(claims jsonb,cid uuid,org uuid,payload jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' SET timezone='UTC'
AS $$SELECT neroxa_preacceptance.execute_signature_stage(claims,cid,org,payload,'CUSTOMER','sign')$$;
REVOKE ALL ON FUNCTION neroxa_promissao_transport.sign_customer_contract(jsonb,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;

CREATE FUNCTION neroxa_promissao_transport.review_provider_signature(claims jsonb,cid uuid,org uuid,payload jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' SET timezone='UTC'
AS $$SELECT neroxa_preacceptance.execute_signature_stage(claims,cid,org,payload,'PROVIDER','review')$$;
REVOKE ALL ON FUNCTION neroxa_promissao_transport.review_provider_signature(jsonb,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;

CREATE FUNCTION neroxa_promissao_transport.sign_provider_contract(claims jsonb,cid uuid,org uuid,payload jsonb)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' SET timezone='UTC'
AS $$SELECT neroxa_preacceptance.execute_signature_stage(claims,cid,org,payload,'PROVIDER','sign')$$;
REVOKE ALL ON FUNCTION neroxa_promissao_transport.sign_provider_contract(jsonb,uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;

-- No execute grants or approval rows. Preserve all other fences.
ROLLBACK;
