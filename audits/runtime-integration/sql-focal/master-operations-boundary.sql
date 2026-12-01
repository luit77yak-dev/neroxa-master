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
 v_revision text; v_snapshot jsonb; v_platform jsonb; v_security jsonb; v_profile jsonb;
 v_ticket public.neroxa_support_tickets%ROWTYPE; v_message uuid; v_action text;
BEGIN
 IF jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR octet_length(p_input::text)>65536 THEN RAISE EXCEPTION 'Invalid payload' USING ERRCODE='22023'; END IF;
 IF v_user IS NULL OR auth.jwt()->>'role' IS DISTINCT FROM 'authenticated' OR auth.jwt()->>'aal' IS DISTINCT FROM 'aal2' OR coalesce(auth.jwt()->>'session_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' OR coalesce(auth.jwt()->>'exp','') !~ '^[0-9]{1,12}$' THEN RAISE EXCEPTION 'Session denied' USING ERRCODE='42501'; END IF;
 v_session:=(auth.jwt()->>'session_id')::uuid;
 IF (auth.jwt()->>'exp')::bigint<=extract(epoch from clock_timestamp()) OR NOT EXISTS(SELECT 1 FROM auth.sessions WHERE id=v_session AND user_id=v_user) THEN RAISE EXCEPTION 'Session denied' USING ERRCODE='42501'; END IF;
 SELECT role INTO v_role FROM public.neroxa_platform_members WHERE user_id=v_user AND active;
 IF v_role IS NULL THEN RAISE EXCEPTION 'Platform denied' USING ERRCODE='42501'; END IF;
 IF p_operation='legal-profile' AND v_role NOT IN ('SUPER_ADMIN','ADMIN') THEN RAISE EXCEPTION 'Profile denied' USING ERRCODE='42501'; END IF;
 IF p_operation NOT IN ('overview','list-systems','legal-profile') AND v_role NOT IN ('SUPER_ADMIN','ADMIN','SUPPORT') THEN RAISE EXCEPTION 'Operations denied' USING ERRCODE='42501'; END IF;
 IF p_operation IN ('list-support-tickets','list-support-messages','support-create','support-status','support-priority','support-assign','support-reply') THEN
  v_keys:=CASE p_operation WHEN 'list-support-tickets' THEN ARRAY[]::text[] WHEN 'list-support-messages' THEN ARRAY['id'] WHEN 'support-create' THEN ARRAY['organization_id','subject','description','category','priority'] WHEN 'support-status' THEN ARRAY['id','status'] WHEN 'support-priority' THEN ARRAY['id','priority'] WHEN 'support-assign' THEN ARRAY['id'] WHEN 'support-reply' THEN ARRAY['id','body','internal'] END;
  IF NOT p_input ?& v_keys OR p_input-v_keys<>'{}'::jsonb OR EXISTS(SELECT 1 FROM jsonb_each(p_input)e WHERE jsonb_typeof(e.value) IS DISTINCT FROM CASE WHEN e.key='internal' THEN 'boolean' ELSE 'string' END) THEN RAISE EXCEPTION 'Invalid support fields' USING ERRCODE='22023'; END IF;
  IF p_operation='list-support-tickets' THEN
   SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.updated_at DESC,x.id DESC),'[]'::jsonb) INTO v_items FROM
    (SELECT t.*,jsonb_build_object('id',o.id,'trade_name',o.trade_name,'legal_name',o.legal_name) AS organization FROM public.neroxa_support_tickets t JOIN public.neroxa_organizations o ON o.id=t.organization_id ORDER BY t.updated_at DESC,t.id DESC LIMIT 1001)x;
  ELSIF p_operation='list-support-messages' THEN
   v_id:=(p_input->>'id')::uuid;
   IF NOT EXISTS(SELECT 1 FROM public.neroxa_support_tickets WHERE id=v_id) THEN RAISE EXCEPTION 'Ticket unavailable' USING ERRCODE='22023'; END IF;
   SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at,x.id),'[]'::jsonb) INTO v_items FROM (SELECT id,ticket_id,author_user_id,body,internal,created_at FROM public.neroxa_support_messages WHERE ticket_id=v_id ORDER BY created_at,id LIMIT 1001)x;
  END IF;
  IF v_items IS NOT NULL THEN
   IF jsonb_array_length(v_items)>1000 THEN RAISE EXCEPTION 'Pagination required' USING ERRCODE='54000'; END IF;
   RETURN jsonb_build_object('items',v_items);
  END IF;
  IF p_operation='support-create' THEN
   v_org:=(p_input->>'organization_id')::uuid;
   IF NOT EXISTS(SELECT 1 FROM public.neroxa_organizations WHERE id=v_org) OR length(btrim(p_input->>'subject')) NOT BETWEEN 1 AND 300 OR length(btrim(p_input->>'description')) NOT BETWEEN 1 AND 10000 OR length(btrim(p_input->>'category')) NOT BETWEEN 1 AND 100 OR p_input->>'priority' NOT IN ('LOW','NORMAL','HIGH','URGENT') THEN RAISE EXCEPTION 'Invalid ticket' USING ERRCODE='22023'; END IF;
   INSERT INTO public.neroxa_support_tickets(organization_id,subject,description,category,priority,created_by_user_id)
    VALUES(v_org,btrim(p_input->>'subject'),btrim(p_input->>'description'),btrim(p_input->>'category'),(p_input->>'priority')::public.neroxa_support_ticket_priority,v_user) RETURNING id INTO v_id;
   v_action:='SUPPORT_TICKET_CREATED';
  ELSE
   v_id:=(p_input->>'id')::uuid;
   SELECT * INTO v_ticket FROM public.neroxa_support_tickets WHERE id=v_id FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Ticket unavailable' USING ERRCODE='22023'; END IF;
   v_org:=v_ticket.organization_id;
   v_action:='SUPPORT_TICKET_UPDATED';
   IF p_operation='support-status' THEN
    v_status:=p_input->>'status';
    IF v_status NOT IN ('OPEN','IN_PROGRESS','WAITING_CLIENT','RESOLVED','CLOSED') THEN RAISE EXCEPTION 'Invalid status' USING ERRCODE='22023'; END IF;
    UPDATE public.neroxa_support_tickets SET status=v_status::public.neroxa_support_ticket_status,
     resolved_at=CASE WHEN v_status='RESOLVED' THEN coalesce(resolved_at,now()) WHEN v_status='CLOSED' THEN resolved_at ELSE NULL END,
     closed_at=CASE WHEN v_status='CLOSED' THEN coalesce(closed_at,now()) ELSE NULL END,updated_at=now() WHERE id=v_id;
   ELSIF p_operation='support-priority' THEN
    IF p_input->>'priority' NOT IN ('LOW','NORMAL','HIGH','URGENT') THEN RAISE EXCEPTION 'Invalid priority' USING ERRCODE='22023'; END IF;
    UPDATE public.neroxa_support_tickets SET priority=(p_input->>'priority')::public.neroxa_support_ticket_priority,updated_at=now() WHERE id=v_id;
   ELSIF p_operation='support-assign' THEN
    IF v_ticket.status IN ('CLOSED','RESOLVED') THEN RAISE EXCEPTION 'Reopen ticket first' USING ERRCODE='22023'; END IF;
    UPDATE public.neroxa_support_tickets SET assignee_user_id=v_user,status='IN_PROGRESS',resolved_at=NULL,closed_at=NULL,updated_at=now() WHERE id=v_id;
   ELSIF p_operation='support-reply' THEN
    IF length(btrim(p_input->>'body')) NOT BETWEEN 1 AND 10000 OR (v_ticket.status IN ('CLOSED','RESOLVED') AND NOT (p_input->>'internal')::boolean) THEN RAISE EXCEPTION 'Invalid reply or reopen ticket first' USING ERRCODE='22023'; END IF;
    INSERT INTO public.neroxa_support_messages(ticket_id,author_user_id,body,internal) VALUES(v_id,v_user,btrim(p_input->>'body'),(p_input->>'internal')::boolean) RETURNING id INTO v_message;
    UPDATE public.neroxa_support_tickets SET last_response_at=now(),updated_at=now(),status=CASE WHEN (p_input->>'internal')::boolean THEN status ELSE 'IN_PROGRESS'::public.neroxa_support_ticket_status END WHERE id=v_id;
    v_action:=CASE WHEN (p_input->>'internal')::boolean THEN 'SUPPORT_INTERNAL_NOTE_ADDED' ELSE 'SUPPORT_REPLY_ADDED' END;
   END IF;
  END IF;
  INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
   VALUES(v_user,v_org,v_action,'SUPPORT_TICKET',v_id,jsonb_build_object('channel','MASTER_PRIVATE','operation',p_operation,'message_id',v_message)) RETURNING id INTO v_audit;
  IF v_id IS NULL OR v_audit IS NULL THEN RAISE EXCEPTION 'Missing support receipt'; END IF;
  RETURN jsonb_build_object('id',v_id,'organization_id',v_org,'audit_id',v_audit,'committed',true);
 END IF;
 IF p_operation IN ('settings-snapshot','settings-audit','save-settings') THEN
  IF v_role NOT IN ('SUPER_ADMIN','ADMIN') THEN RAISE EXCEPTION 'Settings denied' USING ERRCODE='42501'; END IF;
  IF p_operation='settings-audit' THEN
   IF p_input<>'{}'::jsonb THEN RAISE EXCEPTION 'Invalid fields' USING ERRCODE='22023'; END IF;
   -- Historical details are deliberately omitted: they may contain sensitive payloads.
   SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.created_at DESC,x.id DESC),'[]'::jsonb) INTO v_items
   FROM (SELECT id,actor_id,organization_id,action,resource_type,resource_id,'{}'::jsonb AS details,created_at
         FROM public.neroxa_audit_logs ORDER BY created_at DESC,id DESC LIMIT 100)x;
   RETURN jsonb_build_object('items',v_items);
  END IF;
  IF p_operation='save-settings' THEN
   -- Serialize with other writers, including legacy paths. No new grant.
   LOCK TABLE public.neroxa_platform_settings IN SHARE ROW EXCLUSIVE MODE;
  ELSIF p_input<>'{}'::jsonb THEN RAISE EXCEPTION 'Invalid fields' USING ERRCODE='22023';
  END IF;
  WITH defaults(key,defaults) AS (VALUES
   ('platform','{"name":"Neroxa","timezone":"America/Sao_Paulo","currency":"BRL","maintenance_mode":false}'::jsonb),
   ('security','{"session_timeout_minutes":480,"require_reauthentication_for_sensitive_actions":true}'::jsonb),
   ('legal_profile','{"entity_type":"INDIVIDUAL","trade_name":"Neroxa | Soluções Personalizadas","legal_name":"","tax_id":"","signer_name":"","signer_role":"Fundador / Responsável pela Neroxa"}'::jsonb))
  SELECT md5(jsonb_object_agg(d.key,jsonb_build_object('value',s.value,'updated_at',s.updated_at))::text),
   jsonb_object_agg(d.key,d.defaults||coalesce((SELECT jsonb_object_agg(e.key,e.value) FROM jsonb_each(s.value)e WHERE d.defaults ? e.key),'{}'::jsonb))
   INTO v_revision,v_snapshot FROM defaults d LEFT JOIN public.neroxa_platform_settings s USING(key);
  IF p_operation='settings-snapshot' THEN RETURN v_snapshot||jsonb_build_object('revision',v_revision); END IF;
  IF NOT p_input ?& ARRAY['revision','platform','security','legal_profile'] OR p_input-ARRAY['revision','platform','security','legal_profile']<>'{}'::jsonb
     OR jsonb_typeof(p_input->'revision') IS DISTINCT FROM 'string' OR p_input->>'revision' IS DISTINCT FROM v_revision THEN
   RAISE EXCEPTION 'Settings changed; reload required' USING ERRCODE='22023';
  END IF;
  v_platform:=p_input->'platform'; v_security:=p_input->'security'; v_profile:=p_input->'legal_profile';
  IF jsonb_typeof(v_platform) IS DISTINCT FROM 'object' OR NOT v_platform ?& ARRAY['name','timezone','currency','maintenance_mode']
     OR v_platform-ARRAY['name','timezone','currency','maintenance_mode']<>'{}'::jsonb
     OR jsonb_typeof(v_platform->'name') IS DISTINCT FROM 'string' OR length(btrim(v_platform->>'name')) NOT BETWEEN 1 AND 300
     OR jsonb_typeof(v_platform->'timezone') IS DISTINCT FROM 'string' OR v_platform->>'timezone' NOT IN ('America/Sao_Paulo','America/Manaus','America/Belem','UTC')
     OR jsonb_typeof(v_platform->'currency') IS DISTINCT FROM 'string' OR v_platform->>'currency' NOT IN ('BRL','USD','EUR')
     OR jsonb_typeof(v_platform->'maintenance_mode') IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'Invalid platform settings' USING ERRCODE='22023'; END IF;
  IF jsonb_typeof(v_security) IS DISTINCT FROM 'object' OR NOT v_security ?& ARRAY['session_timeout_minutes','require_reauthentication_for_sensitive_actions']
     OR v_security-ARRAY['session_timeout_minutes','require_reauthentication_for_sensitive_actions']<>'{}'::jsonb
     OR jsonb_typeof(v_security->'session_timeout_minutes') IS DISTINCT FROM 'number' OR v_security->>'session_timeout_minutes' !~ '^[0-9]{1,4}$'
     OR jsonb_typeof(v_security->'require_reauthentication_for_sensitive_actions') IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'Invalid security settings' USING ERRCODE='22023'; END IF;
  IF (v_security->>'session_timeout_minutes')::integer NOT BETWEEN 15 AND 1440 THEN RAISE EXCEPTION 'Invalid timeout' USING ERRCODE='22023'; END IF;
  IF jsonb_typeof(v_profile) IS DISTINCT FROM 'object' OR NOT v_profile ?& ARRAY['entity_type','trade_name','legal_name','tax_id','signer_name','signer_role']
     OR v_profile-ARRAY['entity_type','trade_name','legal_name','tax_id','signer_name','signer_role']<>'{}'::jsonb
     OR v_profile->>'entity_type' IS DISTINCT FROM 'INDIVIDUAL'
     OR EXISTS(SELECT 1 FROM jsonb_each(v_profile)e WHERE jsonb_typeof(e.value) IS DISTINCT FROM 'string' OR length(e.value#>>'{}')>300)
     OR length(btrim(v_profile->>'trade_name'))<1 OR length(v_profile->>'tax_id')>32 THEN RAISE EXCEPTION 'Invalid legal profile' USING ERRCODE='22023'; END IF;
  INSERT INTO public.neroxa_platform_settings AS old(key,value,updated_by_user_id,updated_at)
   VALUES('platform',v_platform,v_user,clock_timestamp()),('security',v_security,v_user,clock_timestamp()),('legal_profile',v_profile,v_user,clock_timestamp())
   ON CONFLICT(key) DO UPDATE SET value=old.value||excluded.value,updated_by_user_id=excluded.updated_by_user_id,updated_at=excluded.updated_at;
  INSERT INTO public.neroxa_audit_logs(actor_id,action,resource_type,details)
   VALUES(v_user,'PLATFORM_SETTINGS_UPDATED','platform_settings','{"keys":["platform","security","legal_profile"],"channel":"MASTER_PRIVATE"}'::jsonb)
   RETURNING id INTO v_audit;
  SELECT md5(jsonb_object_agg(key,jsonb_build_object('value',value,'updated_at',updated_at))::text) INTO v_revision FROM public.neroxa_platform_settings WHERE key IN ('platform','security','legal_profile');
  IF v_audit IS NULL OR v_revision IS NULL THEN RAISE EXCEPTION 'Missing settings receipt'; END IF;
  RETURN jsonb_build_object('revision',v_revision,'audit_id',v_audit,'committed',true);
 END IF;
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
