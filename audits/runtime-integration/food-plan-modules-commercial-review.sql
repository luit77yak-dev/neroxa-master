-- REVIEW ONLY: apply via the approved commercial change process after CI and independent review.
-- No catalog row mutation; no GRANT/REVOKE; no session or credential changes.
BEGIN;
SELECT pg_catalog.pg_advisory_xact_lock(190381,9171);
CREATE TEMP TABLE food_modules_preimage ON COMMIT DROP AS
 SELECT oid,proowner,proacl,proconfig,prosecdef,provolatile,proparallel,proleakproof
 FROM pg_catalog.pg_proc WHERE oid='private.neroxa_master_management_v1(text,jsonb)'::regprocedure;
DO $pre$
BEGIN
 IF (SELECT count(*) FROM pg_temp.food_modules_preimage)<>1 OR NOT EXISTS(
   SELECT 1 FROM pg_catalog.pg_proc
   WHERE oid='private.neroxa_master_management_v1(text,jsonb)'::regprocedure
     AND encode(sha256(convert_to(prosrc,'UTF8')),'hex')='29eb048a1f77b4f2eedee94fc1dc4f07863bcc95dd9de85172bf6b1e70f6949f'
     AND prosecdef AND proconfig=ARRAY['search_path=""']
     AND has_function_privilege('neroxa_commercial_master_runtime',oid,'EXECUTE')
     AND NOT has_function_privilege('authenticated',oid,'EXECUTE')
     AND NOT has_function_privilege('anon',oid,'EXECUTE')
 ) THEN RAISE EXCEPTION 'Unexpected management preimage or ACL; abort'; END IF;
END
$pre$;
CREATE OR REPLACE FUNCTION private.neroxa_master_management_v1(p_operation text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $fn$
DECLARE
 u uuid:=auth.uid(); s uuid; r public.neroxa_platform_role; keys text[];
 idv uuid; sid uuid; aid uuid; entity text; result jsonb;
 namev text; slugv text; descv text; activev boolean; pricev numeric; setupv numeric; maintenancev numeric;
 old_sid uuid; old_type text; refs uuid[]; fkeys text[];
 known_features constant text[]:=ARRAY['digital_presence','custom_domain','admin_panel','catalog_management','customer_management','coupons_promotions','reports_history','basic_integrations','advanced_segment_resources','automations','integrations','advanced_customization','priority_support','platform_updates','central_support','custom_project','business_defined_resources','specific_integrations','custom_architecture'];
 food_modules constant text[]:=ARRAY['module_dashboard','module_catalog','module_orders','module_customers','module_appearance','module_delivery','module_store'];
BEGIN
 IF jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR octet_length(p_input::text)>65536 THEN RAISE EXCEPTION 'Invalid payload' USING ERRCODE='22023'; END IF;
 IF u IS NULL OR auth.jwt()->>'role' IS DISTINCT FROM 'authenticated' OR auth.jwt()->>'aal' IS DISTINCT FROM 'aal2' OR coalesce(auth.jwt()->>'session_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' OR coalesce(auth.jwt()->>'exp','') !~ '^[0-9]{1,12}$' THEN RAISE EXCEPTION 'Session denied' USING ERRCODE='42501'; END IF;
 s:=(auth.jwt()->>'session_id')::uuid;
 IF (auth.jwt()->>'exp')::bigint<=extract(epoch from clock_timestamp()) OR NOT EXISTS(SELECT 1 FROM auth.sessions WHERE id=s AND user_id=u) THEN RAISE EXCEPTION 'Session denied' USING ERRCODE='42501'; END IF;
 SELECT role INTO r FROM public.neroxa_platform_members WHERE user_id=u AND active;
 IF r IS NULL OR r NOT IN ('SUPER_ADMIN','ADMIN') THEN RAISE EXCEPTION 'Management denied' USING ERRCODE='42501'; END IF;
 keys:=CASE p_operation
 WHEN 'snapshot' THEN ARRAY[]::text[]
 WHEN 'save-plan' THEN ARRAY['id','name','slug','description','system_id','price_monthly','setup_price','billing_period','commercial_model','maintenance_price','active','product_ids','feature_keys']
 WHEN 'save-product' THEN ARRAY['id','name','slug','description','system_id','price_monthly','setup_price','category','active','plan_ids']
 WHEN 'save-system' THEN ARRAY['id','name','slug','description','system_type','version','active']
 WHEN 'delete-plan' THEN ARRAY['id'] WHEN 'delete-product' THEN ARRAY['id'] WHEN 'delete-system' THEN ARRAY['id'] ELSE NULL END;
 IF keys IS NULL OR NOT p_input ?& keys OR p_input-keys<>'{}'::jsonb THEN RAISE EXCEPTION 'Fields denied' USING ERRCODE='22023'; END IF;
 IF p_operation='snapshot' THEN
  SELECT jsonb_build_object(
   'plans',(SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT id,name,slug,description,system_id,price_monthly,setup_price,billing_period,commercial_model,maintenance_price,active FROM public.neroxa_plans ORDER BY name,slug LIMIT 1001)x),
   'products',(SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT id,name,slug,description,category,system_id,price_monthly,setup_price,active,created_at,updated_at FROM public.neroxa_products ORDER BY name,slug LIMIT 1001)x),
   'systems',(SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT id,name,slug,system_type,description,version,active,created_at,updated_at FROM public.neroxa_systems ORDER BY name,slug LIMIT 1001)x),
   'links',(SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT id,plan_id,product_id,included,quantity,created_at FROM public.neroxa_plan_products ORDER BY id LIMIT 1001)x),
   'features',(SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT id,plan_id,feature_key,enabled,limit_value FROM public.neroxa_plan_features ORDER BY id LIMIT 1001)x)
  ) INTO result;
  IF EXISTS(SELECT 1 FROM jsonb_each(result) e WHERE jsonb_array_length(e.value)>1000) THEN RAISE EXCEPTION 'Pagination required' USING ERRCODE='54000'; END IF;
  RETURN result;
 END IF;
 -- Serialize catalog mutations through this fixed boundary.
 PERFORM pg_advisory_xact_lock(190381,9171);
 IF jsonb_typeof(p_input->'id') NOT IN ('null','string') THEN RAISE EXCEPTION 'Invalid id' USING ERRCODE='22023'; END IF;
 idv:=(p_input->>'id')::uuid;
 entity:=upper(split_part(p_operation,'-',2));
 IF p_operation LIKE 'delete-%' THEN
  IF idv IS NULL THEN RAISE EXCEPTION 'Missing id' USING ERRCODE='22023'; END IF;
  IF entity='PLAN' THEN DELETE FROM public.neroxa_plans WHERE id=idv;
  ELSIF entity='PRODUCT' THEN
   IF EXISTS(SELECT 1 FROM public.neroxa_plan_products WHERE product_id=idv) THEN RAISE EXCEPTION 'Linked product; deactivate instead' USING ERRCODE='22023'; END IF;
   DELETE FROM public.neroxa_products WHERE id=idv;
  ELSE
   IF EXISTS(SELECT 1 FROM public.neroxa_plans WHERE system_id=idv) OR EXISTS(SELECT 1 FROM public.neroxa_products WHERE system_id=idv) THEN RAISE EXCEPTION 'Linked system; deactivate instead' USING ERRCODE='22023'; END IF;
   DELETE FROM public.neroxa_systems WHERE id=idv;
  END IF;
  IF NOT FOUND THEN RAISE EXCEPTION 'Missing resource' USING ERRCODE='22023'; END IF;
 ELSE
  IF jsonb_typeof(p_input->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(p_input->'slug') IS DISTINCT FROM 'string' OR jsonb_typeof(p_input->'active') IS DISTINCT FROM 'boolean' OR jsonb_typeof(p_input->'description') NOT IN ('null','string') THEN RAISE EXCEPTION 'Invalid fields' USING ERRCODE='22023'; END IF;
  namev:=btrim(p_input->>'name');slugv:=p_input->>'slug';descv:=p_input->>'description';activev:=(p_input->>'active')::boolean;
  IF length(namev) NOT BETWEEN 1 AND 300 OR slugv !~ '^[a-z0-9]+(-[a-z0-9]+)*$' OR length(slugv)>100 OR length(descv)>4000 THEN RAISE EXCEPTION 'Invalid catalog fields' USING ERRCODE='22023'; END IF;
  IF entity='SYSTEM' THEN
   IF jsonb_typeof(p_input->'system_type') IS DISTINCT FROM 'string' OR p_input->>'system_type' NOT IN ('DELIVERY','FOOD','CLINIC','BEAUTY','BARBER','FITNESS','CUSTOM') OR jsonb_typeof(p_input->'version') IS DISTINCT FROM 'string' OR length(btrim(p_input->>'version')) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid system' USING ERRCODE='22023'; END IF;
   IF idv IS NULL THEN
    INSERT INTO public.neroxa_systems(name,slug,description,system_type,version,active) VALUES(namev,slugv,descv,p_input->>'system_type',p_input->>'version',activev) RETURNING id INTO idv;
   ELSE
    SELECT system_type INTO old_type FROM public.neroxa_systems WHERE id=idv FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Missing system' USING ERRCODE='22023'; END IF;
    IF old_type IS DISTINCT FROM p_input->>'system_type' AND (EXISTS(SELECT 1 FROM public.neroxa_plans WHERE system_id=idv) OR EXISTS(SELECT 1 FROM public.neroxa_products WHERE system_id=idv) OR EXISTS(SELECT 1 FROM public.neroxa_system_instances WHERE system_id=idv)) THEN RAISE EXCEPTION 'System type immutable while linked' USING ERRCODE='22023'; END IF;
    UPDATE public.neroxa_systems SET name=namev,slug=slugv,description=descv,system_type=p_input->>'system_type',version=p_input->>'version',active=activev,updated_at=now() WHERE id=idv;
   END IF;
  ELSE
   IF jsonb_typeof(p_input->'system_id') NOT IN ('null','string') OR jsonb_typeof(p_input->'price_monthly') IS DISTINCT FROM 'number' OR jsonb_typeof(p_input->'setup_price') IS DISTINCT FROM 'number' THEN RAISE EXCEPTION 'Invalid pricing' USING ERRCODE='22023'; END IF;
   sid:=(p_input->>'system_id')::uuid;pricev:=(p_input->>'price_monthly')::numeric;setupv:=(p_input->>'setup_price')::numeric;
   IF pricev NOT BETWEEN 0 AND 9999999999.99 OR setupv NOT BETWEEN 0 AND 9999999999.99 OR pricev<>round(pricev,2) OR setupv<>round(setupv,2) OR (sid IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.neroxa_systems WHERE id=sid AND active)) THEN RAISE EXCEPTION 'Invalid price or system' USING ERRCODE='22023'; END IF;
   IF entity='PLAN' THEN
    IF jsonb_typeof(p_input->'commercial_model') IS DISTINCT FROM 'string' OR jsonb_typeof(p_input->'billing_period') IS DISTINCT FROM 'string' OR jsonb_typeof(p_input->'maintenance_price') NOT IN ('null','number') OR NOT ((p_input->>'commercial_model'='SUBSCRIPTION' AND p_input->>'billing_period' IN ('MONTHLY','YEARLY') AND p_input->>'maintenance_price' IS NULL) OR (p_input->>'commercial_model'='PERMANENT' AND p_input->>'billing_period'='ONE_TIME' AND p_input->>'maintenance_price' IS NOT NULL)) THEN RAISE EXCEPTION 'Invalid billing model' USING ERRCODE='22023'; END IF;
    maintenancev:=(p_input->>'maintenance_price')::numeric;
    IF maintenancev IS NOT NULL AND (maintenancev NOT BETWEEN 0 AND 9999999999.99 OR maintenancev<>round(maintenancev,2)) THEN RAISE EXCEPTION 'Invalid maintenance' USING ERRCODE='22023'; END IF;
    IF jsonb_typeof(p_input->'product_ids') IS DISTINCT FROM 'array' OR jsonb_typeof(p_input->'feature_keys') IS DISTINCT FROM 'array' OR jsonb_array_length(p_input->'product_ids')>100 OR jsonb_array_length(p_input->'feature_keys')>100 THEN RAISE EXCEPTION 'Invalid relations' USING ERRCODE='22023'; END IF;
    SELECT coalesce(array_agg(x::uuid),ARRAY[]::uuid[]) INTO refs FROM jsonb_array_elements_text(p_input->'product_ids') x;
    SELECT coalesce(array_agg(x),ARRAY[]::text[]) INTO fkeys FROM jsonb_array_elements_text(p_input->'feature_keys') x;
    IF array_position(refs,NULL) IS NOT NULL OR array_position(fkeys,NULL) IS NOT NULL OR cardinality(refs)<>(SELECT count(DISTINCT x) FROM unnest(refs)x) OR cardinality(fkeys)<>(SELECT count(DISTINCT x) FROM unnest(fkeys)x) THEN RAISE EXCEPTION 'Invalid relation values' USING ERRCODE='22023'; END IF;
    IF EXISTS(SELECT 1 FROM unnest(refs) x LEFT JOIN public.neroxa_products p ON p.id=x WHERE p.id IS NULL OR (sid IS NOT NULL AND p.system_id IS NOT NULL AND p.system_id<>sid) OR ((NOT p.active OR NOT activev) AND NOT EXISTS(SELECT 1 FROM public.neroxa_plan_products l WHERE l.plan_id=idv AND l.product_id=x AND l.included))) THEN RAISE EXCEPTION 'Product incompatible' USING ERRCODE='22023'; END IF;
    IF EXISTS(SELECT 1 FROM unnest(fkeys) x WHERE NOT (x=ANY(known_features) OR (x=ANY(food_modules) AND EXISTS(SELECT 1 FROM public.neroxa_systems y WHERE y.id=sid AND y.active AND y.system_type='FOOD'))) AND NOT EXISTS(SELECT 1 FROM public.neroxa_plan_features f WHERE f.plan_id=idv AND f.feature_key=x AND f.enabled)) THEN RAISE EXCEPTION 'Feature unknown' USING ERRCODE='22023'; END IF;
    IF idv IS NULL THEN
     INSERT INTO public.neroxa_plans(name,slug,description,system_id,price_monthly,setup_price,billing_period,commercial_model,maintenance_price,active) VALUES(namev,slugv,descv,sid,pricev,setupv,(p_input->>'billing_period')::public.neroxa_billing_period,p_input->>'commercial_model',maintenancev,activev) RETURNING id INTO idv;
    ELSE
     SELECT system_id INTO old_sid FROM public.neroxa_plans WHERE id=idv FOR UPDATE;
     IF NOT FOUND THEN RAISE EXCEPTION 'Missing plan' USING ERRCODE='22023'; END IF;
     IF old_sid IS DISTINCT FROM sid AND (EXISTS(SELECT 1 FROM public.neroxa_proposals WHERE plan_id=idv) OR EXISTS(SELECT 1 FROM public.neroxa_contracts WHERE plan_id=idv) OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE plan_id=idv) OR EXISTS(SELECT 1 FROM public.neroxa_system_instances WHERE plan_id=idv)) THEN RAISE EXCEPTION 'Contracted plan system immutable' USING ERRCODE='22023'; END IF;
     UPDATE public.neroxa_plans SET name=namev,slug=slugv,description=descv,system_id=sid,price_monthly=pricev,setup_price=setupv,billing_period=(p_input->>'billing_period')::public.neroxa_billing_period,commercial_model=p_input->>'commercial_model',maintenance_price=maintenancev,active=activev,updated_at=now() WHERE id=idv;
    END IF;
    DELETE FROM public.neroxa_plan_products WHERE plan_id=idv AND included AND NOT(product_id=ANY(refs));
    INSERT INTO public.neroxa_plan_products(plan_id,product_id,included) SELECT idv,x,true FROM unnest(refs)x ON CONFLICT(plan_id,product_id) DO UPDATE SET included=true;
    DELETE FROM public.neroxa_plan_features WHERE plan_id=idv AND enabled AND (feature_key=ANY(known_features) OR (feature_key=ANY(food_modules) AND EXISTS(SELECT 1 FROM public.neroxa_systems y WHERE y.id=sid AND y.active AND y.system_type='FOOD'))) AND NOT(feature_key=ANY(fkeys));
    INSERT INTO public.neroxa_plan_features(plan_id,feature_key,enabled) SELECT idv,x,true FROM unnest(fkeys)x ON CONFLICT(plan_id,feature_key) DO UPDATE SET enabled=true;
   ELSE
    IF jsonb_typeof(p_input->'category') IS DISTINCT FROM 'string' OR length(btrim(p_input->>'category')) NOT BETWEEN 1 AND 100 OR jsonb_typeof(p_input->'plan_ids') IS DISTINCT FROM 'array' OR jsonb_array_length(p_input->'plan_ids')>100 THEN RAISE EXCEPTION 'Invalid product' USING ERRCODE='22023'; END IF;
    SELECT coalesce(array_agg(x::uuid),ARRAY[]::uuid[]) INTO refs FROM jsonb_array_elements_text(p_input->'plan_ids') x;
    IF array_position(refs,NULL) IS NOT NULL OR cardinality(refs)<>(SELECT count(DISTINCT x) FROM unnest(refs)x) THEN RAISE EXCEPTION 'Invalid plan links' USING ERRCODE='22023'; END IF;
    IF EXISTS(SELECT 1 FROM unnest(refs)x LEFT JOIN public.neroxa_plans p ON p.id=x WHERE p.id IS NULL OR (sid IS NOT NULL AND p.system_id IS NOT NULL AND p.system_id<>sid) OR ((NOT p.active OR NOT activev) AND NOT EXISTS(SELECT 1 FROM public.neroxa_plan_products l WHERE l.product_id=idv AND l.plan_id=x AND l.included))) THEN RAISE EXCEPTION 'Plan incompatible' USING ERRCODE='22023'; END IF;
    IF idv IS NULL THEN
     INSERT INTO public.neroxa_products(name,slug,description,system_id,price_monthly,setup_price,category,active) VALUES(namev,slugv,descv,sid,pricev,setupv,p_input->>'category',activev) RETURNING id INTO idv;
    ELSE
     UPDATE public.neroxa_products SET name=namev,slug=slugv,description=descv,system_id=sid,price_monthly=pricev,setup_price=setupv,category=p_input->>'category',active=activev,updated_at=now() WHERE id=idv;
     IF NOT FOUND THEN RAISE EXCEPTION 'Missing product' USING ERRCODE='22023'; END IF;
    END IF;
    DELETE FROM public.neroxa_plan_products WHERE product_id=idv AND included AND NOT(plan_id=ANY(refs));
    INSERT INTO public.neroxa_plan_products(plan_id,product_id,included) SELECT x,idv,true FROM unnest(refs)x ON CONFLICT(plan_id,product_id) DO UPDATE SET included=true;
   END IF;
  END IF;
 END IF;
 INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details) VALUES(u,NULL,upper(replace(p_operation,'-','_')),entity,idv,jsonb_build_object('channel','MASTER_PRIVATE')) RETURNING id INTO aid;
 IF idv IS NULL OR aid IS NULL THEN RAISE EXCEPTION 'Missing receipt'; END IF;
 RETURN jsonb_build_object('id',idv,'audit_id',aid,'committed',true);
END
$fn$;
DO $post$
BEGIN
 IF NOT EXISTS(
   SELECT 1 FROM pg_catalog.pg_proc p JOIN pg_temp.food_modules_preimage b USING(oid)
   WHERE p.proowner=b.proowner AND p.proacl IS NOT DISTINCT FROM b.proacl
     AND p.proconfig IS NOT DISTINCT FROM b.proconfig AND p.prosecdef=b.prosecdef
     AND p.provolatile=b.provolatile AND p.proparallel=b.proparallel AND p.proleakproof=b.proleakproof
     AND position('food_modules constant text[]' IN p.prosrc)>0
 ) THEN RAISE EXCEPTION 'Management metadata or ACL changed; abort'; END IF;
END
$post$;
COMMIT;
