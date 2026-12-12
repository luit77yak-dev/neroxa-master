-- REVIEW ONLY. Run only in disposable PostgreSQL. No production grants or COMMIT.
-- This is a commercial reservation, not a live Food instance or access entitlement.
CREATE SCHEMA neroxa_preacceptance;
REVOKE ALL ON SCHEMA neroxa_preacceptance FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE neroxa_preacceptance.reservations(
 contract_id uuid PRIMARY KEY REFERENCES public.neroxa_contracts(id) ON DELETE RESTRICT,
 client_id uuid NOT NULL REFERENCES public.neroxa_organizations(id) ON DELETE RESTRICT,
 plan_id uuid NOT NULL REFERENCES public.neroxa_plans(id) ON DELETE RESTRICT,
 contract_version integer NOT NULL CHECK(contract_version>0),
 terms jsonb NOT NULL,
 host text NOT NULL UNIQUE CHECK(host='promissao.neroxa.ia.br'),
 expires_at timestamptz NOT NULL,
 prepared_by uuid NOT NULL,
 prepared_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 state text NOT NULL DEFAULT 'RESERVED' CHECK(state IN ('RESERVED','READY_FOR_ACCEPTANCE','ACCEPTED','STARTING_BILLING','BILLING_STARTED','REVOKED')),
 evidence_sha256 text CHECK(evidence_sha256 ~ '^[a-f0-9]{64}$'),
 ready_at timestamptz,
 accepted_by uuid,
 accepted_at timestamptz,
 subscription_id uuid UNIQUE REFERENCES public.neroxa_subscriptions(id) ON DELETE RESTRICT,
 CHECK((accepted_at IS NULL)=(accepted_by IS NULL)),
 CHECK(state NOT IN ('ACCEPTED','STARTING_BILLING','BILLING_STARTED') OR (accepted_at IS NOT NULL AND evidence_sha256 IS NOT NULL)),
 CHECK((state='BILLING_STARTED')=(subscription_id IS NOT NULL))
);
ALTER TABLE neroxa_preacceptance.reservations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_preacceptance.reservations FROM PUBLIC,anon,authenticated,service_role;

-- Only server-side installer/review owner executes these invoker functions.
-- Browser execution is never granted. Verified JWT claims must be established
-- by a future authenticated server transport, not passed as arguments.
CREATE FUNCTION neroxa_preacceptance.actor() RETURNS uuid
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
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
END $$;
CREATE FUNCTION neroxa_preacceptance.platform_actor() RETURNS uuid
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE u uuid:=neroxa_preacceptance.actor();
BEGIN
 IF NOT coalesce(public.neroxa_has_platform_role(ARRAY['SUPER_ADMIN','ADMIN']::public.neroxa_platform_role[]),false)
 THEN RAISE EXCEPTION 'PLATFORM_REQUIRED' USING ERRCODE='42501'; END IF;
 RETURN u;
END $$;

-- Snapshot exact accepted terms, including persisted negotiated scope. Refuse
-- legacy contracts and the current live schema until custom scope is installed.
CREATE FUNCTION neroxa_preacceptance.signed_terms(cid uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE c public.neroxa_contracts; p public.neroxa_proposals; z public.neroxa_plans; scope jsonb; terms jsonb;
BEGIN
 SELECT * INTO STRICT c FROM public.neroxa_contracts WHERE id=cid FOR UPDATE;
 SELECT * INTO STRICT p FROM public.neroxa_proposals WHERE id=c.proposal_id FOR SHARE;
 SELECT * INTO STRICT z FROM public.neroxa_plans WHERE id=c.plan_id FOR SHARE;
 IF c.status NOT IN ('DRAFT','ACTIVE') OR c.signature_status IS DISTINCT FROM 'SIGNED' OR c.customer_signed_at IS NULL OR c.neroxa_signed_at IS NULL
 OR p.status IS DISTINCT FROM 'ACCEPTED' OR z.slug IS DISTINCT FROM 'food-personalizado' OR NOT z.active
 OR z.system_id IS DISTINCT FROM c.system_id OR NOT EXISTS(SELECT 1 FROM public.neroxa_systems y WHERE y.id=c.system_id AND y.active AND y.system_type='FOOD')
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_organizations o WHERE o.id=c.client_id AND o.active AND o.status NOT IN ('CANCELLED','CANCELED'))
 OR c.commercial_model IS DISTINCT FROM 'SUBSCRIPTION' OR c.billing_period IS DISTINCT FROM 'MONTHLY' OR c.currency IS DISTINCT FROM 'BRL'
 OR c.recurring_value IS NULL OR c.recurring_value<=0 OR c.setup_value IS NULL OR c.setup_value<0
 OR (c.client_id,c.plan_id,c.system_id,c.commercial_model,c.billing_period,c.currency,c.recurring_value,c.setup_value,c.maintenance_value)
 IS DISTINCT FROM (p.client_id,p.plan_id,p.system_id,p.commercial_model,p.billing_period,p.currency,p.recurring_value,p.setup_value,p.maintenance_value)
 OR (SELECT count(DISTINCT party) FROM public.neroxa_contract_signatures WHERE contract_id=c.id AND contract_version=c.version AND party IN ('CUSTOMER','NEROXA') AND signed_at IS NOT NULL)<>2
 THEN RAISE EXCEPTION 'SIGNED_CUSTOM_TERMS_REQUIRED'; END IF;
 scope:=to_jsonb(c)->'custom_scope';
 IF to_jsonb(c)->'custom_scope_version' IS DISTINCT FROM '1'::jsonb OR to_jsonb(p)->'custom_scope_version' IS DISTINCT FROM '1'::jsonb OR scope IS DISTINCT FROM to_jsonb(p)->'custom_scope' OR jsonb_typeof(scope) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'CUSTOM_SCOPE_REQUIRED'; END IF;
 IF jsonb_array_length(scope) NOT BETWEEN 1 AND 11 OR scope IS DISTINCT FROM (SELECT jsonb_agg(v ORDER BY v) FROM (SELECT DISTINCT value v FROM jsonb_array_elements(scope)) q)
 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(scope) v WHERE v NOT IN ('assist_textual','catalogo','central','clientes','cozinha','historico','loja','pdv','registro_externo','suporte','tv'))
 OR (scope?'pdv' AND NOT scope?&ARRAY['catalogo','central']) OR (scope?'assist_textual' AND NOT scope?'pdv')
 OR (scope?'loja' AND NOT scope?'catalogo') OR (scope?|ARRAY['cozinha','historico','registro_externo','tv'] AND NOT scope?'central')
 THEN RAISE EXCEPTION 'INVALID_CUSTOM_SCOPE'; END IF;
 terms:=jsonb_build_object('client_id',c.client_id,'plan_id',c.plan_id,'system_id',c.system_id,'proposal_id',p.id,'proposal_version',p.version,'contract_version',c.version,'recurring',c.recurring_value,'setup',c.setup_value,'maintenance',c.maintenance_value,'currency',c.currency,'period',c.billing_period,'scope',scope,'scope_version',1);
 RETURN terms;
END $$;

CREATE FUNCTION neroxa_preacceptance.prepare(cid uuid, until_at timestamptz) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE u uuid:=neroxa_preacceptance.platform_actor(); t jsonb; r neroxa_preacceptance.reservations;
BEGIN
 t:=neroxa_preacceptance.signed_terms(cid);
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_contracts WHERE id=cid AND status='DRAFT') THEN RAISE EXCEPTION 'DRAFT_SIGNED_REQUIRED'; END IF;
 -- Proposed operational review maximum, not a contractual trial period.
 IF until_at IS NULL OR until_at<=clock_timestamp() OR until_at>clock_timestamp()+interval '14 days' THEN RAISE EXCEPTION 'INVALID_PREACCEPTANCE_WINDOW'; END IF;
 IF EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE contract_id=cid OR (organization_id=(t->>'client_id')::uuid AND plan_id=(t->>'plan_id')::uuid AND status IN ('TRIAL','ACTIVE','PAUSED','PAST_DUE'))) THEN RAISE EXCEPTION 'EXISTING_SUBSCRIPTION_REVIEW_REQUIRED'; END IF;
 IF EXISTS(SELECT 1 FROM public.neroxa_system_domains WHERE domain='promissao.neroxa.ia.br') THEN RAISE EXCEPTION 'HOST_ALREADY_REGISTERED'; END IF;
 INSERT INTO neroxa_preacceptance.reservations(contract_id,client_id,plan_id,contract_version,terms,host,expires_at,prepared_by)
 VALUES(cid,(t->>'client_id')::uuid,(t->>'plan_id')::uuid,(t->>'contract_version')::integer,t,'promissao.neroxa.ia.br',until_at,u)
 ON CONFLICT(contract_id) DO NOTHING;
 SELECT * INTO STRICT r FROM neroxa_preacceptance.reservations WHERE contract_id=cid FOR UPDATE;
 IF r.terms IS DISTINCT FROM t OR r.expires_at IS DISTINCT FROM until_at OR r.state NOT IN ('RESERVED','READY_FOR_ACCEPTANCE') THEN RAISE EXCEPTION 'RESERVATION_CONFLICT'; END IF;
 RETURN jsonb_build_object('state',r.state,'host',r.host,'expires_at',r.expires_at,'billing_started',false);
END $$;
CREATE FUNCTION neroxa_preacceptance.mark_ready(cid uuid, digest text) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE u uuid:=neroxa_preacceptance.platform_actor(); t jsonb:=neroxa_preacceptance.signed_terms(cid);
BEGIN
 IF digest IS NULL OR digest !~ '^[a-f0-9]{64}$' THEN RAISE EXCEPTION 'EVIDENCE_REQUIRED'; END IF;
 UPDATE neroxa_preacceptance.reservations SET state='READY_FOR_ACCEPTANCE',ready_at=clock_timestamp(),evidence_sha256=digest
 WHERE contract_id=cid AND state='RESERVED' AND terms=t AND expires_at>clock_timestamp();
 IF NOT FOUND THEN RAISE EXCEPTION 'RESERVATION_NOT_READY'; END IF;
END $$;
CREATE FUNCTION neroxa_preacceptance.accept(cid uuid, expected_version integer, digest text, confirmed boolean) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE u uuid:=neroxa_preacceptance.actor(); t jsonb:=neroxa_preacceptance.signed_terms(cid); r neroxa_preacceptance.reservations;
BEGIN
 SELECT * INTO STRICT r FROM neroxa_preacceptance.reservations WHERE contract_id=cid FOR UPDATE;
 IF confirmed IS DISTINCT FROM true OR expected_version IS DISTINCT FROM r.contract_version OR digest IS DISTINCT FROM r.evidence_sha256
 OR r.terms IS DISTINCT FROM t OR r.state NOT IN ('READY_FOR_ACCEPTANCE','ACCEPTED') OR r.expires_at<=clock_timestamp()
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_organization_members m WHERE m.organization_id=r.client_id AND m.user_id=u AND m.active AND m.role='OWNER')
 OR EXISTS(SELECT 1 FROM public.neroxa_platform_members m WHERE m.user_id=u AND m.active)
 THEN RAISE EXCEPTION 'CUSTOMER_ACCEPTANCE_DENIED' USING ERRCODE='42501'; END IF;
 IF r.state='ACCEPTED' THEN
  IF r.accepted_by IS DISTINCT FROM u THEN RAISE EXCEPTION 'ACCEPTANCE_CONFLICT'; END IF;
  RETURN;
 END IF;
 UPDATE neroxa_preacceptance.reservations SET state='ACCEPTED',accepted_by=u,accepted_at=clock_timestamp() WHERE contract_id=cid;
END $$;
CREATE FUNCTION neroxa_preacceptance.revoke(cid uuid) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE u uuid:=neroxa_preacceptance.platform_actor();
BEGIN
 PERFORM 1 FROM public.neroxa_contracts WHERE id=cid FOR UPDATE;
 UPDATE neroxa_preacceptance.reservations SET state='REVOKED' WHERE contract_id=cid AND state IN ('RESERVED','READY_FOR_ACCEPTANCE','ACCEPTED');
 IF NOT FOUND THEN RAISE EXCEPTION 'REVOCATION_DENIED'; END IF;
END $$;

-- Fail closed for the personalized plan even if legacy activation is called.
-- Trigger has a fixed read only; no privileged table write. Legacy plans return unchanged.
CREATE FUNCTION neroxa_preacceptance.guard_subscription() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE r neroxa_preacceptance.reservations;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_plans WHERE id=NEW.plan_id AND slug='food-personalizado') THEN RETURN NEW; END IF;
 SELECT * INTO r FROM neroxa_preacceptance.reservations WHERE contract_id=NEW.contract_id FOR UPDATE;
 IF NOT FOUND OR r.state NOT IN ('STARTING_BILLING','BILLING_STARTED') OR r.client_id IS DISTINCT FROM NEW.organization_id OR r.plan_id IS DISTINCT FROM NEW.plan_id OR NEW.price IS DISTINCT FROM (r.terms->>'recurring')::numeric THEN RAISE EXCEPTION 'PREACCEPTANCE_BILLING_BLOCKED' USING ERRCODE='42501'; END IF;
 IF TG_OP='INSERT' AND (r.state<>'STARTING_BILLING' OR NEW.status<>'TRIAL' OR r.expires_at<=clock_timestamp() OR NEW.current_period_start IS DISTINCT FROM (r.accepted_at AT TIME ZONE 'America/Sao_Paulo')::date) THEN RAISE EXCEPTION 'PREACCEPTANCE_BILLING_BLOCKED' USING ERRCODE='42501'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER promissao_preacceptance_subscription_guard BEFORE INSERT ON public.neroxa_subscriptions FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.guard_subscription();
CREATE FUNCTION neroxa_preacceptance.guard_billing() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE r neroxa_preacceptance.reservations; c uuid;
BEGIN
 SELECT s.contract_id INTO c FROM public.neroxa_subscriptions s JOIN public.neroxa_plans p ON p.id=s.plan_id WHERE s.id=NEW.subscription_id AND p.slug='food-personalizado';
 IF NOT FOUND THEN RETURN NEW; END IF;
 SELECT * INTO r FROM neroxa_preacceptance.reservations WHERE contract_id=c FOR UPDATE;
 IF NOT FOUND OR r.state NOT IN ('STARTING_BILLING','BILLING_STARTED') OR NEW.organization_id IS DISTINCT FROM r.client_id THEN RAISE EXCEPTION 'PREACCEPTANCE_BILLING_BLOCKED' USING ERRCODE='42501'; END IF;
 IF r.state='STARTING_BILLING' AND (NEW.status<>'PENDING' OR NEW.paid_at IS NOT NULL OR NEW.amount IS DISTINCT FROM (r.terms->>'recurring')::numeric OR NEW.due_date IS DISTINCT FROM (r.accepted_at AT TIME ZONE 'America/Sao_Paulo')::date OR NEW.reference_month IS DISTINCT FROM date_trunc('month',r.accepted_at AT TIME ZONE 'America/Sao_Paulo')::date) THEN RAISE EXCEPTION 'FIRST_BILLING_MISMATCH'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER promissao_preacceptance_billing_guard BEFORE INSERT ON public.neroxa_billing_records FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.guard_billing();

CREATE FUNCTION neroxa_preacceptance.start_billing(cid uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE u uuid:=neroxa_preacceptance.platform_actor(); t jsonb:=neroxa_preacceptance.signed_terms(cid); r neroxa_preacceptance.reservations; sid uuid;
BEGIN
 SELECT * INTO STRICT r FROM neroxa_preacceptance.reservations WHERE contract_id=cid FOR UPDATE;
 IF r.terms IS DISTINCT FROM t THEN RAISE EXCEPTION 'SIGNED_TERMS_CHANGED'; END IF;
 IF r.state='BILLING_STARTED' THEN RETURN r.subscription_id; END IF;
 IF r.state<>'ACCEPTED' OR r.expires_at<=clock_timestamp() THEN RAISE EXCEPTION 'ACCEPTANCE_REQUIRED'; END IF;
 -- Existing official activation bills current_date. Never silently shift cycle.
 IF current_date IS DISTINCT FROM (r.accepted_at AT TIME ZONE 'America/Sao_Paulo')::date OR current_date IS DISTINCT FROM (clock_timestamp() AT TIME ZONE 'America/Sao_Paulo')::date THEN RAISE EXCEPTION 'ACCEPTANCE_DATE_RECONCILIATION_REQUIRED'; END IF;
 IF EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE contract_id=cid) THEN RAISE EXCEPTION 'EXISTING_SUBSCRIPTION_REVIEW_REQUIRED'; END IF;
 -- This transient state is set only inside the private, atomic operation.
 UPDATE neroxa_preacceptance.reservations SET state='STARTING_BILLING' WHERE contract_id=cid;
 sid:=public.activate_neroxa_contract_and_subscription(cid);
 IF sid IS NULL OR NOT EXISTS(SELECT 1 FROM public.neroxa_subscriptions s WHERE s.id=sid AND s.contract_id=cid AND s.status='TRIAL' AND s.price=(t->>'recurring')::numeric)
 OR (SELECT count(*) FROM public.neroxa_billing_records WHERE subscription_id=sid)<>1
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_billing_records WHERE subscription_id=sid AND status='PENDING' AND paid_at IS NULL AND amount=(t->>'recurring')::numeric) THEN RAISE EXCEPTION 'OFFICIAL_ACTIVATION_READBACK_MISMATCH'; END IF;
 UPDATE neroxa_preacceptance.reservations SET state='BILLING_STARTED',subscription_id=sid WHERE contract_id=cid;
 RETURN sid;
END $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA neroxa_preacceptance FROM PUBLIC,anon,authenticated,service_role;
-- HOLD: no admission or production grant, no COMMIT.
