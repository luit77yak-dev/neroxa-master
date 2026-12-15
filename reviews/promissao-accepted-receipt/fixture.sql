-- Synthetic PostgreSQL 17.11 fixture. No network, real identities or data.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE ROLE neroxa_promissao_runtime NOLOGIN;
CREATE SCHEMA auth;
CREATE SCHEMA neroxa_preacceptance;
CREATE TABLE auth.users(id uuid PRIMARY KEY,deleted_at timestamptz,email_confirmed_at timestamptz,banned_until timestamptz);
CREATE TABLE auth.sessions(id uuid PRIMARY KEY,user_id uuid REFERENCES auth.users(id),not_after timestamptz);
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$SELECT nullif(current_setting('request.jwt.claims',true),'')::jsonb$$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$SELECT (auth.jwt()->>'sub')::uuid$$;
CREATE TYPE public.neroxa_platform_role AS ENUM('SUPER_ADMIN','ADMIN','SUPPORT');
CREATE TABLE public.neroxa_platform_members(user_id uuid PRIMARY KEY,active boolean,role public.neroxa_platform_role);
CREATE FUNCTION public.neroxa_has_platform_role(roles public.neroxa_platform_role[]) RETURNS boolean LANGUAGE sql STABLE AS $$SELECT EXISTS(SELECT 1 FROM public.neroxa_platform_members WHERE user_id=auth.uid() AND active AND role=ANY(roles))$$;
CREATE TABLE public.neroxa_organizations(id uuid PRIMARY KEY,active boolean,status text);
CREATE TABLE public.neroxa_organization_members(organization_id uuid,user_id uuid,active boolean,role text,PRIMARY KEY(organization_id,user_id));
CREATE TABLE public.neroxa_systems(id uuid PRIMARY KEY,active boolean,system_type text);
CREATE TABLE public.neroxa_plans(id uuid PRIMARY KEY,slug text UNIQUE,active boolean,system_id uuid);
CREATE TABLE public.neroxa_proposals(
 id uuid PRIMARY KEY,client_id uuid,plan_id uuid,system_id uuid,status text,commercial_model text,billing_period text,
 recurring_value numeric,setup_value numeric,maintenance_value numeric,currency text,version integer,custom_scope jsonb,custom_scope_version integer,
 title text,notes text,valid_until date,accepted_at timestamptz,rejected_at timestamptz);
CREATE TABLE public.neroxa_contracts(
 id uuid PRIMARY KEY,client_id uuid,proposal_id uuid UNIQUE REFERENCES public.neroxa_proposals(id),status text,
 contract_number text,title text,started_at date,ended_at date,signed_at timestamptz,created_at timestamptz DEFAULT now(),
 updated_at timestamptz DEFAULT now(),plan_id uuid,system_id uuid,commercial_model text,billing_period text,
 recurring_value numeric,setup_value numeric,maintenance_value numeric,currency text,version integer,signature_status text,
 public_signature_token uuid DEFAULT gen_random_uuid(),signature_requested_at timestamptz,customer_signer_name text,
 customer_signer_document text,customer_signed_at timestamptz,neroxa_signer_user_id uuid,neroxa_signer_name text,
 neroxa_signer_role text,neroxa_signed_at timestamptz,issued_at timestamptz,term_months integer,neroxa_entity_type text,
 neroxa_trade_name text,neroxa_legal_name text,neroxa_tax_id text,custom_scope jsonb,custom_scope_version integer);
CREATE TABLE public.neroxa_subscriptions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),plan_id uuid);
CREATE TABLE public.neroxa_system_instances(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),plan_id uuid);
CREATE TABLE public.neroxa_billing_records(id uuid PRIMARY KEY DEFAULT gen_random_uuid());
CREATE TABLE public.neroxa_audit_logs(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),actor_id uuid,organization_id uuid,action text,resource_type text,resource_id uuid,details jsonb);
CREATE TABLE neroxa_preacceptance.proposal_decisions(proposal_id uuid PRIMARY KEY REFERENCES public.neroxa_proposals(id),actor_id uuid,decision text,document jsonb,decided_at timestamptz DEFAULT now());
CREATE TABLE neroxa_preacceptance.negotiated_draft_authorizations(proposal_id uuid PRIMARY KEY,client_id uuid,plan_id uuid,owner_id uuid,actor_id uuid,review_reference text,valid_until date,expires_at timestamptz,revoked_at timestamptz);
INSERT INTO auth.users SELECT ('10000000-0000-4000-8000-00000000000'||n)::uuid,NULL,now(),NULL FROM generate_series(1,3)n;
INSERT INTO auth.sessions VALUES
 ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001',NULL),
 ('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002',NULL),
 ('20000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000001',NULL);
INSERT INTO public.neroxa_platform_members VALUES('10000000-0000-4000-8000-000000000001',true,'SUPER_ADMIN');
INSERT INTO public.neroxa_organizations VALUES('30000000-0000-4000-8000-000000000001',true,'LEAD'),('30000000-0000-4000-8000-000000000002',true,'LEAD');
INSERT INTO public.neroxa_organization_members VALUES('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002',true,'OWNER');
INSERT INTO public.neroxa_systems VALUES('40000000-0000-4000-8000-000000000001',true,'FOOD');
INSERT INTO public.neroxa_plans VALUES('50000000-0000-4000-8000-000000000001','food-personalizado',false,'40000000-0000-4000-8000-000000000001');
INSERT INTO public.neroxa_proposals
SELECT ('60000000-0000-4000-8000-00000000000'||n)::uuid,'30000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001',
 CASE WHEN n=1 THEN 'ACCEPTED' ELSE 'SENT' END,'SUBSCRIPTION','MONTHLY',99.90,149.90,NULL,'BRL',1,
 '["assist_textual","catalogo","central","clientes","cozinha","historico","loja","pdv","registro_externo","suporte","tv"]',1,'Synthetic proposal',NULL,current_date+1,
 CASE WHEN n=1 THEN now() ELSE NULL END,NULL FROM generate_series(1,2)n;

-- Exact function definitions observed in production, tested only on synthetic tables.
CREATE OR REPLACE FUNCTION neroxa_preacceptance.actor()
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE u uuid:=auth.uid(); j jsonb:=auth.jwt(); sid uuid;
BEGIN
 IF u IS NULL OR j->>'role' IS DISTINCT FROM 'authenticated'
 OR j->>'aud' IS DISTINCT FROM 'authenticated'
 OR j->>'iss' IS DISTINCT FROM 'https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1'
 OR coalesce(j->>'aal','') NOT IN ('aal1','aal2')
 OR coalesce(j->>'session_id','') !~ '^[0-9a-fA-F-]{36}$'
 OR coalesce(j->>'exp','') !~ '^[0-9]{1,12}$'
 THEN RAISE EXCEPTION 'SESSION_REQUIRED' USING ERRCODE='42501'; END IF;
 sid:=(j->>'session_id')::uuid;
 IF (j->>'exp')::bigint<=extract(epoch FROM clock_timestamp()) OR NOT EXISTS(
 SELECT 1 FROM auth.sessions ss JOIN auth.users au ON au.id=ss.user_id
 WHERE ss.id=sid AND ss.user_id=u AND (ss.not_after IS NULL OR ss.not_after>clock_timestamp())
 AND au.deleted_at IS NULL AND au.email_confirmed_at IS NOT NULL
 AND (au.banned_until IS NULL OR au.banned_until<=clock_timestamp())
 ) THEN RAISE EXCEPTION 'SESSION_REQUIRED' USING ERRCODE='42501'; END IF;
 RETURN u;
END $function$;
REVOKE ALL ON FUNCTION neroxa_preacceptance.actor() FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime;

CREATE OR REPLACE FUNCTION neroxa_preacceptance.guard_commercial_scope()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE slug text; old_slug text; plan_system uuid; plan_active boolean;
 p public.neroxa_proposals; frozen boolean; scope jsonb;
BEGIN
 IF TG_OP IN ('UPDATE','DELETE') THEN
  SELECT z.slug INTO old_slug FROM public.neroxa_plans z WHERE z.id=OLD.plan_id;
  IF TG_OP='DELETE' THEN
   IF old_slug='food-personalizado' AND
      (TG_TABLE_NAME='neroxa_contracts' OR OLD.status<>'DRAFT') THEN
    RAISE EXCEPTION 'CUSTOM_COMMERCIAL_HISTORY_IMMUTABLE' USING ERRCODE='23514';
   END IF;
   RETURN OLD;
  END IF;
 END IF;
 SELECT z.slug,z.system_id,z.active INTO slug,plan_system,plan_active
 FROM public.neroxa_plans z WHERE z.id=NEW.plan_id;
 IF NEW.plan_id IS NOT NULL AND NOT FOUND THEN
  RAISE EXCEPTION 'COMMERCIAL_PLAN_NOT_VISIBLE' USING ERRCODE='23514';
 END IF;
 IF TG_OP='UPDATE' AND (old_slug='food-personalizado' OR slug='food-personalizado')
    AND OLD.plan_id IS DISTINCT FROM NEW.plan_id THEN
  RAISE EXCEPTION 'CUSTOM_PLAN_IDENTITY_IMMUTABLE' USING ERRCODE='23514';
 END IF;
 IF slug IS DISTINCT FROM 'food-personalizado' THEN
  IF NEW.custom_scope IS NOT NULL OR NEW.custom_scope_version IS NOT NULL THEN
   RAISE EXCEPTION 'SCOPE_ONLY_FOR_CUSTOM_PLAN' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
 END IF;
 scope:=NEW.custom_scope;
 IF NEW.custom_scope_version IS DISTINCT FROM 1 OR jsonb_typeof(scope) IS DISTINCT FROM 'array' THEN
  RAISE EXCEPTION 'INVALID_CUSTOM_SCOPE' USING ERRCODE='23514';
 END IF;
 IF jsonb_array_length(scope) NOT BETWEEN 1 AND 11
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(scope) e(v) WHERE jsonb_typeof(v)<>'string')
 OR scope IS DISTINCT FROM (SELECT jsonb_agg(v ORDER BY (v #>> '{}') COLLATE "C")
      FROM (SELECT DISTINCT value v FROM jsonb_array_elements(scope)) q)
 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(scope) e(v)
      WHERE v NOT IN ('assist_textual','catalogo','central','clientes','cozinha','historico','loja','pdv','registro_externo','suporte','tv'))
 OR (scope?'pdv' AND NOT scope?&ARRAY['catalogo','central'])
 OR (scope?'assist_textual' AND NOT scope?'pdv')
 OR (scope?'loja' AND NOT scope?'catalogo')
 OR (scope?|ARRAY['cozinha','historico','registro_externo','tv'] AND NOT scope?'central') THEN
  RAISE EXCEPTION 'INVALID_CUSTOM_SCOPE' USING ERRCODE='23514';
 END IF;
 IF NEW.system_id IS DISTINCT FROM plan_system
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_systems y WHERE y.id=plan_system AND y.system_type='FOOD')
 OR NEW.commercial_model IS DISTINCT FROM 'SUBSCRIPTION'
 OR NEW.billing_period IS DISTINCT FROM 'MONTHLY' OR NEW.currency IS DISTINCT FROM 'BRL'
 OR NEW.recurring_value IS NULL OR NEW.recurring_value NOT BETWEEN 0.01 AND 9999999.99
 OR NEW.recurring_value<>round(NEW.recurring_value,2)
 OR NEW.setup_value IS NULL OR NEW.setup_value NOT BETWEEN 0 AND 9999999.99
 OR NEW.setup_value<>round(NEW.setup_value,2)
 OR (NEW.maintenance_value IS NOT NULL AND (NEW.maintenance_value NOT BETWEEN 0 AND 9999999.99
    OR NEW.maintenance_value<>round(NEW.maintenance_value,2))) THEN
  RAISE EXCEPTION 'INVALID_CUSTOM_TERMS' USING ERRCODE='23514';
 END IF;
 IF TG_OP='INSERT' AND (NEW.status<>'DRAFT' OR (TG_TABLE_NAME<>'neroxa_proposals' AND NOT coalesce(plan_active,false))) THEN
  RAISE EXCEPTION 'CUSTOM_DRAFT_REQUIRED' USING ERRCODE='23514';
 END IF;

 IF TG_TABLE_NAME='neroxa_proposals' THEN
  IF TG_OP='UPDATE' THEN
   frozen:=OLD.status<>'DRAFT' OR NEW.status<>'DRAFT';
   IF frozen AND (NEW.client_id,NEW.plan_id,NEW.system_id,NEW.commercial_model,NEW.billing_period,
     NEW.recurring_value,NEW.setup_value,NEW.maintenance_value,NEW.currency,NEW.version,
     NEW.custom_scope,NEW.custom_scope_version)
    IS DISTINCT FROM (OLD.client_id,OLD.plan_id,OLD.system_id,OLD.commercial_model,OLD.billing_period,
     OLD.recurring_value,OLD.setup_value,OLD.maintenance_value,OLD.currency,OLD.version,
     OLD.custom_scope,OLD.custom_scope_version) THEN
    RAISE EXCEPTION 'CUSTOM_PROPOSAL_TERMS_FROZEN' USING ERRCODE='23514';
   END IF;
  END IF;
 ELSE
  SELECT * INTO p FROM public.neroxa_proposals WHERE id=NEW.proposal_id FOR SHARE;
  IF NOT FOUND OR p.status IS DISTINCT FROM 'ACCEPTED' OR
   (NEW.client_id,NEW.plan_id,NEW.system_id,NEW.commercial_model,NEW.billing_period,
    NEW.recurring_value,NEW.setup_value,NEW.maintenance_value,NEW.currency,NEW.custom_scope,NEW.custom_scope_version)
    IS DISTINCT FROM
   (p.client_id,p.plan_id,p.system_id,p.commercial_model,p.billing_period,
    p.recurring_value,p.setup_value,p.maintenance_value,p.currency,p.custom_scope,p.custom_scope_version) THEN
   RAISE EXCEPTION 'CUSTOM_CONTRACT_PROPOSAL_MISMATCH' USING ERRCODE='23514';
  END IF;
  IF TG_OP='INSERT' AND NEW.signature_status IS DISTINCT FROM 'NOT_SENT' THEN
   RAISE EXCEPTION 'CUSTOM_DRAFT_REQUIRED' USING ERRCODE='23514';
  END IF;
  IF TG_OP='UPDATE' AND
   (NEW.proposal_id,NEW.version,NEW.custom_scope,NEW.custom_scope_version)
   IS DISTINCT FROM (OLD.proposal_id,OLD.version,OLD.custom_scope,OLD.custom_scope_version) THEN
   RAISE EXCEPTION 'CUSTOM_CONTRACT_TERMS_FROZEN' USING ERRCODE='23514';
  END IF;
 END IF;
 RETURN NEW;
END $function$;
REVOKE ALL ON FUNCTION neroxa_preacceptance.guard_commercial_scope() FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime;

CREATE OR REPLACE FUNCTION neroxa_preacceptance.platform_actor()
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE u uuid:=neroxa_preacceptance.actor();
BEGIN
 IF NOT coalesce(public.neroxa_has_platform_role(ARRAY['SUPER_ADMIN','ADMIN']::public.neroxa_platform_role[]),false)
 THEN RAISE EXCEPTION 'PLATFORM_REQUIRED' USING ERRCODE='42501'; END IF;
 RETURN u;
END $function$;
REVOKE ALL ON FUNCTION neroxa_preacceptance.platform_actor() FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime;

CREATE OR REPLACE FUNCTION neroxa_preacceptance.proposal_document(pid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE p public.neroxa_proposals;
BEGIN
 SELECT * INTO STRICT p FROM public.neroxa_proposals WHERE id=pid FOR SHARE;
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_plans z WHERE z.id=p.plan_id AND z.slug='food-personalizado' AND NOT z.active AND z.system_id=p.system_id)
 OR p.custom_scope_version IS DISTINCT FROM 1 OR jsonb_typeof(p.custom_scope) IS DISTINCT FROM 'array'
 OR p.commercial_model IS DISTINCT FROM 'SUBSCRIPTION' OR p.billing_period IS DISTINCT FROM 'MONTHLY'
 OR p.currency IS DISTINCT FROM 'BRL' OR p.recurring_value IS NULL OR p.recurring_value<=0
 OR p.setup_value IS NULL OR p.setup_value<0 OR nullif(btrim(p.title),'') IS NULL
 THEN RAISE EXCEPTION 'CUSTOM_PROPOSAL_REQUIRED'; END IF;
 RETURN jsonb_build_object('id',p.id,'client_id',p.client_id,'plan_id',p.plan_id,'system_id',p.system_id,
 'version',p.version,'title',p.title,'notes',p.notes,'valid_until',p.valid_until,
 'commercial_model',p.commercial_model,'period',p.billing_period,'currency',p.currency,
 'recurring',p.recurring_value,'setup',p.setup_value,'maintenance',p.maintenance_value,
 'scope',p.custom_scope,'scope_version',p.custom_scope_version,
 'recurring_start','AFTER_DOCUMENTED_OPERATIONAL_ACCEPTANCE','setup_charge','SEPARATE_AS_SIGNED');
END $function$;
REVOKE ALL ON FUNCTION neroxa_preacceptance.proposal_document(uuid) FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime;

CREATE OR REPLACE FUNCTION neroxa_preacceptance.proposal_stage_later_fence()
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
  RAISE EXCEPTION 'PROPOSAL_ONLY_LATER_STAGE_CLOSED' USING ERRCODE='42501';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $function$;
REVOKE ALL ON FUNCTION neroxa_preacceptance.proposal_stage_later_fence() FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime;
CREATE TRIGGER a_proposal_stage_contract_fence BEFORE INSERT OR UPDATE OR DELETE ON public.neroxa_contracts FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.proposal_stage_later_fence();
CREATE TRIGGER a_proposal_stage_subscription_fence BEFORE INSERT OR UPDATE OR DELETE ON public.neroxa_subscriptions FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.proposal_stage_later_fence();
CREATE TRIGGER a_proposal_stage_instance_fence BEFORE INSERT OR UPDATE OR DELETE ON public.neroxa_system_instances FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.proposal_stage_later_fence();
CREATE TRIGGER promissao_contract_scope_guard BEFORE INSERT OR UPDATE OR DELETE ON public.neroxa_contracts FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.guard_commercial_scope();
CREATE TRIGGER promissao_proposal_scope_guard BEFORE INSERT OR UPDATE OR DELETE ON public.neroxa_proposals FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.guard_commercial_scope();
INSERT INTO neroxa_preacceptance.proposal_decisions(proposal_id,actor_id,decision,document)
VALUES('60000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002','ACCEPTED',neroxa_preacceptance.proposal_document('60000000-0000-4000-8000-000000000001'));
INSERT INTO neroxa_preacceptance.negotiated_draft_authorizations
VALUES('60000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','SYNTHETIC ONLY',current_date+1,now()+interval '1 hour',NULL);


-- Exact read/decision transport definitions; synthetic lease, no remote credentials.
CREATE ROLE neroxa_promissao_owner_runtime NOLOGIN;
CREATE SCHEMA neroxa_promissao_transport;
CREATE TABLE neroxa_promissao_transport.lease(channel text PRIMARY KEY,proposal_id uuid NOT NULL,client_id uuid NOT NULL,subject_id uuid NOT NULL,session_id uuid,starts_at timestamptz NOT NULL,expires_at timestamptz NOT NULL,revoked_at timestamptz,session_policy text NOT NULL DEFAULT 'FIXED_SESSION',CHECK((session_policy='FIXED_SESSION' AND session_id IS NOT NULL) OR (session_policy='VALID_OWNER_SESSION' AND channel='owner' AND session_id IS NULL)));
ALTER TABLE neroxa_promissao_transport.lease ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON SCHEMA neroxa_preacceptance,neroxa_promissao_transport FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON ALL TABLES IN SCHEMA neroxa_preacceptance,neroxa_promissao_transport FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_owner_runtime;
CREATE OR REPLACE FUNCTION neroxa_preacceptance.customer_actor(org uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE u uuid:=neroxa_preacceptance.actor();
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_organizations o WHERE o.id=org AND o.active AND o.status NOT IN ('CANCELLED','CANCELED'))
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_organization_members m WHERE m.organization_id=org AND m.user_id=u AND m.active AND m.role='OWNER')
 OR EXISTS(SELECT 1 FROM public.neroxa_platform_members m WHERE m.user_id=u AND m.active)
 THEN RAISE EXCEPTION 'CUSTOMER_OWNER_REQUIRED' USING ERRCODE='42501'; END IF;
 RETURN u;
END $function$;

CREATE OR REPLACE FUNCTION neroxa_preacceptance.decide_proposal(pid uuid, expected jsonb, action text, confirmed boolean)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE p public.neroxa_proposals; u uuid; doc jsonb; d neroxa_preacceptance.proposal_decisions;
BEGIN
 SELECT * INTO STRICT p FROM public.neroxa_proposals WHERE id=pid FOR UPDATE;
 u:=neroxa_preacceptance.customer_actor(p.client_id);
 doc:=neroxa_preacceptance.proposal_document(pid);
 IF confirmed IS DISTINCT FROM true OR expected IS DISTINCT FROM doc OR action IS NULL OR action NOT IN ('ACCEPTED','REJECTED') THEN RAISE EXCEPTION 'PROPOSAL_CONFIRMATION_REQUIRED'; END IF;
 SELECT * INTO d FROM neroxa_preacceptance.proposal_decisions WHERE proposal_id=pid;
 IF FOUND THEN
  IF d.actor_id=u AND d.document=doc AND d.decision=action AND p.status=action THEN RETURN; END IF;
  RAISE EXCEPTION 'PROPOSAL_DECISION_CONFLICT';
 END IF;
 PERFORM neroxa_preacceptance.review_proposal(pid);
 INSERT INTO neroxa_preacceptance.proposal_decisions(proposal_id,actor_id,decision,document) VALUES(pid,u,action,doc);
 UPDATE public.neroxa_proposals SET status=action,accepted_at=CASE WHEN action='ACCEPTED' THEN clock_timestamp() ELSE accepted_at END,
 rejected_at=CASE WHEN action='REJECTED' THEN clock_timestamp() ELSE rejected_at END WHERE id=pid;
 INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
 VALUES(u,p.client_id,'CUSTOM_PROPOSAL_RESPONSE','PROPOSAL',pid,jsonb_build_object('status',action,'version',p.version));
END $function$;

CREATE OR REPLACE FUNCTION neroxa_preacceptance.proposal_stage_authorized(pid uuid, action text)
 RETURNS neroxa_preacceptance.negotiated_draft_authorizations
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE a neroxa_preacceptance.negotiated_draft_authorizations; u uuid:=neroxa_preacceptance.actor();
BEGIN
 SELECT * INTO a FROM neroxa_preacceptance.negotiated_draft_authorizations WHERE proposal_id=pid FOR UPDATE NOWAIT;
 IF NOT FOUND OR a.revoked_at IS NOT NULL OR a.expires_at<=clock_timestamp()
 OR a.valid_until<(clock_timestamp() AT TIME ZONE 'America/Sao_Paulo')::date
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_plans z JOIN public.neroxa_systems y ON y.id=z.system_id
  WHERE z.id=a.plan_id AND z.slug='food-personalizado' AND NOT z.active AND y.active AND y.system_type='FOOD')
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_organizations o WHERE o.id=a.client_id AND o.active AND o.status NOT IN ('CANCELLED','CANCELED'))
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_organization_members m JOIN auth.users au ON au.id=m.user_id
  WHERE m.organization_id=a.client_id AND m.user_id=a.owner_id AND m.active AND m.role='OWNER'
  AND au.deleted_at IS NULL AND au.email_confirmed_at IS NOT NULL AND (au.banned_until IS NULL OR au.banned_until<=clock_timestamp()))
 OR EXISTS(SELECT 1 FROM public.neroxa_platform_members m WHERE m.user_id=a.owner_id AND m.active)
 THEN RAISE EXCEPTION 'PROPOSAL_STAGE_AUTHORIZATION_REQUIRED' USING ERRCODE='42501'; END IF;
 IF action IN ('create_proposal_draft','send_proposal') THEN
  IF u IS DISTINCT FROM a.actor_id OR neroxa_preacceptance.platform_actor() IS DISTINCT FROM u OR auth.jwt()->>'aal' IS DISTINCT FROM 'aal2'
  THEN RAISE EXCEPTION 'PROPOSAL_STAGE_PLATFORM_REQUIRED' USING ERRCODE='42501'; END IF;
 ELSIF action IN ('review_proposal','decide_proposal') THEN
  IF u IS DISTINCT FROM a.owner_id OR neroxa_preacceptance.customer_actor(a.client_id) IS DISTINCT FROM u
  THEN RAISE EXCEPTION 'PROPOSAL_STAGE_OWNER_REQUIRED' USING ERRCODE='42501'; END IF;
 ELSE RAISE EXCEPTION 'COMMERCIAL_ACTION_NOT_ALLOWED' USING ERRCODE='42501';
 END IF;
 RETURN a;
END $function$;

CREATE OR REPLACE FUNCTION neroxa_preacceptance.proposal_stage_write_fence()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE old_plan uuid; new_plan uuid; a record; act text;
BEGIN
 IF TG_OP<>'INSERT' THEN old_plan:=OLD.plan_id; END IF;
 IF TG_OP<>'DELETE' THEN new_plan:=NEW.plan_id; END IF;
 IF old_plan IS DISTINCT FROM TG_ARGV[0]::uuid AND new_plan IS DISTINCT FROM TG_ARGV[0]::uuid THEN
  IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
 END IF;
 IF TG_OP='DELETE' OR current_user<>'postgres' OR current_setting('role',true) IS DISTINCT FROM 'none' OR (
  (session_user='neroxa_promissao_runtime' AND
   ((TG_OP='INSERT' AND current_setting('neroxa_promissao.transport',true)='create_proposal_draft')
    OR (TG_OP='UPDATE' AND OLD.status='DRAFT' AND NEW.status='SENT'
        AND current_setting('neroxa_promissao.transport',true)='send_proposal')))
  OR (session_user='neroxa_promissao_owner_runtime' AND TG_OP='UPDATE'
      AND OLD.status IN ('SENT','NEGOTIATION') AND NEW.status IN ('ACCEPTED','REJECTED')
      AND current_setting('neroxa_promissao.transport',true)='decide_proposal')
 ) IS NOT TRUE THEN RAISE EXCEPTION 'PROPOSAL_STAGE_DIRECT_WRITE_BLOCKED' USING ERRCODE='42501'; END IF;
 IF TG_OP='INSERT' THEN act:='create_proposal_draft';
 ELSIF OLD.status='DRAFT' AND NEW.status='SENT' THEN act:='send_proposal';
 ELSIF OLD.status IN ('SENT','NEGOTIATION') AND NEW.status IN ('ACCEPTED','REJECTED') THEN act:='decide_proposal';
 ELSE RAISE EXCEPTION 'PROPOSAL_STAGE_TRANSITION_BLOCKED' USING ERRCODE='42501'; END IF;
 SELECT * INTO a FROM neroxa_preacceptance.proposal_stage_authorized(NEW.id,act);
 IF NEW.client_id IS DISTINCT FROM a.client_id OR NEW.plan_id IS DISTINCT FROM a.plan_id
 OR NEW.valid_until IS DISTINCT FROM a.valid_until OR NEW.version IS DISTINCT FROM 1
 OR NEW.recurring_value IS DISTINCT FROM 99.90::numeric OR NEW.setup_value IS DISTINCT FROM 149.90::numeric
 OR NEW.maintenance_value IS NOT NULL OR NEW.currency IS DISTINCT FROM 'BRL'
 THEN RAISE EXCEPTION 'PROPOSAL_STAGE_TERMS_MISMATCH' USING ERRCODE='42501'; END IF;
 IF TG_OP='UPDATE' AND (to_jsonb(NEW)-ARRAY['status','sent_at','accepted_at','rejected_at','updated_at'])
 IS DISTINCT FROM (to_jsonb(OLD)-ARRAY['status','sent_at','accepted_at','rejected_at','updated_at'])
 THEN RAISE EXCEPTION 'PROPOSAL_STAGE_TERMS_FROZEN' USING ERRCODE='42501'; END IF;
 RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION neroxa_preacceptance.review_proposal(pid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE p public.neroxa_proposals;
BEGIN
 SELECT * INTO STRICT p FROM public.neroxa_proposals WHERE id=pid FOR SHARE;
 PERFORM neroxa_preacceptance.customer_actor(p.client_id);
 IF p.status NOT IN ('SENT','NEGOTIATION') OR (p.valid_until IS NOT NULL AND p.valid_until<(clock_timestamp() AT TIME ZONE 'America/Sao_Paulo')::date) THEN
  RAISE EXCEPTION 'PROPOSAL_NOT_AVAILABLE';
 END IF;
 RETURN neroxa_preacceptance.proposal_document(pid);
END $function$;

CREATE OR REPLACE FUNCTION neroxa_promissao_transport.decide_proposal(claims jsonb, pid uuid, org uuid, payload jsonb)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
 SELECT neroxa_promissao_transport.mutate('decide_proposal',claims,pid,org,payload)
$function$;

CREATE OR REPLACE FUNCTION neroxa_promissao_transport.mutate(op text, claims jsonb, pid uuid, org uuid, payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE l neroxa_promissao_transport.lease; a neroxa_preacceptance.negotiated_draft_authorizations;
 p public.neroxa_proposals; answer jsonb; channel_name text; u uuid;
 prior_claims text:=current_setting('request.jwt.claims',true);
 prior_action text:=current_setting('neroxa_promissao.transport',true);
BEGIN
 IF current_setting('role',true) IS DISTINCT FROM 'none' THEN RAISE EXCEPTION 'TRANSPORT_DENIED' USING ERRCODE='42501'; END IF;
 IF session_user='neroxa_promissao_runtime' AND op IN ('create_proposal_draft','send_proposal') THEN channel_name:='staff';
 ELSIF session_user='neroxa_promissao_owner_runtime' AND op IN ('review_proposal','decide_proposal') THEN channel_name:='owner';
 ELSE RAISE EXCEPTION 'TRANSPORT_DENIED' USING ERRCODE='42501'; END IF;
 IF pid IS NULL OR org IS NULL OR jsonb_typeof(claims) IS DISTINCT FROM 'object' OR octet_length(claims::text)>4096
 OR (claims-ARRAY['sub','session_id','role','aud','iss','aal','exp'])<>'{}'::jsonb
 OR claims->>'role' IS DISTINCT FROM 'authenticated' OR claims->>'aud' IS DISTINCT FROM 'authenticated'
 OR claims->>'iss' IS DISTINCT FROM 'https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1'
 OR coalesce(claims->>'aal','') NOT IN ('aal1','aal2')
 OR (channel_name='staff' AND claims->>'aal' IS DISTINCT FROM 'aal2')
 OR jsonb_typeof(claims->'exp') IS DISTINCT FROM 'number' OR coalesce(claims->>'exp','') !~ '^[0-9]{1,12}$'
 OR jsonb_typeof(payload) IS DISTINCT FROM 'object' OR octet_length(payload::text)>65536
 THEN RAISE EXCEPTION 'TRANSPORT_CLAIMS_DENIED' USING ERRCODE='42501'; END IF;
 IF (op<>'decide_proposal' AND payload<>'{}'::jsonb)
 OR (op='decide_proposal' AND ((payload-ARRAY['expected','decision','confirmed'])<>'{}'::jsonb
  OR jsonb_typeof(payload->'expected') IS DISTINCT FROM 'object'
  OR coalesce(payload->>'decision','') NOT IN ('ACCEPTED','REJECTED')
  OR payload->'confirmed' IS DISTINCT FROM 'true'::jsonb))
 THEN RAISE EXCEPTION 'TRANSPORT_PAYLOAD_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO l FROM neroxa_promissao_transport.lease WHERE channel=channel_name FOR UPDATE NOWAIT;
 IF NOT FOUND OR l.revoked_at IS NOT NULL OR clock_timestamp()<l.starts_at OR clock_timestamp()>=l.expires_at
 OR (claims->>'exp')::numeric<=extract(epoch FROM clock_timestamp()) OR pid IS DISTINCT FROM l.proposal_id
 OR org IS DISTINCT FROM l.client_id OR claims->>'sub' IS DISTINCT FROM l.subject_id::text
 OR (l.session_policy='FIXED_SESSION' AND claims->>'session_id' IS DISTINCT FROM l.session_id::text)
 OR (l.session_policy='VALID_OWNER_SESSION' AND channel_name IS DISTINCT FROM 'owner')
 OR l.session_policy NOT IN ('FIXED_SESSION','VALID_OWNER_SESSION')
 THEN RAISE EXCEPTION 'TRANSPORT_LEASE_DENIED' USING ERRCODE='42501'; END IF;
 PERFORM set_config('request.jwt.claims',claims::text,true);
 PERFORM set_config('neroxa_promissao.transport',op,true);
 u:=neroxa_preacceptance.actor();
 IF u IS DISTINCT FROM l.subject_id THEN RAISE EXCEPTION 'TRANSPORT_ACTOR_DENIED' USING ERRCODE='42501'; END IF;
 a:=neroxa_preacceptance.proposal_stage_authorized(pid,op);
 IF a.client_id IS DISTINCT FROM org OR (channel_name='staff' AND a.actor_id IS DISTINCT FROM u)
 OR (channel_name='owner' AND a.owner_id IS DISTINCT FROM u)
 THEN RAISE EXCEPTION 'TRANSPORT_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
 CASE op
 WHEN 'create_proposal_draft' THEN answer:=neroxa_preacceptance.create_promissao_negotiated_draft(pid,org,a.plan_id,a.owner_id);
 WHEN 'send_proposal' THEN
  SELECT * INTO STRICT p FROM public.neroxa_proposals WHERE id=pid FOR UPDATE NOWAIT;
  IF p.client_id IS DISTINCT FROM org OR p.plan_id IS DISTINCT FROM a.plan_id OR p.status NOT IN ('DRAFT','SENT')
  THEN RAISE EXCEPTION 'TRANSPORT_SEND_CONFLICT' USING ERRCODE='42501'; END IF;
  IF p.status='DRAFT' THEN
   UPDATE public.neroxa_proposals SET status='SENT',sent_at=clock_timestamp() WHERE id=pid;
   INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
   VALUES(u,org,'CUSTOM_PROPOSAL_SENT','PROPOSAL',pid,jsonb_build_object('billing_started',false));
  END IF;
  answer:=jsonb_build_object('id',pid,'status','SENT','billing_started',false);
 WHEN 'review_proposal' THEN answer:=neroxa_preacceptance.review_proposal(pid);
 WHEN 'decide_proposal' THEN
  PERFORM neroxa_preacceptance.decide_proposal(pid,payload->'expected',payload->>'decision',true);
  answer:=jsonb_build_object('ok',true);
 ELSE RAISE EXCEPTION 'TRANSPORT_DENIED' USING ERRCODE='42501';
 END CASE;
 PERFORM set_config('request.jwt.claims',coalesce(prior_claims,''),true);
 PERFORM set_config('neroxa_promissao.transport',coalesce(prior_action,''),true);
 RETURN answer;
EXCEPTION WHEN OTHERS THEN
 PERFORM set_config('request.jwt.claims',coalesce(prior_claims,''),true);
 PERFORM set_config('neroxa_promissao.transport',coalesce(prior_action,''),true);
 RAISE;
END $function$;

CREATE OR REPLACE FUNCTION neroxa_promissao_transport.review_proposal(claims jsonb, pid uuid, org uuid)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
 SELECT neroxa_promissao_transport.mutate('review_proposal',claims,pid,org,'{}'::jsonb)
$function$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA neroxa_preacceptance,neroxa_promissao_transport FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_owner_runtime;
GRANT USAGE ON SCHEMA neroxa_promissao_transport TO neroxa_promissao_owner_runtime;
GRANT EXECUTE ON FUNCTION neroxa_promissao_transport.review_proposal(jsonb,uuid,uuid),neroxa_promissao_transport.decide_proposal(jsonb,uuid,uuid,jsonb) TO neroxa_promissao_owner_runtime;
ALTER TABLE public.neroxa_proposals ADD COLUMN sent_at timestamptz;
ALTER TABLE public.neroxa_proposals ADD COLUMN updated_at timestamptz DEFAULT now();
CREATE TRIGGER a_proposal_stage_write_fence BEFORE INSERT OR UPDATE OR DELETE ON public.neroxa_proposals FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.proposal_stage_write_fence('50000000-0000-4000-8000-000000000001');
INSERT INTO neroxa_preacceptance.negotiated_draft_authorizations
SELECT '60000000-0000-4000-8000-000000000002',client_id,plan_id,owner_id,actor_id,review_reference,valid_until,expires_at,NULL
FROM neroxa_preacceptance.negotiated_draft_authorizations WHERE proposal_id='60000000-0000-4000-8000-000000000001';
INSERT INTO neroxa_promissao_transport.lease VALUES('owner','60000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002',NULL,now()-interval '1 minute',now()+interval '1 hour',NULL,'VALID_OWNER_SESSION');
INSERT INTO auth.sessions VALUES('20000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000002',NULL);
CREATE FUNCTION public.receipt_claims() RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('sub','10000000-0000-4000-8000-000000000002','session_id','20000000-0000-4000-8000-000000000002','role','authenticated','aud','authenticated','iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1','aal','aal1','exp',floor(extract(epoch FROM clock_timestamp())+3600)::bigint)
$$;
CREATE FUNCTION public.receipt_denied(claims jsonb,expected_error text,pid uuid DEFAULT '60000000-0000-4000-8000-000000000001',org uuid DEFAULT '30000000-0000-4000-8000-000000000001') RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 PERFORM neroxa_promissao_transport.review_proposal(claims,pid,org);
 RAISE EXCEPTION 'UNEXPECTED_READ_SUCCESS';
EXCEPTION WHEN OTHERS THEN
 IF SQLERRM IS DISTINCT FROM expected_error THEN RAISE; END IF;
END $$;
