-- HOLD: additive review only, not a migration. No production grant or COMMIT.
-- The independent release operator must provision one exact authorization
-- after reviewing the complete instrument and draft in UTC. No client writes.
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
CREATE FUNCTION public.neroxa_register_reviewed_instrument_v1(
 cid uuid, version_no integer, body_text text, expected_sha256 text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET timezone='UTC' AS $register$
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
END $register$;
REVOKE ALL ON FUNCTION public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text) FROM PUBLIC,anon,authenticated,service_role;
-- HOLD: no authorization rows, no EXECUTE grant. Separate review required.
