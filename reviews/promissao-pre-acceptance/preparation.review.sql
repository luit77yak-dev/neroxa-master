-- HOLD. Closed preparation only. Not an instance, access entitlement, or admission.
-- The frozen artifacts remain in custody. This is a pin, not proof of installation.
CREATE TABLE neroxa_preacceptance.closed_preparations(
 contract_id uuid PRIMARY KEY REFERENCES neroxa_preacceptance.reservations(contract_id) ON DELETE RESTRICT,
 preparation_id uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
 client_id uuid NOT NULL REFERENCES public.neroxa_organizations(id) ON DELETE RESTRICT,
 contract_version integer NOT NULL,
 instrument_sha256 text NOT NULL CHECK(instrument_sha256 ~ '^[a-f0-9]{64}$'),
 manifest jsonb NOT NULL,
 prepared_by uuid NOT NULL,
 prepared_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK(jsonb_typeof(manifest)='object')
);
ALTER TABLE neroxa_preacceptance.closed_preparations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_preacceptance.closed_preparations FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION neroxa_preacceptance.bound_signed_document(cid uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE c public.neroxa_contracts; packet neroxa_preacceptance.contract_packets; doc jsonb;
BEGIN
 PERFORM neroxa_preacceptance.signed_terms(cid);
 SELECT * INTO STRICT c FROM public.neroxa_contracts WHERE id=cid FOR SHARE;
 SELECT * INTO packet FROM neroxa_preacceptance.contract_packets WHERE contract_id=cid FOR SHARE;
 IF NOT FOUND OR packet.customer_by IS NULL OR packet.neroxa_by IS NULL OR packet.customer_by=packet.neroxa_by
 OR packet.customer_at IS DISTINCT FROM c.customer_signed_at OR packet.neroxa_by IS DISTINCT FROM c.neroxa_signer_user_id
 THEN RAISE EXCEPTION 'BILATERAL_PACKET_REQUIRED'; END IF;
 doc:=neroxa_preacceptance.contract_document(cid);
 IF packet.document IS DISTINCT FROM doc
 OR (SELECT count(*) FROM public.neroxa_contract_signatures s WHERE s.contract_id=cid AND s.contract_version=c.version AND s.party='CUSTOMER' AND s.signer_user_id=packet.customer_by AND s.signed_at=packet.customer_at)<>1
 OR (SELECT count(*) FROM public.neroxa_contract_signatures s WHERE s.contract_id=cid AND s.contract_version=c.version AND s.party='NEROXA' AND s.signer_user_id=packet.neroxa_by AND s.signed_at=c.neroxa_signed_at)<>1
 OR (SELECT count(*) FROM public.neroxa_contract_signatures s WHERE s.contract_id=cid AND s.contract_version=c.version)<>2
 THEN RAISE EXCEPTION 'BILATERAL_PACKET_REQUIRED'; END IF;
 RETURN doc;
END $fn$;

CREATE FUNCTION neroxa_preacceptance.guard_closed_preparation() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 IF TG_OP='INSERT' THEN
  PERFORM neroxa_preacceptance.bound_signed_document(NEW.contract_id);
  IF NEW.state IS DISTINCT FROM 'RESERVED' OR NEW.subscription_id IS NOT NULL
  THEN RAISE EXCEPTION 'CLOSED_PREPARATION_ONLY' USING ERRCODE='42501'; END IF;
 ELSE
  IF (NEW.contract_id,NEW.client_id,NEW.plan_id,NEW.contract_version,NEW.terms,NEW.host,NEW.expires_at,NEW.prepared_by,NEW.prepared_at)
    IS DISTINCT FROM
    (OLD.contract_id,OLD.client_id,OLD.plan_id,OLD.contract_version,OLD.terms,OLD.host,OLD.expires_at,OLD.prepared_by,OLD.prepared_at)
  THEN RAISE EXCEPTION 'RESERVATION_IDENTITY_IMMUTABLE' USING ERRCODE='42501'; END IF;
  -- This revision has no independently verified native environment/admission.
  -- Do not allow a caller-supplied digest to substitute for real readiness.
  IF NEW.state NOT IN ('RESERVED','REVOKED') OR NEW.evidence_sha256 IS NOT NULL OR NEW.ready_at IS NOT NULL OR NEW.accepted_at IS NOT NULL OR NEW.accepted_by IS NOT NULL OR NEW.subscription_id IS NOT NULL
  OR (OLD.state='REVOKED' AND NEW.state IS DISTINCT FROM OLD.state)
  THEN RAISE EXCEPTION 'VERIFIED_ENVIRONMENT_REQUIRED' USING ERRCODE='42501'; END IF;
 END IF;
 RETURN NEW;
END $fn$;
CREATE TRIGGER promissao_closed_preparation_guard BEFORE INSERT OR UPDATE ON neroxa_preacceptance.reservations
 FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.guard_closed_preparation();

CREATE FUNCTION neroxa_preacceptance.prepare_closed_environment(cid uuid,expected_client uuid,until_at timestamptz) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE u uuid:=neroxa_preacceptance.platform_actor(); doc jsonb; r neroxa_preacceptance.reservations; p neroxa_preacceptance.closed_preparations; m jsonb;
BEGIN
 doc:=neroxa_preacceptance.bound_signed_document(cid);
 IF expected_client IS NULL OR expected_client IS DISTINCT FROM (doc->'proposal'->>'client_id')::uuid
 THEN RAISE EXCEPTION 'PREPARATION_CLIENT_MISMATCH' USING ERRCODE='42501'; END IF;
 -- Exact existing commercial reservation function, no subscription, no native
 -- instance, no domain/DNS change, no write-path override.
 PERFORM neroxa_preacceptance.prepare(cid,until_at);
 SELECT * INTO STRICT r FROM neroxa_preacceptance.reservations WHERE contract_id=cid FOR UPDATE;
 IF r.state IS DISTINCT FROM 'RESERVED' OR r.expires_at<=clock_timestamp() THEN RAISE EXCEPTION 'RESERVATION_NOT_AVAILABLE'; END IF;
 m:=jsonb_build_object(
  'host',r.host,'contract_id',cid,'client_id',r.client_id,'plan_id',r.plan_id,'system_id',r.terms->>'system_id',
  'contract_version',r.contract_version,'instrument_sha256',doc->'instrument'->>'sha256','scope',r.terms->'scope',
  'application',jsonb_build_object('artifact_id',16591398901,'run_id',48917941514,'commit','b4972ad427b7b556f77f539df42c5058738f9c23','sha256','50205f7c7cadbd49d226b5d2d4da25d399f0042847cf2a18c259553cac8f7b45'),
  'sql',jsonb_build_object('artifact_id',16592435451,'run_id',48917578741,'commit','655620f3f8fe7b80d754a4d84e28f27be8ca563a','sha256','87535cdc362a57a6f3f1c0d85f497a2628c6ead314eaf8fc6422ae7496c3248a'),
  'admission','CLOSED','native_instance_created',false,'billing_started',false,'installation_verified',false
 );
 INSERT INTO neroxa_preacceptance.closed_preparations(contract_id,client_id,contract_version,instrument_sha256,manifest,prepared_by)
 VALUES(cid,r.client_id,r.contract_version,doc->'instrument'->>'sha256',m,u) ON CONFLICT(contract_id) DO NOTHING;
 SELECT * INTO STRICT p FROM neroxa_preacceptance.closed_preparations WHERE contract_id=cid;
 IF p.manifest IS DISTINCT FROM m OR p.client_id IS DISTINCT FROM r.client_id OR p.contract_version IS DISTINCT FROM r.contract_version
 THEN RAISE EXCEPTION 'PREPARATION_CONFLICT'; END IF;
 RETURN m||jsonb_build_object('preparation_id',p.preparation_id,'expires_at',r.expires_at,'state','PREPARED_CLOSED');
END $fn$;
CREATE FUNCTION neroxa_preacceptance.review_closed_environment(cid uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE u uuid:=neroxa_preacceptance.platform_actor(); r neroxa_preacceptance.reservations; p neroxa_preacceptance.closed_preparations; doc jsonb;
BEGIN
 doc:=neroxa_preacceptance.bound_signed_document(cid);
 SELECT * INTO STRICT r FROM neroxa_preacceptance.reservations WHERE contract_id=cid FOR SHARE;
 SELECT * INTO STRICT p FROM neroxa_preacceptance.closed_preparations WHERE contract_id=cid;
 IF r.state IS DISTINCT FROM 'RESERVED' OR r.expires_at<=clock_timestamp() OR p.instrument_sha256 IS DISTINCT FROM doc->'instrument'->>'sha256'
 THEN RAISE EXCEPTION 'RESERVATION_NOT_AVAILABLE'; END IF;
 RETURN p.manifest||jsonb_build_object('preparation_id',p.preparation_id,'expires_at',r.expires_at,'state','PREPARED_CLOSED');
END $fn$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA neroxa_preacceptance FROM PUBLIC,anon,authenticated,service_role;
-- No dispatcher additions, no live admission, no runtime grants. Preserve
-- native Food identity and ACTIVE requirements until a separate supported transition is reviewed.
