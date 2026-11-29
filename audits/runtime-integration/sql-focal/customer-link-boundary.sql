BEGIN;
-- REVIEW ONLY: no commercial execution, no GRANT.
DO $pin$
DECLARE r record;
BEGIN
 FOR r IN SELECT * FROM (VALUES
  ('public.get_neroxa_public_proposal(uuid)','8e8878a86e05076c7088b2050d9c5f77'),
  ('public.get_neroxa_public_contract(uuid)','d96d09f355005efaab06bcb6140de9d4'),
  ('public.respond_neroxa_public_proposal(uuid,text)','d19b73c3850597b8639d974fa0cd06bf'),
  ('public.sign_neroxa_contract_as_customer(uuid,text,text,boolean)','9faae1bc459e6a2e6ef9efa79a2dbf82'),
  ('public.send_neroxa_contract_for_signature(uuid)','8d9c78810afe8f08d435db66c33a8edd'),
  ('public.record_neroxa_audit(text,text,uuid,uuid,jsonb)','529d3e09505f2780ebb62c02ccb969f3')
 ) v(signature,hash) LOOP
 IF to_regprocedure(r.signature) IS NULL OR md5(pg_get_functiondef(to_regprocedure(r.signature))) IS DISTINCT FROM r.hash THEN RAISE EXCEPTION 'Link dependency changed: %',r.signature; END IF;
 END LOOP;
END $pin$;
CREATE TABLE private.neroxa_customer_links_v1(
 kind text NOT NULL CHECK(kind IN ('proposal','contract')),
 resource_id uuid NOT NULL, organization_id uuid NOT NULL,
 resource_version integer NOT NULL CHECK(resource_version>0),
 token_hash bytea NOT NULL UNIQUE CHECK(octet_length(token_hash)=32),
 expires_at timestamptz NOT NULL, issued_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 consumed_at timestamptz, PRIMARY KEY(kind,resource_id), CHECK(expires_at>issued_at)
);
REVOKE ALL ON TABLE private.neroxa_customer_links_v1 FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
CREATE FUNCTION private.neroxa_issue_customer_link_v1(p_kind text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE
 v_user uuid:=auth.uid(); v_session uuid; v_role public.neroxa_platform_role;
 v_id uuid; v_org uuid; v_version integer; v_exp timestamptz:=clock_timestamp()+interval '7 days';
 v_token text; v_audit uuid; v_p public.neroxa_proposals%ROWTYPE; v_c public.neroxa_contracts%ROWTYPE;
BEGIN
 IF p_kind IS NULL OR p_kind NOT IN ('proposal','contract') OR jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR p_input-ARRAY['id']<>'{}'::jsonb OR jsonb_typeof(p_input->'id') IS DISTINCT FROM 'string' THEN RAISE EXCEPTION 'Invalid input' USING ERRCODE='22023'; END IF;
 IF v_user IS NULL OR auth.jwt()->>'role' IS DISTINCT FROM 'authenticated' OR auth.jwt()->>'aal' IS DISTINCT FROM 'aal2' OR coalesce(auth.jwt()->>'session_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' OR coalesce(auth.jwt()->>'exp','') !~ '^[0-9]{1,12}$' THEN RAISE EXCEPTION 'Session denied' USING ERRCODE='42501'; END IF;
 v_session:=(auth.jwt()->>'session_id')::uuid;
 IF (auth.jwt()->>'exp')::bigint<=extract(epoch from clock_timestamp()) OR NOT EXISTS(SELECT 1 FROM auth.sessions WHERE id=v_session AND user_id=v_user) THEN RAISE EXCEPTION 'Session denied' USING ERRCODE='42501'; END IF;
 SELECT role INTO v_role FROM public.neroxa_platform_members WHERE user_id=v_user AND active;
 IF v_role IS NULL OR v_role NOT IN ('SUPER_ADMIN','ADMIN') THEN RAISE EXCEPTION 'Platform denied' USING ERRCODE='42501'; END IF;
 v_id:=(p_input->>'id')::uuid;
 PERFORM 1 FROM private.neroxa_customer_links_v1 WHERE kind=p_kind AND resource_id=v_id FOR UPDATE;
 IF p_kind='proposal' THEN
   SELECT * INTO v_p FROM public.neroxa_proposals WHERE id=v_id FOR UPDATE;
   IF NOT FOUND OR v_p.status NOT IN ('DRAFT','SENT','NEGOTIATION') OR (v_p.valid_until IS NOT NULL AND v_p.valid_until<current_date) THEN RAISE EXCEPTION 'Proposal unavailable' USING ERRCODE='22023'; END IF;
   v_org:=v_p.client_id; v_version:=v_p.version;
   IF v_p.valid_until IS NOT NULL THEN v_exp:=least(v_exp,(v_p.valid_until+1)::timestamp AT TIME ZONE 'America/Sao_Paulo'); END IF;
   IF v_p.status='DRAFT' THEN UPDATE public.neroxa_proposals SET status='SENT',sent_at=clock_timestamp() WHERE id=v_id; END IF;
 ELSE
   SELECT * INTO v_c FROM public.neroxa_contracts WHERE id=v_id FOR UPDATE;
   IF NOT FOUND OR v_c.status<>'DRAFT' OR v_c.signature_status NOT IN ('NOT_SENT','PENDING_CUSTOMER') THEN RAISE EXCEPTION 'Contract unavailable' USING ERRCODE='22023'; END IF;
   v_org:=v_c.client_id; v_version:=v_c.version;
   IF v_c.signature_status='NOT_SENT' AND public.send_neroxa_contract_for_signature(v_id) IS DISTINCT FROM v_id THEN RAISE EXCEPTION 'Contract not sent'; END IF;
 END IF;
 IF v_exp<=clock_timestamp() THEN RAISE EXCEPTION 'Expired link' USING ERRCODE='22023'; END IF;
 v_token:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');
 INSERT INTO private.neroxa_customer_links_v1(kind,resource_id,organization_id,resource_version,token_hash,expires_at)
 VALUES(p_kind,v_id,v_org,v_version,sha256(convert_to(v_token,'UTF8')),v_exp)
 ON CONFLICT(kind,resource_id) DO UPDATE SET organization_id=excluded.organization_id,resource_version=excluded.resource_version,token_hash=excluded.token_hash,expires_at=excluded.expires_at,issued_at=excluded.issued_at,consumed_at=NULL;
 v_audit:=public.record_neroxa_audit('CUSTOMER_LINK_ISSUED',upper(p_kind),v_id,v_org,jsonb_build_object('expires_at',v_exp,'version',v_version));
 IF v_audit IS NULL THEN RAISE EXCEPTION 'Audit missing'; END IF;
 RETURN jsonb_build_object('id',v_id,'organization_id',v_org,'audit_id',v_audit,'committed',true,'token',v_token,'expires_at',v_exp);
END
$function$;
CREATE FUNCTION private.neroxa_customer_link_v1(p_operation text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE
 v_kind text; v_keys text[]; v_link private.neroxa_customer_links_v1%ROWTYPE;
 v_p public.neroxa_proposals%ROWTYPE; v_c public.neroxa_contracts%ROWTYPE; v_result jsonb;
BEGIN
 v_keys:=CASE p_operation WHEN 'proposal' THEN ARRAY['token'] WHEN 'contract' THEN ARRAY['token'] WHEN 'respond' THEN ARRAY['token','action'] WHEN 'sign' THEN ARRAY['token','name','document','confirmed'] ELSE NULL END;
 IF v_keys IS NULL OR jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR NOT p_input ?& v_keys OR p_input-v_keys<>'{}'::jsonb OR jsonb_typeof(p_input->'token') IS DISTINCT FROM 'string' OR coalesce(p_input->>'token','') !~ '^[a-f0-9]{64}$' THEN RAISE EXCEPTION 'Invalid capability' USING ERRCODE='22023'; END IF;
 v_kind:=CASE WHEN p_operation IN ('proposal','respond') THEN 'proposal' ELSE 'contract' END;
 SELECT * INTO v_link FROM private.neroxa_customer_links_v1 WHERE kind=v_kind AND token_hash=sha256(convert_to(p_input->>'token','UTF8')) FOR UPDATE;
 IF NOT FOUND OR v_link.expires_at<=clock_timestamp() THEN RAISE EXCEPTION 'Capability unavailable' USING ERRCODE='42501'; END IF;
 IF p_operation IN ('respond','sign') AND v_link.consumed_at IS NOT NULL THEN RAISE EXCEPTION 'Capability already used' USING ERRCODE='42501'; END IF;
 IF v_kind='proposal' THEN
   SELECT * INTO v_p FROM public.neroxa_proposals WHERE id=v_link.resource_id AND client_id=v_link.organization_id AND version=v_link.resource_version FOR UPDATE;
   IF NOT FOUND OR v_p.status NOT IN ('SENT','NEGOTIATION','ACCEPTED','REJECTED') OR (v_p.valid_until IS NOT NULL AND v_p.valid_until<current_date) THEN RAISE EXCEPTION 'Proposal unavailable' USING ERRCODE='42501'; END IF;
   IF p_operation='respond' THEN
     IF jsonb_typeof(p_input->'action') IS DISTINCT FROM 'string' OR p_input->>'action' NOT IN ('ACCEPTED','REJECTED') THEN RAISE EXCEPTION 'Invalid action' USING ERRCODE='22023'; END IF;
     v_result:=public.respond_neroxa_public_proposal(v_p.public_token,p_input->>'action');
     IF v_result->>'id' IS DISTINCT FROM v_p.id::text OR v_result->>'status' IS DISTINCT FROM p_input->>'action' THEN RAISE EXCEPTION 'Receipt mismatch'; END IF;
   ELSIF v_p.status='REJECTED' THEN
     RETURN jsonb_build_object('id',v_p.id,'status','REJECTED');
   ELSE
     v_result:=public.get_neroxa_public_proposal(v_p.public_token);
   END IF;
 ELSE
   SELECT * INTO v_c FROM public.neroxa_contracts WHERE id=v_link.resource_id AND client_id=v_link.organization_id AND version=v_link.resource_version FOR UPDATE;
   IF NOT FOUND OR v_c.status NOT IN ('DRAFT','ACTIVE') OR v_c.signature_status NOT IN ('PENDING_CUSTOMER','PENDING_NEROXA','SIGNED') THEN RAISE EXCEPTION 'Contract unavailable' USING ERRCODE='42501'; END IF;
   IF p_operation='sign' THEN
     IF v_c.status<>'DRAFT' OR v_c.signature_status<>'PENDING_CUSTOMER' OR jsonb_typeof(p_input->'name') IS DISTINCT FROM 'string' OR length(btrim(p_input->>'name')) NOT BETWEEN 3 AND 300 OR jsonb_typeof(p_input->'document') NOT IN ('string','null') OR length(coalesce(p_input->>'document',''))>80 OR p_input->'confirmed' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'Signature denied' USING ERRCODE='22023'; END IF;
     IF public.sign_neroxa_contract_as_customer(v_c.public_signature_token,p_input->>'name',p_input->>'document',true) IS DISTINCT FROM true THEN RAISE EXCEPTION 'Signature not confirmed'; END IF;
     IF NOT EXISTS(SELECT 1 FROM public.neroxa_contracts WHERE id=v_c.id AND signature_status='PENDING_NEROXA') THEN RAISE EXCEPTION 'Signature state missing'; END IF;
     INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
     VALUES(NULL,v_link.organization_id,'CUSTOMER_LINK_SIGNED','CONTRACT',v_c.id,jsonb_build_object('version',v_link.resource_version,'channel','CUSTOMER_LINK'));
     v_result:=jsonb_build_object('id',v_c.id,'signature_status','PENDING_NEROXA','confirmed',true);
   ELSE
     v_result:=public.get_neroxa_public_contract(v_c.public_signature_token);
   END IF;
 END IF;
 IF v_result IS NULL OR v_result->>'id' IS DISTINCT FROM v_link.resource_id::text OR v_result ? 'public_token' OR v_result ? 'public_signature_token' OR v_result ? 'token' THEN RAISE EXCEPTION 'Response denied'; END IF;
 IF p_operation IN ('respond','sign') THEN UPDATE private.neroxa_customer_links_v1 SET consumed_at=clock_timestamp() WHERE kind=v_kind AND resource_id=v_link.resource_id; END IF;
 RETURN v_result;
END
$function$;
REVOKE ALL ON FUNCTION private.neroxa_issue_customer_link_v1(text,jsonb),private.neroxa_customer_link_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
-- Legacy ACL changes are proposed here, not applied commercially.
REVOKE EXECUTE ON FUNCTION public.get_neroxa_public_proposal(uuid),public.get_neroxa_public_contract(uuid),public.respond_neroxa_public_proposal(uuid,text),public.sign_neroxa_contract_as_customer(uuid,text,text,boolean) FROM PUBLIC,anon,authenticated;
COMMIT;
