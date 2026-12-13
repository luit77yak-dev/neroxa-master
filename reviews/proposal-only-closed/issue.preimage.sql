CREATE OR REPLACE FUNCTION private.neroxa_issue_customer_link_v1(p_kind text, p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
