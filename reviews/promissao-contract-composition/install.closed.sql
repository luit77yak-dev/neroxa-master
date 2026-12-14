-- REVIEW HOLD. Apply only as a separately authorized unit after Proposal Only and PROD R2.
BEGIN;
SET LOCAL search_path = pg_catalog;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
SELECT pg_advisory_xact_lock(17324004,111);
DO $preflight$
BEGIN
 IF session_user <> 'postgres' OR current_user <> 'postgres'
 OR current_setting('role',true) <> 'none' OR current_setting('server_version_num') <> '170011'
 OR to_regnamespace('neroxa_promissao_contract_review') IS NOT NULL
 OR to_regclass('neroxa_promissao_transport.installation_seal') IS NULL
 THEN RAISE EXCEPTION 'CONTRACT_REVIEW_PRECONDITION'; END IF;
END $preflight$;
LOCK TABLE public.neroxa_plans, public.neroxa_proposals, public.neroxa_contracts,
 public.neroxa_subscriptions, public.neroxa_system_instances,
 neroxa_preacceptance.proposal_decisions, neroxa_promissao_transport.lease IN SHARE MODE;
DO $boundaries$
BEGIN
 IF NOT EXISTS (SELECT FROM neroxa_promissao_transport.installation_seal WHERE singleton)
 OR EXISTS (SELECT FROM neroxa_promissao_transport.lease WHERE revoked_at IS NULL AND expires_at > clock_timestamp())
 OR (SELECT count(*) FROM pg_roles WHERE rolname IN ('neroxa_promissao_runtime','neroxa_promissao_owner_runtime')
     AND NOT (rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls)) <> 2
 OR EXISTS (SELECT FROM pg_auth_members WHERE member IN ('neroxa_promissao_runtime'::regrole,'neroxa_promissao_owner_runtime'::regrole)
    OR roleid IN ('neroxa_promissao_runtime'::regrole,'neroxa_promissao_owner_runtime'::regrole))
 OR (SELECT count(*) FROM pg_trigger t WHERE
   (t.tgrelid,t.tgname::text) IN (
    ('public.neroxa_contracts'::regclass,'a_proposal_stage_contract_fence'),
    ('public.neroxa_subscriptions'::regclass,'a_proposal_stage_subscription_fence'),
    ('public.neroxa_system_instances'::regclass,'a_proposal_stage_instance_fence'))
   AND t.tgtype=31 AND t.tgenabled='O'
   AND t.tgfoid='neroxa_preacceptance.proposal_stage_later_fence()'::regprocedure) <> 3
 OR (SELECT count(*) FROM public.neroxa_plans WHERE slug='food-personalizado' AND NOT active) <> 1
 OR NOT EXISTS (SELECT FROM pg_trigger WHERE tgrelid='public.neroxa_plans'::regclass
   AND tgname='a_proposal_stage_plan_fence' AND tgenabled='O' AND tgtype=27
   AND tgfoid='neroxa_preacceptance.proposal_stage_plan_fence()'::regprocedure)
 OR has_function_privilege('neroxa_promissao_runtime','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('neroxa_promissao_owner_runtime','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 OR NOT EXISTS (SELECT FROM pg_proc WHERE oid=to_regprocedure('neroxa_preacceptance.proposal_stage_later_fence()')
   AND proowner='postgres'::regrole AND prosecdef=true AND proconfig=ARRAY['search_path=""']
   AND md5(prosrc)='93f3e203045e0d73e20c278ba3359db0')
 OR NOT EXISTS (SELECT FROM pg_proc WHERE oid=to_regprocedure('neroxa_preacceptance.proposal_stage_plan_fence()')
   AND proowner='postgres'::regrole AND prosecdef=false AND proconfig=ARRAY['search_path=""']
   AND md5(prosrc)='c01851c8146a785d6d8e67cbc29f1cb4')
 OR NOT EXISTS (SELECT FROM pg_proc WHERE oid=to_regprocedure('neroxa_preacceptance.actor()')
   AND proowner='postgres'::regrole AND prosecdef=false AND proconfig=ARRAY['search_path=""']
   AND md5(prosrc)='6feb38412a9715c887f9df2bbafd7f77')
 OR NOT EXISTS (SELECT FROM pg_proc WHERE oid=to_regprocedure('neroxa_preacceptance.platform_actor()')
   AND proowner='postgres'::regrole AND prosecdef=false AND proconfig=ARRAY['search_path=""']
   AND md5(prosrc)='1a8056e9b4a5058d6eb76fd491a1ed76')
 OR NOT EXISTS (SELECT FROM pg_proc WHERE oid=to_regprocedure('neroxa_preacceptance.proposal_document(uuid)')
   AND proowner='postgres'::regrole AND prosecdef=false AND proconfig=ARRAY['search_path=""']
   AND md5(prosrc)='04cde6cc74aae1c6a9e98bddb536e7b2')
 OR NOT EXISTS (SELECT FROM pg_proc WHERE oid=to_regprocedure('neroxa_promissao_transport.mutate(text,jsonb,uuid,uuid,jsonb)')
   AND proowner='postgres'::regrole AND prosecdef=true AND proconfig=ARRAY['search_path=""']
   AND md5(prosrc)='bdd40b921e4abc1e48052530573ab5a2')
 THEN RAISE EXCEPTION 'CONTRACT_REVIEW_BOUNDARY_DRIFT'; END IF;
END $boundaries$;

CREATE SCHEMA neroxa_promissao_contract_review;
REVOKE ALL ON SCHEMA neroxa_promissao_contract_review FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;
CREATE TABLE neroxa_promissao_contract_review.lease (
 singleton boolean PRIMARY KEY CHECK (singleton),
 proposal_id uuid NOT NULL, client_id uuid NOT NULL, owner_id uuid NOT NULL,
 operator_id uuid NOT NULL, session_id uuid NOT NULL,
 starts_at timestamptz NOT NULL, expires_at timestamptz NOT NULL, revoked_at timestamptz,
 approval_reference text NOT NULL CHECK (length(btrim(approval_reference)) BETWEEN 3 AND 300),
 CHECK (operator_id <> owner_id),
 CHECK (expires_at > starts_at AND expires_at <= starts_at + interval '24 hours')
);
ALTER TABLE neroxa_promissao_contract_review.lease ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_promissao_contract_review.lease FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;

CREATE FUNCTION neroxa_promissao_contract_review.prepare(claims jsonb,pid uuid,org uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET timezone='UTC'
AS $prepare$
DECLARE l neroxa_promissao_contract_review.lease;
 p public.neroxa_proposals;
 d neroxa_preacceptance.proposal_decisions;
 doc jsonb;
 prior text:=current_setting('request.jwt.claims',true);
BEGIN
 IF session_user <> 'neroxa_promissao_runtime' OR current_setting('role',true) <> 'none'
 OR jsonb_typeof(claims) IS DISTINCT FROM 'object' OR octet_length(claims::text)>4096
 OR (claims-ARRAY['sub','session_id','role','aud','iss','aal','exp'])<>'{}'::jsonb
 OR claims->>'role' IS DISTINCT FROM 'authenticated' OR claims->>'aud' IS DISTINCT FROM 'authenticated'
 OR claims->>'iss' IS DISTINCT FROM 'https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1'
 OR claims->>'aal' IS DISTINCT FROM 'aal2'
 OR jsonb_typeof(claims->'exp') IS DISTINCT FROM 'number' OR coalesce(claims->>'exp','') !~ '^[0-9]{1,12}$'
 THEN RAISE EXCEPTION 'CONTRACT_REVIEW_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO l FROM neroxa_promissao_contract_review.lease WHERE singleton FOR SHARE NOWAIT;
 IF NOT FOUND OR l.revoked_at IS NOT NULL OR clock_timestamp()<l.starts_at OR clock_timestamp()>=l.expires_at
 OR (claims->>'exp')::numeric<=extract(epoch FROM clock_timestamp())
 OR pid IS DISTINCT FROM l.proposal_id OR org IS DISTINCT FROM l.client_id
 OR claims->>'sub' IS DISTINCT FROM l.operator_id::text OR claims->>'session_id' IS DISTINCT FROM l.session_id::text
 THEN RAISE EXCEPTION 'CONTRACT_REVIEW_DENIED' USING ERRCODE='42501'; END IF;
 PERFORM set_config('request.jwt.claims',claims::text,true);
 IF neroxa_preacceptance.platform_actor() IS DISTINCT FROM l.operator_id THEN
  RAISE EXCEPTION 'CONTRACT_REVIEW_DENIED' USING ERRCODE='42501';
 END IF;
 SELECT * INTO p FROM public.neroxa_proposals WHERE id=pid FOR SHARE NOWAIT;
 IF NOT FOUND OR p.client_id IS DISTINCT FROM l.client_id OR p.status IS DISTINCT FROM 'ACCEPTED'
 OR p.accepted_at IS NULL OR p.rejected_at IS NOT NULL OR p.version IS DISTINCT FROM 1
 OR p.custom_scope IS DISTINCT FROM '["assist_textual","catalogo","central","clientes","cozinha","historico","loja","pdv","registro_externo","suporte","tv"]'::jsonb
 OR p.recurring_value IS DISTINCT FROM 99.90::numeric OR p.setup_value IS DISTINCT FROM 149.90::numeric
 OR p.maintenance_value IS NOT NULL
 OR EXISTS (SELECT FROM public.neroxa_contracts WHERE proposal_id=pid)
 OR NOT EXISTS (SELECT FROM public.neroxa_organizations WHERE id=org AND active AND status NOT IN ('CANCELLED','CANCELED'))
 OR NOT EXISTS (SELECT FROM public.neroxa_organization_members m JOIN auth.users u ON u.id=m.user_id
  WHERE m.organization_id=org AND m.user_id=l.owner_id AND m.active AND m.role='OWNER'
    AND u.deleted_at IS NULL AND u.email_confirmed_at IS NOT NULL
    AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp()))
 OR EXISTS (SELECT FROM public.neroxa_platform_members WHERE user_id=l.owner_id AND active)
 THEN RAISE EXCEPTION 'CONTRACT_REVIEW_PROPOSAL_UNAVAILABLE' USING ERRCODE='42501'; END IF;
 doc:=neroxa_preacceptance.proposal_document(pid);
 SELECT * INTO d FROM neroxa_preacceptance.proposal_decisions WHERE proposal_id=pid FOR SHARE NOWAIT;
 IF NOT FOUND OR d.decision IS DISTINCT FROM 'ACCEPTED' OR d.actor_id IS DISTINCT FROM l.owner_id
 OR d.document IS DISTINCT FROM doc THEN RAISE EXCEPTION 'CONTRACT_REVIEW_DECISION_MISMATCH' USING ERRCODE='42501'; END IF;
 PERFORM set_config('request.jwt.claims',coalesce(prior,''),true);
 RETURN jsonb_build_object(
  'proposal_id',pid,'client_id',org,'proposal_version',p.version,
  'accepted_document_sha256',encode(sha256(convert_to(doc::text,'UTF8')),'hex'),
  'setup_cents',14990,'setup_due','ON_DOCUMENTED_DELIVERY',
  'monthly_cents',9990,'monthly_due','AFTER_EXPRESS_OPERATIONAL_ACCEPTANCE',
  'currency','BRL','scope',p.custom_scope);
END $prepare$;
REVOKE ALL ON FUNCTION neroxa_promissao_contract_review.prepare(jsonb,uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;
DO $closed$
BEGIN
 IF NOT EXISTS (SELECT FROM pg_class WHERE oid='neroxa_promissao_contract_review.lease'::regclass
   AND relrowsecurity AND relowner='postgres'::regrole)
 OR EXISTS (SELECT FROM neroxa_promissao_contract_review.lease)
 OR EXISTS (
  SELECT FROM (
   SELECT nspowner AS owner,coalesce(nspacl,acldefault('n',nspowner)) AS acl
    FROM pg_namespace WHERE nspname='neroxa_promissao_contract_review'
   UNION ALL
   SELECT relowner,coalesce(relacl,acldefault('r',relowner)) FROM pg_class
    WHERE oid='neroxa_promissao_contract_review.lease'::regclass
   UNION ALL
   SELECT proowner,coalesce(proacl,acldefault('f',proowner)) FROM pg_proc
    WHERE oid='neroxa_promissao_contract_review.prepare(jsonb,uuid,uuid)'::regprocedure
  ) objects CROSS JOIN LATERAL aclexplode(objects.acl) a
  WHERE objects.owner<>'postgres'::regrole OR a.grantee<>objects.owner OR a.grantor<>objects.owner
 )
 OR EXISTS (SELECT FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','neroxa_promissao_runtime','neroxa_promissao_owner_runtime')
  AND (has_schema_privilege(r.oid,'neroxa_promissao_contract_review','USAGE,CREATE')
    OR has_function_privilege(r.oid,'neroxa_promissao_contract_review.prepare(jsonb,uuid,uuid)','EXECUTE')
    OR has_table_privilege(r.oid,'neroxa_promissao_contract_review.lease','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')))
 THEN RAISE EXCEPTION 'CONTRACT_REVIEW_NOT_CLOSED'; END IF;
END $closed$;
COMMIT;
