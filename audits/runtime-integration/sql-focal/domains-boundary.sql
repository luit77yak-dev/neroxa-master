-- Review-only. No runtime grant until independent admission.
BEGIN;
CREATE OR REPLACE FUNCTION private.neroxa_master_domains_v1(p_operation text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $fn$
DECLARE
 u uuid:=auth.uid(); s uuid; r public.neroxa_platform_role; keys text[];
 idv uuid; inst public.neroxa_system_instances%ROWTYPE; dom public.neroxa_system_domains%ROWTYPE;
 hostname text; primaryv boolean; proof jsonb; aid uuid; result_status text; prev_status text;
BEGIN
 IF jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR octet_length(p_input::text)>8192 THEN RAISE EXCEPTION 'Invalid payload' USING ERRCODE='22023'; END IF;
 IF u IS NULL OR auth.jwt()->>'role' IS DISTINCT FROM 'authenticated' OR auth.jwt()->>'aal' IS DISTINCT FROM 'aal2' OR coalesce(auth.jwt()->>'session_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' OR coalesce(auth.jwt()->>'exp','') !~ '^[0-9]{1,12}$' THEN RAISE EXCEPTION 'Session denied' USING ERRCODE='42501'; END IF;
 s:=(auth.jwt()->>'session_id')::uuid;
 IF (auth.jwt()->>'exp')::bigint<=extract(epoch from clock_timestamp()) OR NOT EXISTS(SELECT 1 FROM auth.sessions WHERE id=s AND user_id=u) THEN RAISE EXCEPTION 'Session denied' USING ERRCODE='42501'; END IF;
 SELECT role INTO r FROM public.neroxa_platform_members WHERE user_id=u AND active;
 IF r IS NULL OR r NOT IN ('SUPER_ADMIN','ADMIN','SUPPORT') THEN RAISE EXCEPTION 'Domain management denied' USING ERRCODE='42501'; END IF;
 keys:=CASE p_operation WHEN 'create' THEN ARRAY['instance_id','domain','is_primary'] WHEN 'update' THEN ARRAY['id','domain','is_primary'] WHEN 'disable' THEN ARRAY['id'] WHEN 'delete' THEN ARRAY['id'] WHEN 'verify' THEN ARRAY['id','domain','proof'] ELSE NULL END;
 IF keys IS NULL OR NOT p_input ?& keys OR p_input-keys<>'{}'::jsonb THEN RAISE EXCEPTION 'Invalid fields' USING ERRCODE='22023'; END IF;
 IF p_operation IN ('create','update','verify') THEN
  IF jsonb_typeof(p_input->'domain') IS DISTINCT FROM 'string' OR length(p_input->>'domain')>253 OR p_input->>'domain' !~ '^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$' THEN RAISE EXCEPTION 'Invalid hostname' USING ERRCODE='22023'; END IF;
  hostname:=p_input->>'domain';
 END IF;
 IF p_operation IN ('create','update') THEN
  IF jsonb_typeof(p_input->'is_primary') IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'Invalid primary flag' USING ERRCODE='22023'; END IF;
  primaryv:=(p_input->>'is_primary')::boolean;
 END IF;
 -- Consistent lock order: instance first, then domain, then subscription check.
 IF p_operation='create' THEN
  IF jsonb_typeof(p_input->'instance_id') IS DISTINCT FROM 'string' THEN RAISE EXCEPTION 'Invalid instance' USING ERRCODE='22023'; END IF;
  SELECT * INTO inst FROM public.neroxa_system_instances WHERE id=(p_input->>'instance_id')::uuid FOR UPDATE;
 ELSE
  IF jsonb_typeof(p_input->'id') IS DISTINCT FROM 'string' THEN RAISE EXCEPTION 'Invalid domain id' USING ERRCODE='22023'; END IF;
  idv:=(p_input->>'id')::uuid;
  SELECT i.* INTO inst FROM public.neroxa_system_instances i JOIN public.neroxa_system_domains d ON d.system_instance_id=i.id WHERE d.id=idv FOR UPDATE OF i;
 END IF;
 IF inst.id IS NULL OR inst.status='ARCHIVED' THEN RAISE EXCEPTION 'Instance unavailable' USING ERRCODE='22023'; END IF;
 IF p_operation<>'create' THEN
  SELECT * INTO dom FROM public.neroxa_system_domains WHERE id=idv AND system_instance_id=inst.id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Domain unavailable' USING ERRCODE='22023'; END IF;
  prev_status:=dom.status::text;
 END IF;
 IF p_operation IN ('create','update','verify') THEN
  IF inst.status NOT IN ('ACTIVE','PROVISIONING') OR NOT EXISTS(SELECT 1 FROM public.neroxa_subscriptions b JOIN public.neroxa_plans p ON p.id=b.plan_id JOIN public.neroxa_systems sys ON sys.id=p.system_id WHERE b.id=inst.subscription_id AND b.organization_id=inst.organization_id AND b.status='ACTIVE' AND p.id=inst.plan_id AND p.system_id=inst.system_id AND p.active AND sys.active AND sys.system_type=inst.system_type) THEN RAISE EXCEPTION 'Active compatible subscription required' USING ERRCODE='22023'; END IF;
  IF hostname='food.neroxa.ia.br' AND inst.system_type<>'FOOD' THEN RAISE EXCEPTION 'Domain requires Food system' USING ERRCODE='22023'; END IF;
  IF hostname IN ('neroxa.ia.br','master.neroxa.ia.br','clientes.neroxa.ia.br') THEN RAISE EXCEPTION 'Reserved hostname' USING ERRCODE='22023'; END IF;
 END IF;
 IF p_operation='create' THEN
  INSERT INTO public.neroxa_system_domains(system_instance_id,domain,is_primary,status) VALUES(inst.id,hostname,primaryv,'PENDING') RETURNING id,status::text INTO idv,result_status;
 ELSIF p_operation='update' THEN
  IF dom.domain<>hostname AND dom.status='VERIFIED' THEN RAISE EXCEPTION 'Verified hostname must be migrated separately' USING ERRCODE='22023'; END IF;
  IF primaryv AND dom.status='DISABLED' THEN RAISE EXCEPTION 'Disabled primary denied' USING ERRCODE='22023'; END IF;
  UPDATE public.neroxa_system_domains SET domain=hostname,is_primary=primaryv,updated_at=now() WHERE id=idv RETURNING status::text INTO result_status;
 ELSIF p_operation='disable' THEN
  IF dom.is_primary OR dom.status='DISABLED' THEN RAISE EXCEPTION 'Disable denied' USING ERRCODE='22023'; END IF;
  UPDATE public.neroxa_system_domains SET status='DISABLED',verified_at=NULL,updated_at=now() WHERE id=idv;
  result_status:='DISABLED';
 ELSIF p_operation='delete' THEN
  IF dom.is_primary OR dom.status<>'DISABLED' THEN RAISE EXCEPTION 'Disable non-primary before deletion' USING ERRCODE='22023'; END IF;
  DELETE FROM public.neroxa_system_domains WHERE id=idv;
 ELSE
  proof:=p_input->'proof';
  IF hostname<>'food.neroxa.ia.br' OR dom.domain<>hostname OR inst.system_type<>'FOOD' OR dom.status NOT IN ('PENDING','VERIFYING','FAILED','DISABLED') OR jsonb_typeof(proof) IS DISTINCT FROM 'object' OR proof-ARRAY['provider','domain','route_id','certificate_id']<>'{}'::jsonb OR proof->>'provider' IS DISTINCT FROM 'CLOUDFLARE_WORKER_DOMAIN' OR proof->>'domain' IS DISTINCT FROM hostname OR coalesce(proof->>'route_id','') !~ '^[a-f0-9]{32,64}$' OR coalesce(proof->>'certificate_id','') !~ '^[a-f0-9A-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN RAISE EXCEPTION 'Cloudflare proof required' USING ERRCODE='22023'; END IF;
  UPDATE public.neroxa_system_domains SET status='VERIFIED',verified_at=now(),updated_at=now() WHERE id=idv;
  result_status:='VERIFIED';
 END IF;
 INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
 VALUES(u,inst.organization_id,'DOMAIN_'||upper(p_operation),'SYSTEM_DOMAIN',idv,jsonb_build_object('channel','MASTER_PRIVATE','instance_id',inst.id,'domain',coalesce(hostname,dom.domain),'previous_status',prev_status,'status',result_status,'routing_proof',proof))
 RETURNING id INTO aid;
 IF idv IS NULL OR aid IS NULL THEN RAISE EXCEPTION 'Missing receipt'; END IF;
 RETURN jsonb_build_object('id',idv,'instance_id',inst.id,'organization_id',inst.organization_id,'audit_id',aid,'status',result_status,'deleted',p_operation='delete','committed',true);
END
$fn$;
REVOKE ALL ON FUNCTION private.neroxa_master_domains_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
COMMIT;
