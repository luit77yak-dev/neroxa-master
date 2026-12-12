-- HOLD. Private review functions; no production grants or transport.
-- The packet binds the exact full text as well as the structured commercial terms.
CREATE TABLE neroxa_preacceptance.proposal_decisions(
 proposal_id uuid PRIMARY KEY REFERENCES public.neroxa_proposals(id) ON DELETE RESTRICT,
 actor_id uuid NOT NULL, decision text NOT NULL CHECK(decision IN ('ACCEPTED','REJECTED')),
 document jsonb NOT NULL, decided_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE TABLE neroxa_preacceptance.contract_packets(
 contract_id uuid PRIMARY KEY REFERENCES public.neroxa_contracts(id) ON DELETE RESTRICT,
 document jsonb NOT NULL, issued_by uuid NOT NULL,
 customer_by uuid, customer_at timestamptz, neroxa_by uuid, neroxa_at timestamptz,
 CHECK((customer_by IS NULL)=(customer_at IS NULL)),
 CHECK((neroxa_by IS NULL)=(neroxa_at IS NULL)),
 CHECK(neroxa_by IS NULL OR (customer_by IS NOT NULL AND neroxa_by<>customer_by))
);
ALTER TABLE neroxa_preacceptance.proposal_decisions ENABLE ROW LEVEL SECURITY;
ALTER TABLE neroxa_preacceptance.contract_packets ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_preacceptance.proposal_decisions,neroxa_preacceptance.contract_packets FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION neroxa_preacceptance.customer_actor(org uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE u uuid:=neroxa_preacceptance.actor();
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_organizations o WHERE o.id=org AND o.active AND o.status NOT IN ('CANCELLED','CANCELED'))
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_organization_members m WHERE m.organization_id=org AND m.user_id=u AND m.active AND m.role='OWNER')
 OR EXISTS(SELECT 1 FROM public.neroxa_platform_members m WHERE m.user_id=u AND m.active)
 THEN RAISE EXCEPTION 'CUSTOMER_OWNER_REQUIRED' USING ERRCODE='42501'; END IF;
 RETURN u;
END $$;
CREATE FUNCTION neroxa_preacceptance.proposal_document(pid uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE p public.neroxa_proposals;
BEGIN
 SELECT * INTO STRICT p FROM public.neroxa_proposals WHERE id=pid FOR SHARE;
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_plans z WHERE z.id=p.plan_id AND z.slug='food-personalizado' AND z.active AND z.system_id=p.system_id)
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
END $$;
-- A complete document must be attached to the exact contract and proposal version.
-- No browser/service grant or dispatcher action for registration. A separately
-- authorized review/installation procedure must verify the actual legal instrument.
CREATE TABLE neroxa_preacceptance.contract_instruments(
 contract_id uuid PRIMARY KEY REFERENCES public.neroxa_contracts(id) ON DELETE RESTRICT,
 contract_version integer NOT NULL CHECK(contract_version>0),
 proposal_snapshot jsonb NOT NULL,
 body text NOT NULL CHECK(length(btrim(body)) BETWEEN 100 AND 12000),
 body_sha256 text NOT NULL CHECK(body_sha256 ~ '^[a-f0-9]{64}$'),
 review_reference text NOT NULL CHECK(length(btrim(review_reference)) BETWEEN 3 AND 300),
 registered_by uuid NOT NULL,
 registered_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK(body_sha256=encode(sha256(convert_to(body,'UTF8')),'hex'))
);
ALTER TABLE neroxa_preacceptance.contract_instruments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_preacceptance.contract_instruments FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION neroxa_preacceptance.register_instrument(cid uuid,version_no integer,body_text text,review_ref text) RETURNS text
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE u uuid:=neroxa_preacceptance.platform_actor(); c public.neroxa_contracts; doc jsonb; h text; prev neroxa_preacceptance.contract_instruments;
BEGIN
 SELECT * INTO STRICT c FROM public.neroxa_contracts WHERE id=cid FOR UPDATE;
 IF c.status IS DISTINCT FROM 'DRAFT' OR c.signature_status IS DISTINCT FROM 'NOT_SENT'
 OR c.version IS DISTINCT FROM version_no OR EXISTS(SELECT 1 FROM neroxa_preacceptance.contract_packets p WHERE p.contract_id=cid)
 THEN RAISE EXCEPTION 'INSTRUMENT_DRAFT_REQUIRED'; END IF;
 IF body_text IS NULL OR length(btrim(body_text)) NOT BETWEEN 100 AND 12000
 OR body_text ~* '\[(a pactuar|a confirmar|preencher|●|pendente)[^]]*\]'
 OR review_ref IS NULL OR length(btrim(review_ref)) NOT BETWEEN 3 AND 300
 THEN RAISE EXCEPTION 'INSTRUMENT_INCOMPLETE'; END IF;
 doc:=neroxa_preacceptance.proposal_document(c.proposal_id);
 IF NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.proposal_decisions d WHERE d.proposal_id=c.proposal_id AND d.decision='ACCEPTED' AND d.document=doc)
 THEN RAISE EXCEPTION 'ACCEPTED_CUSTOM_PROPOSAL_REQUIRED'; END IF;
 h:=pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(body_text,'UTF8')),'hex');
 INSERT INTO neroxa_preacceptance.contract_instruments(contract_id,contract_version,proposal_snapshot,body,body_sha256,review_reference,registered_by)
 VALUES(cid,version_no,doc,body_text,h,btrim(review_ref),u) ON CONFLICT(contract_id) DO NOTHING;
 SELECT * INTO STRICT prev FROM neroxa_preacceptance.contract_instruments WHERE contract_id=cid;
 IF prev.contract_version IS DISTINCT FROM version_no OR prev.proposal_snapshot IS DISTINCT FROM doc OR prev.body IS DISTINCT FROM body_text
 OR prev.review_reference IS DISTINCT FROM btrim(review_ref) OR prev.registered_by IS DISTINCT FROM u
 THEN RAISE EXCEPTION 'INSTRUMENT_IMMUTABLE'; END IF;
 RETURN h;
END $$;
CREATE FUNCTION neroxa_preacceptance.prevent_instrument_change() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
BEGIN
 RAISE EXCEPTION 'INSTRUMENT_IMMUTABLE';
END $$;
CREATE TRIGGER promissao_instrument_immutable BEFORE UPDATE OR DELETE ON neroxa_preacceptance.contract_instruments
 FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.prevent_instrument_change();

-- Canonical timestamp rendering, independent of connection/session TimeZone.
CREATE FUNCTION neroxa_preacceptance.contract_document(cid uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' SET timezone='UTC' AS $$
DECLARE c public.neroxa_contracts; p jsonb; i neroxa_preacceptance.contract_instruments;
BEGIN
 SELECT * INTO STRICT c FROM public.neroxa_contracts WHERE id=cid FOR SHARE;
 p:=neroxa_preacceptance.proposal_document(c.proposal_id);
 SELECT * INTO i FROM neroxa_preacceptance.contract_instruments WHERE contract_id=cid;
 IF NOT FOUND OR i.contract_version IS DISTINCT FROM c.version OR i.proposal_snapshot IS DISTINCT FROM p
 THEN RAISE EXCEPTION 'INSTRUMENT_REQUIRED'; END IF;
 IF NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.proposal_decisions d WHERE d.proposal_id=c.proposal_id AND d.decision='ACCEPTED' AND d.document=p)
 OR c.client_id IS DISTINCT FROM (p->>'client_id')::uuid OR c.plan_id IS DISTINCT FROM (p->>'plan_id')::uuid
 OR c.system_id IS DISTINCT FROM (p->>'system_id')::uuid OR c.custom_scope IS DISTINCT FROM p->'scope'
 OR c.custom_scope_version IS DISTINCT FROM (p->>'scope_version')::integer
 OR c.commercial_model IS DISTINCT FROM p->>'commercial_model' OR c.billing_period IS DISTINCT FROM p->>'period'
 OR c.currency IS DISTINCT FROM p->>'currency' OR c.recurring_value IS DISTINCT FROM (p->>'recurring')::numeric
 OR c.setup_value IS DISTINCT FROM (p->>'setup')::numeric OR c.maintenance_value IS DISTINCT FROM (p->>'maintenance')::numeric
 OR nullif(btrim(c.title),'') IS NULL OR nullif(btrim(c.contract_number),'') IS NULL OR c.issued_at IS NULL
 OR nullif(btrim(c.neroxa_legal_name),'') IS NULL OR nullif(btrim(c.neroxa_tax_id),'') IS NULL
 THEN RAISE EXCEPTION 'CUSTOM_CONTRACT_DOCUMENT_MISMATCH'; END IF;
 RETURN jsonb_build_object('contract_id',c.id,'version',c.version,'title',c.title,'number',c.contract_number,
 'issued_at',c.issued_at,'term_months',c.term_months,'provider_legal_name',c.neroxa_legal_name,
 'provider_tax_id',c.neroxa_tax_id,'provider_trade_name',c.neroxa_trade_name,'provider_type',c.neroxa_entity_type,
 'proposal',p,'instrument',jsonb_build_object('body',i.body,'sha256',i.body_sha256,'version',i.contract_version),
 'operational_acceptance_is_separate',true,'no_monthly_charge_before_acceptance',true);
END $$;

CREATE FUNCTION neroxa_preacceptance.review_proposal(pid uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE p public.neroxa_proposals;
BEGIN
 SELECT * INTO STRICT p FROM public.neroxa_proposals WHERE id=pid FOR SHARE;
 PERFORM neroxa_preacceptance.customer_actor(p.client_id);
 IF p.status NOT IN ('SENT','NEGOTIATION') OR (p.valid_until IS NOT NULL AND p.valid_until<(clock_timestamp() AT TIME ZONE 'America/Sao_Paulo')::date) THEN
  RAISE EXCEPTION 'PROPOSAL_NOT_AVAILABLE';
 END IF;
 RETURN neroxa_preacceptance.proposal_document(pid);
END $$;
CREATE FUNCTION neroxa_preacceptance.decide_proposal(pid uuid, expected jsonb, action text, confirmed boolean) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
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
END $$;
CREATE FUNCTION neroxa_preacceptance.issue_contract(cid uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE u uuid:=neroxa_preacceptance.platform_actor(); c public.neroxa_contracts; doc jsonb; packet neroxa_preacceptance.contract_packets;
BEGIN
 SELECT * INTO STRICT c FROM public.neroxa_contracts WHERE id=cid FOR UPDATE;
 IF c.status<>'DRAFT' OR NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.proposal_decisions d WHERE d.proposal_id=c.proposal_id AND d.decision='ACCEPTED' AND d.document=neroxa_preacceptance.proposal_document(c.proposal_id)) THEN
  RAISE EXCEPTION 'ACCEPTED_CUSTOM_PROPOSAL_REQUIRED';
 END IF;
 SELECT * INTO packet FROM neroxa_preacceptance.contract_packets WHERE contract_id=cid;
 IF FOUND THEN
  IF c.signature_status NOT IN ('PENDING_CUSTOMER','PENDING_NEROXA','SIGNED') OR packet.document IS DISTINCT FROM neroxa_preacceptance.contract_document(cid) THEN RAISE EXCEPTION 'CONTRACT_PACKET_CONFLICT'; END IF;
  RETURN packet.document;
 END IF;
 IF c.signature_status IS DISTINCT FROM 'NOT_SENT' THEN RAISE EXCEPTION 'UNISSUED_CONTRACT_REQUIRED'; END IF;
 IF NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.contract_instruments i WHERE i.contract_id=cid AND i.contract_version=c.version)
 THEN RAISE EXCEPTION 'INSTRUMENT_REQUIRED'; END IF;
 PERFORM public.send_neroxa_contract_for_signature(cid);
 doc:=neroxa_preacceptance.contract_document(cid);
 INSERT INTO neroxa_preacceptance.contract_packets(contract_id,document,issued_by) VALUES(cid,doc,u);
 INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
 VALUES(u,c.client_id,'CUSTOM_CONTRACT_ISSUED','CONTRACT',cid,jsonb_build_object('version',c.version));
 RETURN doc;
END $$;
CREATE FUNCTION neroxa_preacceptance.review_contract(cid uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE c public.neroxa_contracts; packet neroxa_preacceptance.contract_packets;
BEGIN
 SELECT * INTO STRICT c FROM public.neroxa_contracts WHERE id=cid FOR SHARE;
 PERFORM neroxa_preacceptance.customer_actor(c.client_id);
 SELECT * INTO STRICT packet FROM neroxa_preacceptance.contract_packets WHERE contract_id=cid;
 IF c.status<>'DRAFT' OR c.signature_status NOT IN ('PENDING_CUSTOMER','PENDING_NEROXA','SIGNED')
 OR packet.document IS DISTINCT FROM neroxa_preacceptance.contract_document(cid) THEN RAISE EXCEPTION 'CONTRACT_PACKET_CONFLICT'; END IF;
 RETURN packet.document;
END $$;
CREATE FUNCTION neroxa_preacceptance.customer_sign(cid uuid,expected jsonb,name text,confirmed boolean) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE c public.neroxa_contracts; packet neroxa_preacceptance.contract_packets; u uuid; at_time timestamptz:=clock_timestamp();
BEGIN
 SELECT * INTO STRICT c FROM public.neroxa_contracts WHERE id=cid FOR UPDATE;
 u:=neroxa_preacceptance.customer_actor(c.client_id);
 SELECT * INTO STRICT packet FROM neroxa_preacceptance.contract_packets WHERE contract_id=cid FOR UPDATE;
 IF confirmed IS DISTINCT FROM true OR expected IS DISTINCT FROM neroxa_preacceptance.review_contract(cid)
 OR name IS NULL OR length(btrim(name)) NOT BETWEEN 3 AND 300 THEN RAISE EXCEPTION 'CUSTOMER_SIGNATURE_CONFIRMATION_REQUIRED'; END IF;
 IF packet.customer_by IS NOT NULL THEN
  IF packet.customer_by=u AND c.customer_signer_name=btrim(name) AND c.signature_status IN ('PENDING_NEROXA','SIGNED') THEN RETURN; END IF;
  RAISE EXCEPTION 'CUSTOMER_SIGNATURE_CONFLICT';
 END IF;
 IF c.signature_status IS DISTINCT FROM 'PENDING_CUSTOMER' THEN RAISE EXCEPTION 'CUSTOMER_SIGNATURE_NOT_PENDING'; END IF;
 INSERT INTO public.neroxa_contract_signatures(contract_id,party,signer_user_id,signer_name,signer_role,signed_at,contract_version)
 VALUES(cid,'CUSTOMER',u,btrim(name),'OWNER',at_time,c.version);
 UPDATE neroxa_preacceptance.contract_packets SET customer_by=u,customer_at=at_time WHERE contract_id=cid;
 UPDATE public.neroxa_contracts SET signature_status='PENDING_NEROXA',customer_signer_name=btrim(name),customer_signed_at=at_time WHERE id=cid;
 INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
 VALUES(u,c.client_id,'CUSTOM_CONTRACT_CUSTOMER_SIGNED','CONTRACT',cid,jsonb_build_object('version',c.version));
END $$;
CREATE FUNCTION neroxa_preacceptance.provider_sign(cid uuid,expected jsonb,name text,signer_role text,confirmed boolean) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE c public.neroxa_contracts; packet neroxa_preacceptance.contract_packets; u uuid:=neroxa_preacceptance.platform_actor();
BEGIN
 SELECT * INTO STRICT c FROM public.neroxa_contracts WHERE id=cid FOR UPDATE;
 SELECT * INTO STRICT packet FROM neroxa_preacceptance.contract_packets WHERE contract_id=cid FOR UPDATE;
 IF confirmed IS DISTINCT FROM true OR c.status<>'DRAFT' OR expected IS DISTINCT FROM packet.document OR packet.document IS DISTINCT FROM neroxa_preacceptance.contract_document(cid)
 OR packet.customer_by IS NULL OR packet.customer_by=u OR name IS NULL OR signer_role IS NULL
 OR length(btrim(name)) NOT BETWEEN 3 AND 300 OR length(btrim(signer_role)) NOT BETWEEN 2 AND 100 THEN RAISE EXCEPTION 'PROVIDER_SIGNATURE_CONFIRMATION_REQUIRED'; END IF;
 IF packet.neroxa_by IS NOT NULL THEN
  IF packet.neroxa_by=u AND c.signature_status='SIGNED' AND c.neroxa_signer_name=btrim(name) AND c.neroxa_signer_role=btrim(signer_role) THEN RETURN; END IF;
  RAISE EXCEPTION 'PROVIDER_SIGNATURE_CONFLICT';
 END IF;
 IF c.signature_status IS DISTINCT FROM 'PENDING_NEROXA' THEN RAISE EXCEPTION 'PROVIDER_SIGNATURE_NOT_PENDING'; END IF;
 UPDATE neroxa_preacceptance.contract_packets SET neroxa_by=u,neroxa_at=clock_timestamp() WHERE contract_id=cid;
 IF public.sign_neroxa_contract(cid,btrim(name),btrim(signer_role)) IS DISTINCT FROM true THEN RAISE EXCEPTION 'PROVIDER_SIGNATURE_FAILED'; END IF;
 INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
 VALUES(u,c.client_id,'CUSTOM_CONTRACT_PROVIDER_SIGNED','CONTRACT',cid,jsonb_build_object('version',c.version));
END $$;
-- Fail closed on unsupported custom signature/decision transitions. Existing legacy
-- rows return unchanged. The scope guard remains the separate prerequisite.
CREATE FUNCTION neroxa_preacceptance.guard_custom_decision() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
-- Do not resolve private composite types before the legacy-plan early return.
-- Private reads remain invoker-only and fail closed for unauthorized custom writes.
DECLARE packet record; d record;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_plans p WHERE p.id=NEW.plan_id AND p.slug='food-personalizado') THEN RETURN NEW; END IF;
 IF TG_TABLE_NAME='neroxa_proposals' THEN
  IF NEW.status IN ('ACCEPTED','REJECTED') AND NEW.status IS DISTINCT FROM OLD.status THEN
   SELECT * INTO d FROM neroxa_preacceptance.proposal_decisions WHERE proposal_id=NEW.id;
   IF NOT FOUND OR d.decision IS DISTINCT FROM NEW.status THEN RAISE EXCEPTION 'CUSTOM_DECISION_REQUIRED' USING ERRCODE='42501'; END IF;
  END IF;
  IF OLD.status<>'DRAFT' AND (NEW.title,NEW.notes,NEW.valid_until) IS DISTINCT FROM (OLD.title,OLD.notes,OLD.valid_until) THEN RAISE EXCEPTION 'CUSTOM_DOCUMENT_FROZEN'; END IF;
 ELSE
  SELECT * INTO packet FROM neroxa_preacceptance.contract_packets WHERE contract_id=NEW.id;
  IF FOUND AND (NEW.title,NEW.contract_number,NEW.issued_at,NEW.term_months,NEW.neroxa_entity_type,NEW.neroxa_trade_name,NEW.neroxa_legal_name,NEW.neroxa_tax_id)
    IS DISTINCT FROM (OLD.title,OLD.contract_number,OLD.issued_at,OLD.term_months,OLD.neroxa_entity_type,OLD.neroxa_trade_name,OLD.neroxa_legal_name,OLD.neroxa_tax_id)
  THEN RAISE EXCEPTION 'CUSTOM_DOCUMENT_FROZEN'; END IF;
  IF NEW.signature_status IS DISTINCT FROM OLD.signature_status THEN
   IF NEW.signature_status='PENDING_NEROXA' AND (NOT FOUND OR packet.customer_by IS NULL OR NEW.customer_signed_at IS DISTINCT FROM packet.customer_at)
   THEN RAISE EXCEPTION 'CUSTOM_SIGNATURE_REQUIRED' USING ERRCODE='42501'; END IF;
   IF NEW.signature_status='SIGNED' AND (NOT FOUND OR packet.customer_by IS NULL OR packet.neroxa_by IS NULL OR NEW.neroxa_signer_user_id IS DISTINCT FROM packet.neroxa_by)
   THEN RAISE EXCEPTION 'CUSTOM_SIGNATURE_REQUIRED' USING ERRCODE='42501'; END IF;
  END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER promissao_custom_proposal_decision_guard BEFORE UPDATE ON public.neroxa_proposals FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.guard_custom_decision();
CREATE TRIGGER promissao_custom_contract_signature_guard BEFORE UPDATE ON public.neroxa_contracts FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.guard_custom_decision();
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA neroxa_preacceptance FROM PUBLIC,anon,authenticated,service_role;
-- No admission; future authenticated server transport and full instrument still required.
