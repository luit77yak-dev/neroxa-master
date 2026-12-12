-- HOLD: independent human qualification and explicit customer review.
-- No operational data access or production admission is granted here.
-- A release-specific reviewer assignment must be approved separately.
CREATE TABLE neroxa_preacceptance.qualification_reviewers(
 contract_id uuid PRIMARY KEY REFERENCES neroxa_preacceptance.native_preparations(contract_id) ON DELETE RESTRICT,
 reviewer_id uuid NOT NULL REFERENCES auth.users(id),
 instance_id uuid NOT NULL REFERENCES public.neroxa_system_instances(id),
 manifest_sha256 text NOT NULL CHECK(manifest_sha256 ~ '^[a-f0-9]{64}$'),
 expires_at timestamptz NOT NULL
);
CREATE TABLE neroxa_preacceptance.qualification_reports(
 contract_id uuid PRIMARY KEY REFERENCES neroxa_preacceptance.qualification_receipts(contract_id) ON DELETE RESTRICT,
 report jsonb NOT NULL CHECK(jsonb_typeof(report)='object'),
 report_sha256 text NOT NULL CHECK(report_sha256=encode(sha256(convert_to(report::text,'UTF8')),'hex'))
);
ALTER TABLE neroxa_preacceptance.qualification_reviewers ENABLE ROW LEVEL SECURITY;
ALTER TABLE neroxa_preacceptance.qualification_reports ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_preacceptance.qualification_reviewers,neroxa_preacceptance.qualification_reports FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER qualification_report_immutable BEFORE UPDATE OR DELETE ON neroxa_preacceptance.qualification_reports
 FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.prevent_conversion_record_change();

-- Evidence references point to independently inspected records, not just a digest.
-- The function checks structure and authority; it cannot establish that an
-- external physical test really occurred. Do not assign reviewers in production
-- until an authorized real isolated environment and verification procedure exist.
CREATE FUNCTION neroxa_preacceptance.record_qualification_report(cid uuid,expected_instance uuid,report jsonb) RETURNS text
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $report$
DECLARE u uuid:=neroxa_preacceptance.platform_actor(); m jsonb; r neroxa_preacceptance.reservations; n neroxa_preacceptance.native_preparations;
 q neroxa_preacceptance.qualification_reviewers; h text; manifest_hash text; check_key text; item jsonb;
 required text[]:=ARRAY['isolation','sessions','scope','persistence','devices','payment_boundary','training'];
BEGIN
 m:=neroxa_preacceptance.review_closed_environment(cid);
 SELECT * INTO STRICT r FROM neroxa_preacceptance.reservations WHERE contract_id=cid FOR UPDATE;
 SELECT * INTO STRICT n FROM neroxa_preacceptance.native_preparations WHERE contract_id=cid;
 SELECT * INTO q FROM neroxa_preacceptance.qualification_reviewers WHERE contract_id=cid FOR SHARE;
 SELECT encode(sha256(convert_to(p.manifest::text,'UTF8')),'hex') INTO STRICT manifest_hash
 FROM neroxa_preacceptance.closed_preparations p WHERE p.contract_id=cid;
 IF NOT FOUND OR q.reviewer_id IS DISTINCT FROM u OR q.instance_id IS DISTINCT FROM n.instance_id
 OR expected_instance IS DISTINCT FROM n.instance_id OR q.manifest_sha256 IS DISTINCT FROM manifest_hash
 OR q.expires_at IS NULL OR q.expires_at<=clock_timestamp() OR q.expires_at>r.expires_at
 OR u=r.prepared_by OR u=n.prepared_by
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.closed_preparations p WHERE p.contract_id=cid AND p.prepared_by=u)
 THEN RAISE EXCEPTION 'INDEPENDENT_REVIEW_REQUIRED' USING ERRCODE='42501'; END IF;
 IF jsonb_typeof(report) IS DISTINCT FROM 'object' OR octet_length(report::text)>20000
 OR report-ARRAY['environment','reference','summary','checks']<>'{}'::jsonb
 OR report->>'environment' IS DISTINCT FROM 'CONTROLLED_HOMOLOGATION'
 OR jsonb_typeof(report->'reference') IS DISTINCT FROM 'string'
 OR length(btrim(report->>'reference')) NOT BETWEEN 8 AND 300
 OR jsonb_typeof(report->'summary') IS DISTINCT FROM 'string'
 OR length(btrim(report->>'summary')) NOT BETWEEN 20 AND 2000
 OR jsonb_typeof(report->'checks') IS DISTINCT FROM 'object'
 OR (report->'checks')-required<>'{}'::jsonb
 THEN RAISE EXCEPTION 'INVALID_QUALIFICATION_REPORT'; END IF;
 FOREACH check_key IN ARRAY required LOOP
  item:=report->'checks'->check_key;
  IF jsonb_typeof(item) IS DISTINCT FROM 'object' OR item-ARRAY['result','evidence']<>'{}'::jsonb
  OR item->>'result' IS DISTINCT FROM 'PASS' OR jsonb_typeof(item->'evidence') IS DISTINCT FROM 'string'
  OR length(btrim(item->>'evidence')) NOT BETWEEN 8 AND 500
  THEN RAISE EXCEPTION 'QUALIFICATION_CHECK_REQUIRED'; END IF;
 END LOOP;
 h:=encode(sha256(convert_to(report::text,'UTF8')),'hex');
 INSERT INTO neroxa_preacceptance.qualification_receipts(contract_id,instance_id,manifest_sha256,instrument_sha256,evidence_sha256,verified_by,verification_reference)
 VALUES(cid,n.instance_id,manifest_hash,m->>'instrument_sha256',h,u,report->>'reference')
 ON CONFLICT(contract_id) DO NOTHING;
 IF NOT neroxa_preacceptance.qualification_matches(cid,h)
 OR NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.qualification_receipts x WHERE x.contract_id=cid AND x.verified_by=u)
 THEN RAISE EXCEPTION 'QUALIFICATION_RECEIPT_CONFLICT'; END IF;
 INSERT INTO neroxa_preacceptance.qualification_reports(contract_id,report,report_sha256) VALUES(cid,report,h)
 ON CONFLICT(contract_id) DO NOTHING;
 IF NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.qualification_reports x WHERE x.contract_id=cid AND x.report_sha256=h)
 THEN RAISE EXCEPTION 'QUALIFICATION_REPORT_CONFLICT'; END IF;
 RETURN h;
END $report$;

-- Exact acceptance snapshot must survive requests handled by different sessions.
CREATE FUNCTION neroxa_preacceptance.operational_document(cid uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' SET timezone='UTC' AS $op$
DECLARE doc jsonb; r neroxa_preacceptance.reservations; n neroxa_preacceptance.native_preparations; q neroxa_preacceptance.qualification_reports; u uuid;
BEGIN
 doc:=neroxa_preacceptance.bound_signed_document(cid);
 SELECT * INTO STRICT r FROM neroxa_preacceptance.reservations WHERE contract_id=cid FOR SHARE;
 u:=neroxa_preacceptance.customer_actor(r.client_id);
 SELECT * INTO STRICT n FROM neroxa_preacceptance.native_preparations WHERE contract_id=cid;
 SELECT * INTO q FROM neroxa_preacceptance.qualification_reports WHERE contract_id=cid;
 IF r.state NOT IN ('READY_FOR_ACCEPTANCE','ACCEPTED') OR r.expires_at<=clock_timestamp()
 OR q.report_sha256 IS DISTINCT FROM r.evidence_sha256
 OR NOT neroxa_preacceptance.qualification_matches(cid,r.evidence_sha256)
 OR (r.state='ACCEPTED' AND r.accepted_by IS DISTINCT FROM u)
 THEN RAISE EXCEPTION 'OPERATIONAL_REVIEW_NOT_AVAILABLE' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('contract_id',cid,'contract_version',r.contract_version,'instance_id',n.instance_id,
 'instrument_sha256',doc->'instrument'->>'sha256','host',r.host,'scope',r.terms->'scope',
 'recurring',r.terms->'recurring','evidence_sha256',q.report_sha256,'report',q.report,
 'expires_at',r.expires_at,'accepted',r.state='ACCEPTED','billing_started',false);
END $op$;
CREATE FUNCTION neroxa_preacceptance.confirm_operational_document(cid uuid,expected jsonb,confirmed boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $accept$
DECLARE doc jsonb;
BEGIN
 doc:=neroxa_preacceptance.operational_document(cid);
 IF confirmed IS DISTINCT FROM true OR expected IS NULL OR (expected-'accepted') IS DISTINCT FROM (doc-'accepted')
 THEN RAISE EXCEPTION 'OPERATIONAL_DOCUMENT_MISMATCH' USING ERRCODE='42501'; END IF;
 PERFORM neroxa_preacceptance.accept(cid,(doc->>'contract_version')::integer,doc->>'evidence_sha256',true);
 RETURN neroxa_preacceptance.operational_document(cid);
END $accept$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA neroxa_preacceptance FROM PUBLIC,anon,authenticated,service_role;
-- No direct browser grants. No receipt issuance or financial operation on the bridge.
