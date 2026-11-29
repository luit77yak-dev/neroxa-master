BEGIN;
-- REVIEW ONLY. No commercial execution or GRANT.
DO $pin$
DECLARE r record;
BEGIN
 FOR r IN SELECT * FROM (VALUES
  ('public.update_neroxa_provisioning_job_status(uuid,public.neroxa_provisioning_status,text)','85a29973f90b979718975781d61e1492'),
  ('public.transition_neroxa_instance_status(uuid,public.neroxa_instance_status)','38373b8e0cc85bd0fb8d504047884a95'),
  ('public.retry_neroxa_provisioning_job(uuid)','38eec513c974a08357590e5bc66ec09c'),
  ('public.delete_neroxa_system_instance_safely(uuid)','e4a60ee0c81c6bf6de252077f9363395'),
  ('public.record_neroxa_audit(text,text,uuid,uuid,jsonb)','529d3e09505f2780ebb62c02ccb969f3')
 ) v(signature,hash) LOOP
 IF to_regprocedure(r.signature) IS NULL OR md5(pg_get_functiondef(to_regprocedure(r.signature))) IS DISTINCT FROM r.hash THEN RAISE EXCEPTION 'Operations dependency changed: %',r.signature; END IF;
 END LOOP;
END $pin$;
CREATE FUNCTION private.neroxa_master_operations_v1(p_operation text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE
 v_user uuid:=auth.uid(); v_session uuid; v_role public.neroxa_platform_role;
 v_keys text[]; v_result jsonb; v_items jsonb; v_id uuid; v_org uuid; v_audit uuid;
 v_job public.neroxa_provisioning_jobs%ROWTYPE; v_inst public.neroxa_system_instances%ROWTYPE;
 v_status text; v_reference text; v_resource text; v_related uuid;
BEGIN
 IF jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR octet_length(p_input::text)>65536 THEN RAISE EXCEPTION 'Invalid payload' USING ERRCODE='22023'; END IF;
 IF v_user IS NULL OR auth.jwt()->>'role' IS DISTINCT FROM 'authenticated' OR auth.jwt()->>'aal' IS DISTINCT FROM 'aal2' OR coalesce(auth.jwt()->>'session_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' OR coalesce(auth.jwt()->>'exp','') !~ '^[0-9]{1,12}$' THEN RAISE EXCEPTION 'Session denied' USING ERRCODE='42501'; END IF;
 v_session:=(auth.jwt()->>'session_id')::uuid;
 IF (auth.jwt()->>'exp')::bigint<=extract(epoch from clock_timestamp()) OR NOT EXISTS(SELECT 1 FROM auth.sessions WHERE id=v_session AND user_id=v_user) THEN RAISE EXCEPTION 'Session denied' USING ERRCODE='42501'; END IF;
 SELECT role INTO v_role FROM public.neroxa_platform_members WHERE user_id=v_user AND active;
 IF v_role IS NULL THEN RAISE EXCEPTION 'Platform denied' USING ERRCODE='42501'; END IF;
 IF p_operation='legal-profile' AND v_role NOT IN ('SUPER_ADMIN','ADMIN') THEN RAISE EXCEPTION 'Profile denied' USING ERRCODE='42501'; END IF;
 IF p_operation NOT IN ('overview','list-systems','legal-profile') AND v_role NOT IN ('SUPER_ADMIN','ADMIN','SUPPORT') THEN RAISE EXCEPTION 'Operations denied' USING ERRCODE='42501'; END IF;
 v_keys:=CASE p_operation WHEN 'overview' THEN ARRAY[]::text[] WHEN 'legal-profile' THEN ARRAY[]::text[] WHEN 'list-systems' THEN ARRAY[]::text[] WHEN 'list-jobs' THEN ARRAY[]::text[] WHEN 'list-instances' THEN ARRAY[]::text[] WHEN 'job-status' THEN ARRAY['id','status','reference'] WHEN 'retry-job' THEN ARRAY['id'] WHEN 'instance-status' THEN ARRAY['id','status'] WHEN 'edit-instance' THEN ARRAY['id','name','slug','system_type'] WHEN 'delete-instance' THEN ARRAY['id'] ELSE NULL END;
 IF v_keys IS NULL OR p_input-v_keys<>'{}'::jsonb OR NOT p_input ?& v_keys OR EXISTS(SELECT 1 FROM jsonb_each(p_input)e WHERE jsonb_typeof(e.value) IS DISTINCT FROM 'string') THEN RAISE EXCEPTION 'Invalid fields' USING ERRCODE='22023'; END IF;
 IF p_operation='overview' THEN
  RETURN jsonb_build_object('clients',(SELECT count(*) FROM public.neroxa_clients),'mrr',(SELECT coalesce(sum(price),0) FROM public.neroxa_subscriptions WHERE status='ACTIVE'),'activeContracts',(SELECT count(*) FROM public.neroxa_contracts WHERE status='ACTIVE'),'implementations',(SELECT count(*) FROM public.neroxa_system_instances),'openProposals',(SELECT count(*) FROM public.neroxa_proposals WHERE status IN ('DRAFT','SENT','NEGOTIATION')),'activeSubscriptions',(SELECT count(*) FROM public.neroxa_subscriptions WHERE status='ACTIVE'),'openInvoices',(SELECT count(*) FROM public.neroxa_billing_records WHERE status IN ('PENDING','OVERDUE')));
 ELSIF p_operation='legal-profile' THEN
  SELECT jsonb_build_object('entity_type',value->>'entity_type','trade_name',value->>'trade_name','legal_name',value->>'legal_name','tax_id',value->>'tax_id','signer_name',value->>'signer_name','signer_role',value->>'signer_role') INTO v_result FROM public.neroxa_platform_settings WHERE key='legal_profile';
  IF v_result IS NULL THEN RAISE EXCEPTION 'Legal profile not configured' USING ERRCODE='22023'; END IF;
  RETURN v_result;
 ELSIF p_operation='list-systems' THEN
  SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') INTO v_items FROM (SELECT id,name,slug,system_type,description,version,active,created_at,updated_at FROM public.neroxa_systems ORDER BY active DESC,name,id LIMIT 1001)x;
 ELSIF p_operation='list-jobs' THEN
  SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') INTO v_items FROM (SELECT id,organization_id,system_instance_id,action,status,jsonb_build_object('subscription_id',payload->>'subscription_id','plan_id',payload->>'plan_id','system_id',payload->>'system_id','instance_id',payload->>'instance_id','retry',payload->'retry') AS payload,CASE WHEN error_message IS NOT NULL THEN 'Falha registrada; consulte a operação.' END AS error_message,started_at,completed_at,created_at FROM public.neroxa_provisioning_jobs ORDER BY created_at DESC,id LIMIT 1001)x;
 ELSIF p_operation='list-instances' THEN
  SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') INTO v_items FROM (SELECT id,organization_id,system_id,plan_id,subscription_id,name,slug,system_type,status,created_at,updated_at FROM public.neroxa_system_instances ORDER BY created_at DESC,id LIMIT 1001)x;
 END IF;
 IF v_items IS NOT NULL THEN
  IF jsonb_array_length(v_items)>1000 THEN RAISE EXCEPTION 'Pagination required' USING ERRCODE='54000'; END IF;
  RETURN jsonb_build_object('items',v_items);
 END IF;
 v_id:=(p_input->>'id')::uuid;
 IF p_operation IN ('job-status','retry-job') THEN
  SELECT * INTO v_job FROM public.neroxa_provisioning_jobs WHERE id=v_id FOR UPDATE;
  IF NOT FOUND OR v_job.system_instance_id IS NULL THEN RAISE EXCEPTION 'Job unavailable' USING ERRCODE='22023'; END IF;
  SELECT * INTO v_inst FROM public.neroxa_system_instances WHERE id=v_job.system_instance_id AND organization_id=v_job.organization_id FOR UPDATE;
  IF NOT FOUND OR v_inst.status='ARCHIVED' THEN RAISE EXCEPTION 'Instance unavailable' USING ERRCODE='22023'; END IF;
  v_org:=v_job.organization_id; v_resource:='PROVISIONING_JOB';
  IF p_operation='retry-job' THEN
   v_related:=public.retry_neroxa_provisioning_job(v_id);
   IF NOT EXISTS(SELECT 1 FROM public.neroxa_provisioning_jobs WHERE id=v_related AND system_instance_id=v_inst.id AND organization_id=v_org AND status='PENDING') THEN RAISE EXCEPTION 'Retry receipt mismatch'; END IF;
  ELSE
   v_status:=p_input->>'status'; v_reference:=btrim(p_input->>'reference');
   IF v_status NOT IN ('RUNNING','COMPLETED','FAILED','CANCELLED') OR length(v_reference)>300 THEN RAISE EXCEPTION 'Invalid job status' USING ERRCODE='22023'; END IF;
   IF v_status IN ('RUNNING','COMPLETED') AND NOT EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE id=v_inst.subscription_id AND organization_id=v_org AND status='ACTIVE') THEN RAISE EXCEPTION 'Active subscription required' USING ERRCODE='22023'; END IF;
   IF v_status='COMPLETED' AND (length(v_reference)<8 OR v_inst.status='SUSPENDED') THEN RAISE EXCEPTION 'Manual provisioning verification reference required' USING ERRCODE='22023'; END IF;
   PERFORM public.update_neroxa_provisioning_job_status(v_id,v_status::public.neroxa_provisioning_status,CASE WHEN v_status='FAILED' THEN v_reference ELSE NULL END);
   IF NOT EXISTS(SELECT 1 FROM public.neroxa_provisioning_jobs WHERE id=v_id AND status::text=v_status) THEN RAISE EXCEPTION 'Status mismatch'; END IF;
  END IF;
 ELSE
  SELECT * INTO v_inst FROM public.neroxa_system_instances WHERE id=v_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Instance missing' USING ERRCODE='22023'; END IF;
  v_org:=v_inst.organization_id; v_resource:='INSTANCE';
  IF p_operation='instance-status' THEN
   v_status:=p_input->>'status';
   IF v_status NOT IN ('ACTIVE','SUSPENDED','ARCHIVED') THEN RAISE EXCEPTION 'Invalid status' USING ERRCODE='22023'; END IF;
   IF v_status='ACTIVE' AND (NOT EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE id=v_inst.subscription_id AND organization_id=v_org AND status='ACTIVE') OR NOT EXISTS(SELECT 1 FROM public.neroxa_provisioning_jobs WHERE system_instance_id=v_id AND organization_id=v_org AND status='COMPLETED')) THEN RAISE EXCEPTION 'Completed provisioning and active subscription required' USING ERRCODE='22023'; END IF;
   IF public.transition_neroxa_instance_status(v_id,v_status::public.neroxa_instance_status)::text IS DISTINCT FROM v_status THEN RAISE EXCEPTION 'Transition not confirmed'; END IF;
  ELSIF p_operation='edit-instance' THEN
   IF v_inst.status='ARCHIVED' OR length(btrim(p_input->>'name')) NOT BETWEEN 1 AND 300 OR p_input->>'slug' !~ '^[a-z0-9]+(-[a-z0-9]+)*$' OR length(p_input->>'slug')>100 OR p_input->>'system_type' IS DISTINCT FROM v_inst.system_type THEN RAISE EXCEPTION 'Invalid edit or immutable system type' USING ERRCODE='22023'; END IF;
   UPDATE public.neroxa_system_instances SET name=btrim(p_input->>'name'),slug=p_input->>'slug',updated_at=now() WHERE id=v_id RETURNING to_jsonb(neroxa_system_instances) INTO v_result;
  ELSIF p_operation='delete-instance' THEN
   v_result:=public.delete_neroxa_system_instance_safely(v_id);
   IF v_result->>'deleted' IS DISTINCT FROM 'true' OR v_result->>'instance_id' IS DISTINCT FROM v_id::text THEN RAISE EXCEPTION 'Deletion not confirmed'; END IF;
  ELSE RAISE EXCEPTION 'Operation denied' USING ERRCODE='22023'; END IF;
 END IF;
 v_audit:=public.record_neroxa_audit(upper(replace(p_operation,'-','_')),v_resource,v_id,v_org,jsonb_build_object('status',v_status,'verification_reference',v_reference,'related_id',v_related,'channel','MASTER_PRIVATE'));
 IF v_audit IS NULL THEN RAISE EXCEPTION 'Audit missing'; END IF;
 RETURN jsonb_build_object('id',v_id,'organization_id',v_org,'audit_id',v_audit,'related_id',v_related,'committed',true,'item',v_result);
END
$function$;
REVOKE ALL ON FUNCTION private.neroxa_master_operations_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
COMMIT;
