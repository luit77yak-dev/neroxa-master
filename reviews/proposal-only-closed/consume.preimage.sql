CREATE OR REPLACE FUNCTION private.neroxa_customer_link_v1(p_operation text, p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
