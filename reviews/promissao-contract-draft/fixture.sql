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
