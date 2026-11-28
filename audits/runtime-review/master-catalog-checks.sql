\set ON_ERROR_STOP on
DO $test$
DECLARE
 a uuid:='30000000-0000-4000-8000-000000000001';
 b uuid:='30000000-0000-4000-8000-000000000002';
 pa uuid:='50000000-0000-4000-8000-000000000001';
 pb uuid:='50000000-0000-4000-8000-000000000002';
 claims jsonb:=jsonb_build_object('sub','20000000-0000-4000-8000-000000000001','session_id','10000000-0000-4000-8000-000000000001','role','authenticated','aal','aal2','exp',floor(extract(epoch FROM now()))::bigint+600);
 payload jsonb;
 r jsonb;
 gid uuid;
 aid uuid;
 before_audit int;
BEGIN
 IF has_function_privilege('authenticated','private.neroxa_master_catalog_v1(text,jsonb)','EXECUTE')
 OR has_function_privilege('neroxa_commercial_runtime','private.neroxa_master_catalog_v1(text,jsonb)','EXECUTE')
 OR has_function_privilege('neroxa_commercial_admin_runtime','private.neroxa_master_catalog_v1(text,jsonb)','EXECUTE')
 OR has_function_privilege('anon','private.neroxa_master_catalog_v1(text,jsonb)','EXECUTE') THEN
 RAISE EXCEPTION 'Unexpected candidate grant'; END IF;
 PERFORM set_config('request.jwt.claims',claims::text,true);
 r:=private.neroxa_master_catalog_v1('instances','{}');
 IF jsonb_array_length(r->'instances')<>1 OR r#>>'{instances,0,id}'<>a::text THEN RAISE EXCEPTION 'Instance list scope'; END IF;
 BEGIN
  PERFORM private.neroxa_master_catalog_v1('read',jsonb_build_object('instance_id',b));
  RAISE EXCEPTION 'Unexpected cross-store read';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 payload:=jsonb_build_object('instance_id',a,'id',NULL,'fields',jsonb_build_object(
  'name','Frutas','required',true,'min_selections',1,'max_selections',2,'active',true,'sort_order',0,
  'addons',jsonb_build_array(jsonb_build_object('id',NULL,'name','Banana','price_delta',2.50,'active',true,'sort_order',0)),
  'product_ids',jsonb_build_array(pa)));
 r:=private.neroxa_master_catalog_v1('save-group',payload);
 gid:=(r->>'id')::uuid;
 IF r->>'committed'<>'true' OR r->>'audit_id' IS NULL THEN RAISE EXCEPTION 'Missing receipt'; END IF;
 SELECT id INTO STRICT aid FROM public.neroxa_storefront_addons WHERE group_id=gid;
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_storefront_product_addon_groups WHERE group_id=gid AND product_id=pa) THEN RAISE EXCEPTION 'Missing link'; END IF;
 SELECT count(*) INTO before_audit FROM public.neroxa_audit_logs;
 BEGIN
  PERFORM private.neroxa_master_catalog_v1('save-group',jsonb_set(payload,'{fields,product_ids}',jsonb_build_array(pb)));
  RAISE EXCEPTION 'Unexpected cross-store link';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM private.neroxa_master_catalog_v1('save-group',jsonb_set(payload,'{fields,addons}','[]'::jsonb));
  RAISE EXCEPTION 'Unexpected impossible group';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF (SELECT count(*) FROM public.neroxa_storefront_addon_groups)<>1 OR (SELECT count(*) FROM public.neroxa_audit_logs)<>before_audit THEN RAISE EXCEPTION 'Partial group write'; END IF;
 BEGIN
  PERFORM set_config('fixture.audit_failure','yes',true);
  PERFORM private.neroxa_master_catalog_v1('save-group',payload);
  RAISE EXCEPTION 'Unexpected audit success';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM<>'Synthetic audit failure' THEN RAISE; END IF;
 END;
 IF (SELECT count(*) FROM public.neroxa_storefront_addon_groups)<>1 OR (SELECT count(*) FROM public.neroxa_audit_logs)<>before_audit THEN RAISE EXCEPTION 'Audit rollback failed'; END IF;
 PERFORM set_config('fixture.audit_failure','no',true);
 payload:=jsonb_set(payload,'{id}',to_jsonb(gid));
 payload:=jsonb_set(payload,'{fields,addons,0,id}',to_jsonb(aid));
 payload:=jsonb_set(payload,'{fields,addons,0,price_delta}','3.50'::jsonb);
 PERFORM private.neroxa_master_catalog_v1('save-group',payload);
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_storefront_addons WHERE id=aid AND price_delta=3.50) THEN RAISE EXCEPTION 'Identity not preserved'; END IF;
 r:=private.neroxa_master_catalog_v1('read',jsonb_build_object('instance_id',a));
 IF jsonb_array_length(r->'addon_groups')<>1 OR jsonb_array_length(r->'addons')<>1 OR jsonb_array_length(r->'product_addon_groups')<>1 THEN RAISE EXCEPTION 'Group projection invalid'; END IF;
 PERFORM set_config('request.jwt.claims',jsonb_set(claims,'{aal}','"aal1"'::jsonb)::text,true);
 BEGIN
  PERFORM private.neroxa_master_catalog_v1('read',jsonb_build_object('instance_id',a));
  RAISE EXCEPTION 'Unexpected AAL1 access';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claims',jsonb_set(claims,'{session_id}','"10000000-0000-4000-8000-000000000002"'::jsonb)::text,true);
 BEGIN
  PERFORM private.neroxa_master_catalog_v1('read',jsonb_build_object('instance_id',a));
  RAISE EXCEPTION 'Unexpected missing session access';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'MASTER_GROUP_SCOPE_ATOMIC_AUDIT_SYNTHETIC_PG17=PASS';
END
$test$;
