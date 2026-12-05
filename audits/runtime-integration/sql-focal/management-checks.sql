-- Closed ACL plus synthetic transactional checks. Never execute against commercial data.
DO $$ DECLARE r text; BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','neroxa_commercial_runtime','neroxa_commercial_admin_runtime','neroxa_commercial_master_runtime'] LOOP
 IF has_function_privilege(r,'private.neroxa_master_management_v1(text,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'Premature admission %',r; END IF;
 END LOOP;
END $$;
BEGIN;
INSERT INTO auth.sessions VALUES('00000000-0000-4000-8000-000000000101','00000000-0000-4000-8000-000000000102');
INSERT INTO public.neroxa_platform_members(user_id,role) VALUES('00000000-0000-4000-8000-000000000102','ADMIN');
SELECT set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-4000-8000-000000000102','session_id','00000000-0000-4000-8000-000000000101','role','authenticated','aal','aal1','exp',extract(epoch from now())::bigint+600)::text,true);
SELECT public.expect_denied($q$SELECT private.neroxa_master_management_v1('snapshot','{}')$q$);
SELECT set_config('request.jwt.claims',jsonb_set(current_setting('request.jwt.claims')::jsonb,'{aal}','"aal2"')::text,true);
DO $$
DECLARE food uuid; other uuid; prod uuid; plan uuid; rec jsonb; payload jsonb;
BEGIN
 rec:=private.neroxa_master_management_v1('save-system','{"id":null,"name":"Test Food","slug":"test-food-mgmt","description":null,"system_type":"FOOD","version":"1.0.0","active":true}');
 food:=(rec->>'id')::uuid;
 rec:=private.neroxa_master_management_v1('save-system','{"id":null,"name":"Test Clinic","slug":"test-clinic-mgmt","description":null,"system_type":"CLINIC","version":"1.0.0","active":true}');
 other:=(rec->>'id')::uuid;
 rec:=private.neroxa_master_management_v1('save-product',jsonb_build_object('id',NULL,'name','Food product','slug','test-food-product','description',NULL,'system_id',food,'price_monthly',0,'setup_price',0,'category','SOLUTION','active',true,'plan_ids','[]'::jsonb));
 prod:=(rec->>'id')::uuid;
 payload:=jsonb_build_object('id',NULL,'name','Food plan','slug','test-food-plan','description',NULL,'system_id',food,'price_monthly',49.90,'setup_price',99,'billing_period','MONTHLY','commercial_model','SUBSCRIPTION','maintenance_price',NULL,'active',true,'product_ids',jsonb_build_array(prod),'feature_keys',jsonb_build_array('admin_panel'));
 PERFORM public.expect_denied(format('SELECT private.neroxa_master_management_v1(%L,%L::jsonb)','save-plan',jsonb_set(payload,'{system_id}',to_jsonb(other))));
 IF EXISTS(SELECT 1 FROM public.neroxa_plans WHERE slug='test-food-plan') THEN RAISE EXCEPTION 'Partial write'; END IF;
 rec:=private.neroxa_master_management_v1('save-plan',payload);plan:=(rec->>'id')::uuid;
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_plan_products WHERE plan_id=plan AND product_id=prod AND included) OR NOT EXISTS(SELECT 1 FROM public.neroxa_plan_features WHERE plan_id=plan AND feature_key='admin_panel' AND enabled) OR NOT EXISTS(SELECT 1 FROM public.neroxa_audit_logs WHERE id=(rec->>'audit_id')::uuid AND resource_id=plan) THEN RAISE EXCEPTION 'Atomic receipt missing'; END IF;
 UPDATE public.neroxa_plan_products SET quantity=3 WHERE plan_id=plan AND product_id=prod;
 payload:=jsonb_set(jsonb_set(payload,'{id}',to_jsonb(plan)),'{name}','"Food plan edited"');
 PERFORM private.neroxa_master_management_v1('save-plan',payload);
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_plan_products WHERE plan_id=plan AND product_id=prod AND quantity=3) THEN RAISE EXCEPTION 'Quantity lost'; END IF;
 PERFORM public.expect_denied(format('SELECT private.neroxa_master_management_v1(%L,%L::jsonb)','delete-system',jsonb_build_object('id',food)));
 PERFORM public.expect_denied(format('SELECT private.neroxa_master_management_v1(%L,%L::jsonb)','delete-product',jsonb_build_object('id',prod)));
 IF jsonb_array_length(private.neroxa_master_management_v1('snapshot','{}')->'plans')<1 THEN RAISE EXCEPTION 'Snapshot empty'; END IF;
 -- Seven operational modules are assignable only to Food; future modules remain denied.
 payload:=jsonb_set(payload,'{feature_keys}',jsonb_build_array('admin_panel','module_dashboard','module_catalog','module_orders','module_customers','module_appearance','module_delivery','module_store'));
 rec:=private.neroxa_master_management_v1('save-plan',payload);
 IF (SELECT count(*) FROM public.neroxa_plan_features WHERE plan_id=plan AND enabled AND feature_key IN ('module_dashboard','module_catalog','module_orders','module_customers','module_appearance','module_delivery','module_store'))<>7 OR NOT EXISTS(SELECT 1 FROM public.neroxa_audit_logs WHERE id=(rec->>'audit_id')::uuid AND resource_id=plan) THEN RAISE EXCEPTION 'Food modules or receipt missing'; END IF;
 PERFORM public.expect_denied(format('SELECT private.neroxa_master_management_v1(%L,%L::jsonb)','save-plan',jsonb_set(payload,'{feature_keys}',jsonb_build_array('module_gps'))));
 PERFORM public.expect_denied(format('SELECT private.neroxa_master_management_v1(%L,%L::jsonb)','save-plan',payload || jsonb_build_object('id',NULL,'slug','test-other-plan-modules','system_id',other,'product_ids','[]'::jsonb)));
 IF EXISTS(SELECT 1 FROM public.neroxa_plans WHERE slug='test-other-plan-modules') OR (SELECT count(*) FROM public.neroxa_plan_features WHERE plan_id=plan AND enabled AND feature_key LIKE 'module_%')<>7 THEN RAISE EXCEPTION 'Denied mutation changed data'; END IF;
 -- A future legacy feature already enabled on this plan must not be silently removed.
 INSERT INTO public.neroxa_plan_features(plan_id,feature_key,enabled) VALUES(plan,'module_inventory',true);
 PERFORM private.neroxa_master_management_v1('save-plan',jsonb_set(payload,'{feature_keys}',jsonb_build_array('admin_panel','module_catalog')));
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_plan_features WHERE plan_id=plan AND feature_key='module_catalog' AND enabled) OR NOT EXISTS(SELECT 1 FROM public.neroxa_plan_features WHERE plan_id=plan AND feature_key='module_inventory' AND enabled) OR EXISTS(SELECT 1 FROM public.neroxa_plan_features WHERE plan_id=plan AND feature_key='module_orders' AND enabled) THEN RAISE EXCEPTION 'Module reconciliation incorrect'; END IF;
 UPDATE public.neroxa_platform_members SET role='SUPPORT' WHERE user_id=auth.uid();
 PERFORM public.expect_denied($q$SELECT private.neroxa_master_management_v1('snapshot','{}')$q$);
END $$;
ROLLBACK;
