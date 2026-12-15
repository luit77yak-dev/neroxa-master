-- Synthetic schema extension. Never apply this file outside a disposable database.
-- Function bodies below were recovered by read-only pg_get_functiondef, 15/12/2026.
SET timezone='UTC';
CREATE ROLE neroxa_promissao_owner_runtime NOLOGIN;
CREATE SCHEMA neroxa_promissao_transport;
REVOKE ALL ON SCHEMA neroxa_preacceptance,neroxa_promissao_transport FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE public.neroxa_contract_signatures(
 contract_id uuid REFERENCES public.neroxa_contracts(id),party text,signer_user_id uuid,signer_name text,
 signer_role text,signed_at timestamptz,contract_version integer,
 PRIMARY KEY(contract_id,party,contract_version));
CREATE TABLE public.neroxa_platform_settings(key text PRIMARY KEY,value jsonb NOT NULL);
INSERT INTO public.neroxa_platform_settings VALUES('legal_profile',
 '{"legal_name":"Synthetic Provider","trade_name":"Synthetic NEROXA","tax_id":"SYNTHETIC","signer_name":"Synthetic Provider","signer_role":"Responsible"}');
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

CREATE TABLE neroxa_preacceptance.instrument_registration_approvals(
 contract_id uuid PRIMARY KEY REFERENCES public.neroxa_contracts(id) ON DELETE RESTRICT,
 operator_id uuid NOT NULL REFERENCES auth.users(id),
 contract_snapshot jsonb NOT NULL CHECK(jsonb_typeof(contract_snapshot)='object'),
 proposal_snapshot jsonb NOT NULL CHECK(jsonb_typeof(proposal_snapshot)='object'),
 body_sha256 text NOT NULL CHECK(body_sha256 ~ '^[a-f0-9]{64}$'),
 review_reference text NOT NULL CHECK(length(btrim(review_reference)) BETWEEN 3 AND 300),
 expires_at timestamptz NOT NULL,
 revoked_at timestamptz
);
ALTER TABLE neroxa_preacceptance.instrument_registration_approvals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_preacceptance.instrument_registration_approvals FROM PUBLIC,anon,authenticated,service_role;

-- Native verified request identity: no claims supplied as function arguments.
-- No generic schema access, no issuance, signatures, or billing.

CREATE OR REPLACE FUNCTION neroxa_preacceptance.contract_document(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
AS $function$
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
END $function$;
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
CREATE OR REPLACE FUNCTION neroxa_preacceptance.customer_sign(cid uuid, expected jsonb, name text, confirmed boolean)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
END $function$;
CREATE OR REPLACE FUNCTION neroxa_preacceptance.guard_custom_decision()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
END $function$;
CREATE OR REPLACE FUNCTION neroxa_preacceptance.issue_contract(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
END $function$;
CREATE OR REPLACE FUNCTION neroxa_preacceptance.prevent_instrument_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 RAISE EXCEPTION 'INSTRUMENT_IMMUTABLE';
END $function$;
CREATE OR REPLACE FUNCTION neroxa_preacceptance.provider_sign(cid uuid, expected jsonb, name text, signer_role text, confirmed boolean)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
END $function$;
CREATE OR REPLACE FUNCTION neroxa_preacceptance.register_instrument(cid uuid, version_no integer, body_text text, review_ref text)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
END $function$;
CREATE OR REPLACE FUNCTION neroxa_preacceptance.review_contract(cid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE c public.neroxa_contracts; packet neroxa_preacceptance.contract_packets;
BEGIN
 SELECT * INTO STRICT c FROM public.neroxa_contracts WHERE id=cid FOR SHARE;
 PERFORM neroxa_preacceptance.customer_actor(c.client_id);
 SELECT * INTO STRICT packet FROM neroxa_preacceptance.contract_packets WHERE contract_id=cid;
 IF c.status<>'DRAFT' OR c.signature_status NOT IN ('PENDING_CUSTOMER','PENDING_NEROXA','SIGNED')
 OR packet.document IS DISTINCT FROM neroxa_preacceptance.contract_document(cid) THEN RAISE EXCEPTION 'CONTRACT_PACKET_CONFLICT'; END IF;
 RETURN packet.document;
END $function$;
CREATE OR REPLACE FUNCTION neroxa_preacceptance.signature_authorized(cid uuid, expected jsonb, party text, signer_name text, signer_role text, writing boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
END $function$;
CREATE OR REPLACE FUNCTION public.neroxa_register_reviewed_instrument_v1(cid uuid, version_no integer, body_text text, expected_sha256 text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE u uuid; c public.neroxa_contracts; a neroxa_preacceptance.instrument_registration_approvals;
 doc jsonb; digest text; h text; registered neroxa_preacceptance.contract_instruments; existed boolean;
BEGIN
 IF current_setting('role',true) IS DISTINCT FROM 'authenticated'
 OR auth.jwt()->>'aal' IS DISTINCT FROM 'aal2'
 THEN RAISE EXCEPTION 'INSTRUMENT_REGISTRATION_DENIED' USING ERRCODE='42501'; END IF;
 u:=neroxa_preacceptance.platform_actor();
 IF cid IS NULL OR version_no IS NULL OR version_no<1 OR body_text IS NULL
 OR length(btrim(body_text)) NOT BETWEEN 100 AND 12000 OR octet_length(body_text)>48000
 OR expected_sha256 IS NULL OR expected_sha256 !~ '^[a-f0-9]{64}$'
 OR body_text ~* '(minuta confidencial|minuta não assinável|não assinar sem revisão)'
 THEN RAISE EXCEPTION 'INSTRUMENT_REGISTRATION_DENIED' USING ERRCODE='42501'; END IF;
 digest:=encode(sha256(convert_to(body_text,'UTF8')),'hex');
 IF digest IS DISTINCT FROM expected_sha256
 THEN RAISE EXCEPTION 'INSTRUMENT_REGISTRATION_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO c FROM public.neroxa_contracts WHERE id=cid FOR UPDATE;
 IF NOT FOUND OR c.status IS DISTINCT FROM 'DRAFT' OR c.signature_status IS DISTINCT FROM 'NOT_SENT'
 OR c.version IS DISTINCT FROM version_no
 THEN RAISE EXCEPTION 'INSTRUMENT_REGISTRATION_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO a FROM neroxa_preacceptance.instrument_registration_approvals WHERE contract_id=cid FOR SHARE;
 IF NOT FOUND OR a.operator_id IS DISTINCT FROM u OR a.revoked_at IS NOT NULL
 OR a.expires_at<=clock_timestamp() OR a.body_sha256 IS DISTINCT FROM digest
 OR a.contract_snapshot IS DISTINCT FROM to_jsonb(c)
 THEN RAISE EXCEPTION 'INSTRUMENT_REGISTRATION_DENIED' USING ERRCODE='42501'; END IF;
 doc:=neroxa_preacceptance.proposal_document(c.proposal_id);
 IF a.proposal_snapshot IS DISTINCT FROM doc
 OR c.client_id IS DISTINCT FROM (doc->>'client_id')::uuid
 OR c.plan_id IS DISTINCT FROM (doc->>'plan_id')::uuid
 OR c.system_id IS DISTINCT FROM (doc->>'system_id')::uuid
 OR c.custom_scope IS DISTINCT FROM doc->'scope'
 OR c.custom_scope_version IS DISTINCT FROM (doc->>'scope_version')::integer
 OR c.commercial_model IS DISTINCT FROM doc->>'commercial_model'
 OR c.billing_period IS DISTINCT FROM doc->>'period'
 OR c.currency IS DISTINCT FROM doc->>'currency'
 OR c.recurring_value IS DISTINCT FROM (doc->>'recurring')::numeric
 OR c.setup_value IS DISTINCT FROM (doc->>'setup')::numeric
 OR c.maintenance_value IS DISTINCT FROM (doc->>'maintenance')::numeric
 THEN RAISE EXCEPTION 'INSTRUMENT_REGISTRATION_DENIED' USING ERRCODE='42501'; END IF;
 -- Lock live identities against concurrent revocation for this operation.
 PERFORM 1 FROM auth.sessions s JOIN auth.users au ON au.id=s.user_id
 WHERE s.id=(auth.jwt()->>'session_id')::uuid AND s.user_id=u
 AND (s.not_after IS NULL OR s.not_after>clock_timestamp())
 AND au.deleted_at IS NULL AND au.email_confirmed_at IS NOT NULL
 AND (au.banned_until IS NULL OR au.banned_until<=clock_timestamp()) FOR SHARE OF s,au;
 IF NOT FOUND THEN RAISE EXCEPTION 'INSTRUMENT_REGISTRATION_DENIED' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM public.neroxa_platform_members m WHERE m.user_id=u AND m.active
 AND m.role IN ('SUPER_ADMIN','ADMIN') FOR SHARE;
 IF NOT FOUND OR a.expires_at<=clock_timestamp()
 THEN RAISE EXCEPTION 'INSTRUMENT_REGISTRATION_DENIED' USING ERRCODE='42501'; END IF;
 SELECT EXISTS(SELECT 1 FROM neroxa_preacceptance.contract_instruments i WHERE i.contract_id=cid) INTO existed;
 h:=neroxa_preacceptance.register_instrument(cid,version_no,body_text,a.review_reference);
 SELECT * INTO STRICT registered FROM neroxa_preacceptance.contract_instruments i WHERE i.contract_id=cid;
 IF h IS DISTINCT FROM digest OR registered.body_sha256 IS DISTINCT FROM digest
 OR registered.registered_by IS DISTINCT FROM u OR registered.proposal_snapshot IS DISTINCT FROM doc
 THEN RAISE EXCEPTION 'INSTRUMENT_REGISTRATION_READBACK_FAILED'; END IF;
 IF NOT existed THEN
  INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
  VALUES(u,c.client_id,'CUSTOM_INSTRUMENT_REGISTERED','CONTRACT',cid,jsonb_build_object('version',version_no,'sha256',digest));
 END IF;
 RETURN jsonb_build_object('contract_id',cid,'version',version_no,'sha256',digest,
 'registered',true,'issued',false,'signed',false,'billing',false);
END $function$;
CREATE OR REPLACE FUNCTION public.prevent_neroxa_contract_commercial_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$ begin if old.status in ('ACTIVE','SUSPENDED','TERMINATED','EXPIRED') or old.signature_status='SIGNED' then if new.client_id is distinct from old.client_id or new.proposal_id is distinct from old.proposal_id or new.plan_id is distinct from old.plan_id or new.system_id is distinct from old.system_id or new.commercial_model is distinct from old.commercial_model or new.billing_period is distinct from old.billing_period or new.recurring_value is distinct from old.recurring_value or new.setup_value is distinct from old.setup_value or new.maintenance_value is distinct from old.maintenance_value or new.currency is distinct from old.currency or new.version is distinct from old.version or new.title is distinct from old.title or new.contract_number is distinct from old.contract_number then raise exception 'Commercial terms of a signed/contracted contract are immutable'; end if; end if; return new; end; $function$;
CREATE OR REPLACE FUNCTION public.send_neroxa_contract_for_signature(p_contract_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_contract public.neroxa_contracts%rowtype;
  v_number text;
  v_profile jsonb;
  v_legal_name text;
  v_trade_name text;
  v_tax_id text;
  v_signer_name text;
  v_signer_role text;
begin
  if not public.neroxa_has_platform_role(array['SUPER_ADMIN'::public.neroxa_platform_role, 'ADMIN'::public.neroxa_platform_role]) then
    raise exception 'Sem permissão para enviar contratos para assinatura';
  end if;

  select * into v_contract from public.neroxa_contracts where id = p_contract_id for update;
  if not found then raise exception 'Contrato não encontrado'; end if;
  if v_contract.status <> 'DRAFT' then raise exception 'Somente contratos em rascunho podem ser enviados para assinatura'; end if;

  if v_contract.proposal_id is not null and not exists (
    select 1 from public.neroxa_proposals p
    where p.id = v_contract.proposal_id and p.status = 'ACCEPTED'
  ) then
    raise exception 'O contrato só pode ser enviado após a aceitação da proposta vinculada';
  end if;

  select value into v_profile from public.neroxa_platform_settings where key = 'legal_profile' limit 1;

  v_legal_name := btrim(coalesce(v_profile->>'legal_name', ''));
  v_trade_name := btrim(coalesce(v_profile->>'trade_name', ''));
  v_tax_id := btrim(coalesce(v_profile->>'tax_id', ''));
  v_signer_name := btrim(coalesce(v_profile->>'signer_name', ''));
  v_signer_role := btrim(coalesce(v_profile->>'signer_role', ''));

  if v_legal_name = '' then raise exception 'Configure o nome completo da prestadora em Configurações > Identificação da Neroxa'; end if;
  if v_tax_id = '' then raise exception 'Configure o CPF da prestadora em Configurações > Identificação da Neroxa'; end if;
  if v_signer_name = '' then raise exception 'Configure o responsável pela assinatura da Neroxa em Configurações > Identificação da Neroxa'; end if;
  if v_signer_role = '' then raise exception 'Configure o cargo do responsável pela Neroxa em Configurações > Identificação da Neroxa'; end if;

  if coalesce(btrim(v_contract.contract_number), '') = '' then
    v_number := 'NRX-' || to_char(current_date, 'YYYY') || '-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
  else
    v_number := v_contract.contract_number;
  end if;

  update public.neroxa_contracts
  set
    contract_number = v_number,
    issued_at = coalesce(issued_at, now()),
    signature_status = 'PENDING_CUSTOMER',
    signature_requested_at = now(),
    neroxa_entity_type = 'INDIVIDUAL',
    neroxa_trade_name = coalesce(nullif(v_trade_name, ''), 'Neroxa | Soluções Personalizadas'),
    neroxa_legal_name = v_legal_name,
    neroxa_tax_id = v_tax_id,
    neroxa_signer_name = v_signer_name,
    neroxa_signer_role = v_signer_role
  where id = p_contract_id;

  return p_contract_id;
end;
$function$;
CREATE OR REPLACE FUNCTION public.sign_neroxa_contract(p_contract_id uuid, p_signer_name text, p_signer_role text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$ declare v_contract public.neroxa_contracts%rowtype; v_name text:=btrim(coalesce(p_signer_name,'')); v_role text:=btrim(coalesce(p_signer_role,'')); begin if not public.neroxa_has_platform_role(array['SUPER_ADMIN'::public.neroxa_platform_role,'ADMIN'::public.neroxa_platform_role]) then raise exception 'Sem permissão para assinar contratos em nome da Neroxa'; end if; if length(v_name)<3 then raise exception 'Informe o nome do responsável pela Neroxa'; end if; if length(v_role)<2 then raise exception 'Informe o cargo do responsável pela Neroxa'; end if; select * into v_contract from public.neroxa_contracts where id=p_contract_id for update; if not found then raise exception 'Contrato não encontrado'; end if; if v_contract.signature_status='SIGNED' then return true; end if; if v_contract.signature_status<>'PENDING_NEROXA' then raise exception 'O contrato ainda não está aguardando assinatura da Neroxa'; end if; insert into public.neroxa_contract_signatures(contract_id,party,signer_user_id,signer_name,signer_role,signed_at,contract_version) values(v_contract.id,'NEROXA',auth.uid(),v_name,v_role,now(),v_contract.version); update public.neroxa_contracts set signature_status='SIGNED',neroxa_signer_user_id=auth.uid(),neroxa_signer_name=v_name,neroxa_signer_role=v_role,neroxa_signed_at=now(),signed_at=now() where id=v_contract.id; return true; end; $function$;

CREATE TRIGGER promissao_instrument_immutable BEFORE UPDATE OR DELETE ON neroxa_preacceptance.contract_instruments FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.prevent_instrument_change();
CREATE TRIGGER promissao_custom_contract_signature_guard BEFORE UPDATE ON public.neroxa_contracts FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.guard_custom_decision();
CREATE TRIGGER trg_neroxa_contract_commercial_immutability BEFORE UPDATE ON public.neroxa_contracts FOR EACH ROW EXECUTE FUNCTION public.prevent_neroxa_contract_commercial_change();
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA neroxa_preacceptance FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;
REVOKE ALL ON FUNCTION public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text) FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;
REVOKE ALL ON FUNCTION public.send_neroxa_contract_for_signature(uuid),public.sign_neroxa_contract(uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.send_neroxa_contract_for_signature(uuid),public.sign_neroxa_contract(uuid,text,text) TO authenticated,service_role;
DO $verify$
BEGIN
 IF EXISTS(SELECT 1 FROM (VALUES
 ('neroxa_preacceptance.contract_document(uuid)','572dfcefd09114d0bc9c270af80f221e'),
 ('neroxa_preacceptance.customer_actor(uuid)','7d65b3db71ec0e73c0d9907ee0cdb7ea'),
 ('neroxa_preacceptance.customer_sign(uuid,jsonb,text,boolean)','6973ed446e4bdea16db29d0624cd13ad'),
 ('neroxa_preacceptance.guard_custom_decision()','26e94cda2c8f4e050e411b86da36973b'),
 ('neroxa_preacceptance.issue_contract(uuid)','1d17a639f9f9be091a104723a15b8874'),
 ('neroxa_preacceptance.prevent_instrument_change()','81327361f4e43739f89d8e2c04a9affb'),
 ('neroxa_preacceptance.proposal_stage_later_fence()','f6b33b037c271625689eb3e58a2f2e32'),
 ('neroxa_preacceptance.provider_sign(uuid,jsonb,text,text,boolean)','35d756bc71081faf58267b6e2785e236'),
 ('neroxa_preacceptance.register_instrument(uuid,integer,text,text)','36ea907074182e3d509cb1a3208796bb'),
 ('neroxa_preacceptance.review_contract(uuid)','9244ca50b25598ad2c599a2353b74253'),
 ('neroxa_preacceptance.signature_authorized(uuid,jsonb,text,text,text,boolean)','63582049cd60a36d7e62ada75ddcf9d1'),
 ('public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)','8108879554e520375a3b3f0e7f523a0f'),
 ('public.prevent_neroxa_contract_commercial_change()','1735a2043bb230bc3c2db6e89dfd8b85'),
 ('public.send_neroxa_contract_for_signature(uuid)','8d9c78810afe8f08d435db66c33a8edd'),
 ('public.sign_neroxa_contract(uuid,text,text)','d31c2bba9c8290622b58cda48a9dbb10')
 ) AS expected(name,hash) WHERE NOT EXISTS(
 SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE p.oid=to_regprocedure(expected.name) AND CASE WHEN p.prokind='f' THEN md5(pg_get_functiondef(p.oid))=expected.hash ELSE false END
 AND pg_get_userbyid(p.proowner)='postgres'))
 THEN RAISE EXCEPTION 'SIGNATURE_FIXTURE_PREIMAGE_MISMATCH'; END IF;
END $verify$;
