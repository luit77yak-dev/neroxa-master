-- HOLD: install only after isolated rehearsal and separate authorization.
-- No real approval rows, runtime grants, contract emission, signatures or billing.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
CREATE TABLE neroxa_preacceptance.contract_draft_authorizations (
 proposal_id uuid PRIMARY KEY REFERENCES public.neroxa_proposals(id) ON DELETE RESTRICT,
 contract_id uuid NOT NULL UNIQUE,
 client_id uuid NOT NULL REFERENCES public.neroxa_organizations(id),
 owner_id uuid NOT NULL REFERENCES auth.users(id),
 actor_id uuid NOT NULL REFERENCES auth.users(id),
 session_id uuid NOT NULL,
 document jsonb NOT NULL CHECK(jsonb_typeof(document)='object'),
 review_reference text NOT NULL CHECK(length(btrim(review_reference)) BETWEEN 3 AND 300),
 starts_at timestamptz NOT NULL,
 expires_at timestamptz NOT NULL,
 revoked_at timestamptz,
 CHECK(actor_id<>owner_id AND expires_at>starts_at AND expires_at<=starts_at+interval '24 hours')
);
ALTER TABLE neroxa_preacceptance.contract_draft_authorizations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_preacceptance.contract_draft_authorizations FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime;

CREATE FUNCTION neroxa_preacceptance.contract_draft_authorized(pid uuid, org uuid)
RETURNS neroxa_preacceptance.contract_draft_authorizations
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $gate$
DECLARE a neroxa_preacceptance.contract_draft_authorizations; p public.neroxa_proposals; u uuid;
BEGIN
 IF session_user<>'neroxa_promissao_runtime' OR current_user<>'postgres'
 OR current_setting('role',true) IS DISTINCT FROM 'none'
 OR auth.jwt()->>'aal' IS DISTINCT FROM 'aal2' THEN
  RAISE EXCEPTION 'CONTRACT_DRAFT_STAFF_REQUIRED' USING ERRCODE='42501';
 END IF;
 u:=neroxa_preacceptance.platform_actor();
 SELECT * INTO p FROM public.neroxa_proposals WHERE id=pid FOR SHARE;
 IF NOT FOUND OR p.status IS DISTINCT FROM 'ACCEPTED' OR p.client_id IS DISTINCT FROM org
 OR p.accepted_at IS NULL OR p.rejected_at IS NOT NULL OR p.version IS DISTINCT FROM 1
 OR p.recurring_value IS DISTINCT FROM 99.90::numeric OR p.setup_value IS DISTINCT FROM 149.90::numeric
 OR p.maintenance_value IS NOT NULL OR p.currency IS DISTINCT FROM 'BRL'
 OR p.custom_scope_version IS DISTINCT FROM 1
 OR p.custom_scope IS DISTINCT FROM '["assist_textual","catalogo","central","clientes","cozinha","historico","loja","pdv","registro_externo","suporte","tv"]'::jsonb
 THEN RAISE EXCEPTION 'ACCEPTED_CUSTOM_PROPOSAL_REQUIRED' USING ERRCODE='42501'; END IF;
 SELECT * INTO a FROM neroxa_preacceptance.contract_draft_authorizations WHERE proposal_id=pid FOR SHARE;
 IF NOT FOUND OR a.client_id IS DISTINCT FROM org OR a.actor_id IS DISTINCT FROM u
 OR auth.jwt()->>'session_id' IS DISTINCT FROM a.session_id::text OR a.revoked_at IS NOT NULL
 OR clock_timestamp()<a.starts_at OR clock_timestamp()>=a.expires_at
 OR a.document IS DISTINCT FROM neroxa_preacceptance.proposal_document(pid)
 OR NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.proposal_decisions d WHERE d.proposal_id=pid
  AND d.decision='ACCEPTED' AND d.actor_id=a.owner_id AND d.document=a.document)
 OR NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.negotiated_draft_authorizations n
  WHERE n.proposal_id=pid AND n.client_id=org AND n.owner_id=a.owner_id AND n.actor_id=u AND n.revoked_at IS NULL)
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_organizations o WHERE o.id=org AND o.active AND o.status NOT IN ('CANCELLED','CANCELED'))
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_organization_members m JOIN auth.users au ON au.id=m.user_id
   WHERE m.organization_id=org AND m.user_id=a.owner_id AND m.active AND m.role='OWNER'
   AND au.deleted_at IS NULL AND au.email_confirmed_at IS NOT NULL AND (au.banned_until IS NULL OR au.banned_until<=clock_timestamp()))
 OR EXISTS(SELECT 1 FROM public.neroxa_platform_members m WHERE m.user_id=a.owner_id AND m.active)
 THEN RAISE EXCEPTION 'CONTRACT_DRAFT_AUTHORIZATION_REQUIRED' USING ERRCODE='42501'; END IF;
 RETURN a;
END $gate$;
REVOKE ALL ON FUNCTION neroxa_preacceptance.contract_draft_authorized(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime;

-- Used by both existing fences, never by the browser. The whole row is checked.
CREATE FUNCTION neroxa_preacceptance.contract_draft_insert_allowed(j jsonb) RETURNS boolean
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $guard$
DECLARE a neroxa_preacceptance.contract_draft_authorizations; p public.neroxa_proposals;
BEGIN
 IF session_user<>'neroxa_promissao_runtime' OR current_user<>'postgres' OR current_setting('role',true) IS DISTINCT FROM 'none'
 THEN RETURN false; END IF;
 a:=neroxa_preacceptance.contract_draft_authorized((j->>'proposal_id')::uuid,(j->>'client_id')::uuid);
 SELECT * INTO STRICT p FROM public.neroxa_proposals WHERE id=a.proposal_id;
 RETURN (j->>'id' = a.contract_id::text AND j->>'status'='DRAFT' AND j->>'signature_status'='NOT_SENT'
  AND j->>'version'='1' AND j->>'title'='Contrato NEROXA Food Personalizado'
  AND j->>'plan_id'=p.plan_id::text AND j->>'system_id'=p.system_id::text
  AND j->>'commercial_model'=p.commercial_model AND j->>'billing_period'=p.billing_period
  AND j->>'currency'=p.currency AND (j->>'recurring_value')::numeric=p.recurring_value
  AND (j->>'setup_value')::numeric=p.setup_value AND j->>'maintenance_value' IS NULL
  AND j->'custom_scope'=p.custom_scope AND j->>'custom_scope_version'=p.custom_scope_version::text
  AND NOT EXISTS(SELECT 1 FROM jsonb_each(j) e WHERE e.key NOT IN
   ('id','client_id','proposal_id','status','title','created_at','updated_at','plan_id','system_id',
    'commercial_model','billing_period','recurring_value','setup_value','maintenance_value','currency','version',
    'signature_status','public_signature_token','custom_scope','custom_scope_version') AND e.value<>'null'::jsonb)
 ) IS TRUE;
END $guard$;
REVOKE ALL ON FUNCTION neroxa_preacceptance.contract_draft_insert_allowed(jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime;

-- Preserve all other fences and ACLs. Patch only the exact production preimages.
DO $patch$
DECLARE f oid; src text; dst text; own oid; acl aclitem[]; cfg text[]; sd boolean;
BEGIN
 f:='neroxa_preacceptance.proposal_stage_later_fence()'::regprocedure;
 SELECT pg_get_functiondef(oid),proowner,proacl,proconfig,prosecdef INTO STRICT src,own,acl,cfg,sd FROM pg_proc WHERE oid=f;
 IF md5(src)<>'f6b33b037c271625689eb3e58a2f2e32' THEN RAISE EXCEPTION 'LATER_FENCE_PREIMAGE_CHANGED'; END IF;
 dst:=replace(src,$a$  RAISE EXCEPTION 'PROPOSAL_ONLY_LATER_STAGE_CLOSED' USING ERRCODE='42501';$a$,
 $b$  IF TG_OP='INSERT' AND TG_TABLE_SCHEMA='public' AND TG_TABLE_NAME='neroxa_contracts'
     AND neroxa_preacceptance.contract_draft_insert_allowed(to_jsonb(NEW)) THEN RETURN NEW; END IF;
  RAISE EXCEPTION 'PROPOSAL_ONLY_LATER_STAGE_CLOSED' USING ERRCODE='42501';$b$);
 IF dst=src THEN RAISE EXCEPTION 'LATER_FENCE_ANCHOR_MISSING'; END IF;
 EXECUTE dst;
 IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND pg_get_functiondef(oid)=dst AND proowner=own AND proacl IS NOT DISTINCT FROM acl AND proconfig IS NOT DISTINCT FROM cfg AND prosecdef=sd) THEN RAISE EXCEPTION 'LATER_FENCE_METADATA_CHANGED'; END IF;
 f:='neroxa_preacceptance.guard_commercial_scope()'::regprocedure;
 SELECT pg_get_functiondef(oid),proowner,proacl,proconfig,prosecdef INTO STRICT src,own,acl,cfg,sd FROM pg_proc WHERE oid=f;
 IF md5(src)<>'a5d30c17cde2540fbe20b822e655993c' THEN RAISE EXCEPTION 'SCOPE_FENCE_PREIMAGE_CHANGED'; END IF;
 dst:=replace(src,$a$(TG_TABLE_NAME<>'neroxa_proposals' AND NOT coalesce(plan_active,false))$a$,
 $b$(TG_TABLE_NAME<>'neroxa_proposals' AND NOT coalesce(plan_active,false)
  AND NOT (TG_TABLE_SCHEMA='public' AND TG_TABLE_NAME='neroxa_contracts'
    AND neroxa_preacceptance.contract_draft_insert_allowed(to_jsonb(NEW))))$b$);
 IF dst=src THEN RAISE EXCEPTION 'SCOPE_FENCE_ANCHOR_MISSING'; END IF;
 EXECUTE dst;
 IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND pg_get_functiondef(oid)=dst AND proowner=own AND proacl IS NOT DISTINCT FROM acl AND proconfig IS NOT DISTINCT FROM cfg AND prosecdef=sd) THEN RAISE EXCEPTION 'SCOPE_FENCE_METADATA_CHANGED'; END IF;
END $patch$;

-- Trusted server only, no new grant in this candidate.
CREATE FUNCTION neroxa_preacceptance.create_contract_draft_v1(claims jsonb,pid uuid,org uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $create$
DECLARE prior text; a neroxa_preacceptance.contract_draft_authorizations; p public.neroxa_proposals; c public.neroxa_contracts;
BEGIN
 IF session_user<>'neroxa_promissao_runtime' OR current_setting('role',true) IS DISTINCT FROM 'none'
 OR jsonb_typeof(claims) IS DISTINCT FROM 'object' OR octet_length(claims::text)>4096
 OR (claims-ARRAY['sub','session_id','role','aud','iss','aal','exp'])<>'{}'::jsonb
 OR claims->>'aal' IS DISTINCT FROM 'aal2' OR pid IS NULL OR org IS NULL
 THEN RAISE EXCEPTION 'CONTRACT_DRAFT_STAFF_REQUIRED' USING ERRCODE='42501'; END IF;
 prior:=current_setting('request.jwt.claims',true);
 BEGIN
  PERFORM set_config('request.jwt.claims',claims::text,true);
  SELECT * INTO STRICT p FROM public.neroxa_proposals WHERE id=pid FOR UPDATE;
  a:=neroxa_preacceptance.contract_draft_authorized(pid,org);
  SELECT * INTO c FROM public.neroxa_contracts WHERE proposal_id=pid;
  IF FOUND THEN
   IF NOT neroxa_preacceptance.contract_draft_insert_allowed(to_jsonb(c))
   THEN RAISE EXCEPTION 'CONTRACT_DRAFT_CONFLICT' USING ERRCODE='42501'; END IF;
  ELSE
   INSERT INTO public.neroxa_contracts(id,client_id,proposal_id,status,title,plan_id,system_id,
     commercial_model,billing_period,recurring_value,setup_value,maintenance_value,currency,version,
     signature_status,custom_scope,custom_scope_version)
   VALUES(a.contract_id,org,p.id,'DRAFT','Contrato NEROXA Food Personalizado',p.plan_id,p.system_id,
     p.commercial_model,p.billing_period,p.recurring_value,p.setup_value,p.maintenance_value,p.currency,1,
     'NOT_SENT',p.custom_scope,p.custom_scope_version) RETURNING * INTO c;
   INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
   VALUES(a.actor_id,org,'CUSTOM_CONTRACT_DRAFT_CREATED','CONTRACT',c.id,jsonb_build_object('proposalId',pid,'version',1));
  END IF;
  PERFORM set_config('request.jwt.claims',coalesce(prior,''),true);
  RETURN jsonb_build_object('id',c.id,'proposal_id',pid,'client_id',org,'status','DRAFT',
   'signature_status','NOT_SENT','version',1,'billing_started',false);
 EXCEPTION WHEN OTHERS THEN
  PERFORM set_config('request.jwt.claims',coalesce(prior,''),true);
  RAISE;
 END;
END $create$;
REVOKE ALL ON FUNCTION neroxa_preacceptance.create_contract_draft_v1(jsonb,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime;
-- Closed by default; the review script must not be installed as-is.
ROLLBACK;
