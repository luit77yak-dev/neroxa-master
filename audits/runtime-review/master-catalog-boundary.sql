-- REVIEW CANDIDATE ONLY. Do not execute against commercial database.
-- Dedicated private interface, deliberately no runtime role creation/grant.
BEGIN;
CREATE FUNCTION private.neroxa_master_catalog_v1(p_operation text, p_input jsonb)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO ''
AS $fn$
DECLARE
  v_user uuid := auth.uid();
  v_session uuid;
  v_role public.neroxa_platform_role;
  v_instance uuid;
  v_org uuid;
  v_id uuid;
  v_category uuid;
  v_fields jsonb;
  v_metadata jsonb;
  v_price numeric;
  v_audit uuid;
  v_action text;
  v_resource text;
  v_theme text;
  v_rows jsonb;
  v_group uuid;
  v_addon uuid;
  v_product uuid;
  v_entry jsonb;
  v_seen uuid[] := ARRAY[]::uuid[];
  v_products uuid[] := ARRAY[]::uuid[];
  v_min int;
  v_max int;
  v_required boolean;
  v_active boolean;
  v_choices int;
BEGIN
  IF jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR octet_length(p_input::text)>65536
     OR p_operation IS NULL OR p_operation NOT IN
       ('access','instances','read','theme','save-category','delete-category','save-product','delete-product','save-group') THEN
    RAISE EXCEPTION 'Catalog request denied' USING ERRCODE='22023';
  END IF;
  IF v_user IS NULL OR auth.jwt()->>'role' IS DISTINCT FROM 'authenticated'
     OR auth.jwt()->>'aal' IS DISTINCT FROM 'aal2'
     OR coalesce(auth.jwt()->>'session_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
     OR coalesce(auth.jwt()->>'exp','') !~ '^[0-9]{1,12}$' THEN
    RAISE EXCEPTION 'Catalog session denied' USING ERRCODE='42501';
  END IF;
  v_session := (auth.jwt()->>'session_id')::uuid;
  IF (auth.jwt()->>'exp')::bigint <= extract(epoch FROM clock_timestamp())
     OR NOT EXISTS (SELECT 1 FROM auth.sessions s WHERE s.id=v_session AND s.user_id=v_user) THEN
    RAISE EXCEPTION 'Catalog session denied' USING ERRCODE='42501';
  END IF;
  SELECT m.role INTO v_role FROM public.neroxa_platform_members m WHERE m.user_id=v_user AND m.active;
  IF v_role IS NULL THEN
    RAISE EXCEPTION 'Catalog platform access denied' USING ERRCODE='42501';
  END IF;
  IF p_operation='access' THEN
    IF p_input<>'{}'::jsonb THEN RAISE EXCEPTION 'Unexpected fields' USING ERRCODE='22023'; END IF;
    RETURN jsonb_build_object('active',true,'role',v_role);
  END IF;
  IF p_operation='instances' THEN
    IF p_input<>'{}'::jsonb THEN RAISE EXCEPTION 'Unexpected fields' USING ERRCODE='22023'; END IF;
    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.name,x.id),'[]'::jsonb) INTO v_rows
    FROM (SELECT i.id,i.name,i.slug,i.status,i.organization_id FROM public.neroxa_system_instances i
      WHERE i.status<>'ARCHIVED'
      AND neroxa_private.has_delivery_instance_role(i.id)
      ORDER BY i.name,i.id LIMIT 1001) x;
    IF jsonb_array_length(v_rows)>1000 THEN RAISE EXCEPTION 'Catalog pagination required' USING ERRCODE='54000'; END IF;
    RETURN jsonb_build_object('instances',v_rows);
  END IF;
  v_instance := nullif(p_input->>'instance_id','')::uuid;
  IF v_instance IS NULL OR NOT coalesce(neroxa_private.has_delivery_instance_role(v_instance),false) THEN
    RAISE EXCEPTION 'Catalog instance denied' USING ERRCODE='42501';
  END IF;
  SELECT i.organization_id INTO v_org FROM public.neroxa_system_instances i
    WHERE i.id=v_instance AND i.status<>'ARCHIVED';
  IF v_org IS NULL THEN RAISE EXCEPTION 'Catalog instance denied' USING ERRCODE='42501'; END IF;
  IF p_operation='read' THEN
    IF p_input - 'instance_id' <> '{}'::jsonb THEN RAISE EXCEPTION 'Unexpected fields' USING ERRCODE='22023'; END IF;
    RETURN jsonb_build_object(
      'instance_id',v_instance,
      'categories',(SELECT coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.sort_order,c.name,c.id),'[]'::jsonb)
        FROM public.neroxa_storefront_categories c WHERE c.instance_id=v_instance),
      'products',(SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.sort_order,p.name,p.id),'[]'::jsonb)
        FROM public.neroxa_storefront_products p WHERE p.instance_id=v_instance),
      'storefront_theme',(SELECT s.storefront_theme FROM public.neroxa_storefront_settings s
        WHERE s.instance_id=v_instance AND s.organization_id=v_org),
      'addon_groups',(SELECT coalesce(jsonb_agg(to_jsonb(g) ORDER BY g.sort_order,g.name,g.id),'[]'::jsonb)
        FROM public.neroxa_storefront_addon_groups g WHERE g.instance_id=v_instance),
      'addons',(SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.sort_order,a.name,a.id),'[]'::jsonb)
        FROM public.neroxa_storefront_addons a JOIN public.neroxa_storefront_addon_groups g ON g.id=a.group_id
        WHERE g.instance_id=v_instance),
      'product_addon_groups',(SELECT coalesce(jsonb_agg(to_jsonb(l) ORDER BY l.product_id,l.sort_order,l.group_id),'[]'::jsonb)
        FROM public.neroxa_storefront_product_addon_groups l
        JOIN public.neroxa_storefront_products p ON p.id=l.product_id
        JOIN public.neroxa_storefront_addon_groups g ON g.id=l.group_id
        WHERE p.instance_id=v_instance AND g.instance_id=v_instance));
  END IF;
  IF v_role NOT IN ('SUPER_ADMIN','ADMIN') OR NOT coalesce(
     neroxa_private.has_delivery_instance_role(v_instance,ARRAY['OWNER','ADMIN','MANAGER']::public.neroxa_organization_role[]),false) THEN
    RAISE EXCEPTION 'Catalog management denied' USING ERRCODE='42501';
  END IF;
  -- Serialize catalog writers within each store; never let client choose org or target instance.
  PERFORM pg_advisory_xact_lock(hashtext('master-catalog-v1:'||v_instance::text));
  IF NOT coalesce(neroxa_private.has_delivery_instance_role(v_instance,ARRAY['OWNER','ADMIN','MANAGER']::public.neroxa_organization_role[]),false)
     OR NOT EXISTS (SELECT 1 FROM public.neroxa_system_instances i WHERE i.id=v_instance AND i.organization_id=v_org AND i.status<>'ARCHIVED') THEN
    RAISE EXCEPTION 'Catalog management denied' USING ERRCODE='42501';
  END IF;
  v_id := nullif(p_input->>'id','')::uuid;
  IF p_operation='theme' THEN
    IF p_input - ARRAY['instance_id','storefront_theme'] <> '{}'::jsonb THEN RAISE EXCEPTION 'Unexpected fields' USING ERRCODE='22023'; END IF;
    v_theme:=p_input->>'storefront_theme';
    IF v_theme IS NULL OR v_theme NOT IN ('neroxa-classic','neroxa-horizontal','neroxa-accordion','burger-club') THEN
      RAISE EXCEPTION 'Invalid theme' USING ERRCODE='22023';
    END IF;
    INSERT INTO public.neroxa_storefront_settings(instance_id,organization_id,storefront_theme)
      VALUES(v_instance,v_org,v_theme)
      ON CONFLICT(instance_id) DO UPDATE SET storefront_theme=excluded.storefront_theme,updated_at=clock_timestamp()
      WHERE neroxa_storefront_settings.organization_id=v_org;
    IF NOT FOUND THEN RAISE EXCEPTION 'Settings scope mismatch' USING ERRCODE='42501'; END IF;
    v_id:=v_instance;v_action:='UPDATE';v_resource:='STOREFRONT_SETTINGS';
  ELSIF p_operation='save-group' THEN
    IF p_input - ARRAY['instance_id','id','fields'] <> '{}'::jsonb THEN
      RAISE EXCEPTION 'Unexpected group request fields' USING ERRCODE='22023';
    END IF;
    v_fields:=p_input->'fields';
    IF jsonb_typeof(v_fields) IS DISTINCT FROM 'object'
       OR v_fields - ARRAY['name','required','min_selections','max_selections','active','sort_order','addons','product_ids'] <> '{}'::jsonb
       OR jsonb_typeof(v_fields->'name') IS DISTINCT FROM 'string'
       OR length(trim(v_fields->>'name')) NOT BETWEEN 1 AND 200
       OR jsonb_typeof(v_fields->'required') IS DISTINCT FROM 'boolean'
       OR jsonb_typeof(v_fields->'active') IS DISTINCT FROM 'boolean'
       OR jsonb_typeof(v_fields->'min_selections') IS DISTINCT FROM 'number'
       OR jsonb_typeof(v_fields->'max_selections') IS DISTINCT FROM 'number'
       OR coalesce(v_fields->>'min_selections','') !~ '^[0-9]{1,2}
    IF p_input - ARRAY['instance_id','id','fields'] <> '{}'::jsonb THEN RAISE EXCEPTION 'Unexpected fields' USING ERRCODE='22023'; END IF;
    v_fields:=p_input->'fields';
    IF jsonb_typeof(v_fields) IS DISTINCT FROM 'object' OR v_fields->>'instance_id' IS DISTINCT FROM v_instance::text
       OR jsonb_typeof(v_fields->'name') IS DISTINCT FROM 'string'
       OR length(trim(v_fields->>'name')) NOT BETWEEN 1 AND 200
       OR coalesce(v_fields->>'slug','') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
       OR length(v_fields->>'slug')>200
       OR jsonb_typeof(v_fields->'active') IS DISTINCT FROM 'boolean'
       OR coalesce(v_fields->>'sort_order','') !~ '^[0-9]{1,7}$' THEN
      RAISE EXCEPTION 'Invalid catalog fields' USING ERRCODE='22023';
    END IF;
    v_action:=CASE WHEN v_id IS NULL THEN 'CREATE' ELSE 'UPDATE' END;
    IF p_operation='save-category' THEN
      IF v_fields - ARRAY['instance_id','name','slug','description','image_url','sort_order','active','updated_at'] <> '{}'::jsonb THEN
        RAISE EXCEPTION 'Unexpected category fields' USING ERRCODE='22023'; END IF;
      v_resource:='STOREFRONT_CATEGORY';
      IF v_id IS NULL THEN
        INSERT INTO public.neroxa_storefront_categories(instance_id,name,slug,description,image_url,sort_order,active)
        VALUES(v_instance,trim(v_fields->>'name'),v_fields->>'slug',v_fields->>'description',v_fields->>'image_url',
          (v_fields->>'sort_order')::int,(v_fields->>'active')::boolean) RETURNING id INTO v_id;
      ELSE
        UPDATE public.neroxa_storefront_categories c SET name=trim(v_fields->>'name'),slug=v_fields->>'slug',
          description=v_fields->>'description',image_url=v_fields->>'image_url',sort_order=(v_fields->>'sort_order')::int,
          active=(v_fields->>'active')::boolean,updated_at=clock_timestamp()
          WHERE c.id=v_id AND c.instance_id=v_instance;
        IF NOT FOUND THEN RAISE EXCEPTION 'Catalog row denied' USING ERRCODE='42501'; END IF;
      END IF;
    ELSE
      IF v_fields - ARRAY['instance_id','category_id','name','slug','description','image_url','price','active','sort_order','metadata_patch','updated_at'] <> '{}'::jsonb THEN
        RAISE EXCEPTION 'Unexpected product fields' USING ERRCODE='22023'; END IF;
      v_category:=nullif(v_fields->>'category_id','')::uuid;
      IF v_category IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.neroxa_storefront_categories c
        WHERE c.id=v_category AND c.instance_id=v_instance) THEN
        RAISE EXCEPTION 'Category scope denied' USING ERRCODE='42501'; END IF;
      IF jsonb_typeof(v_fields->'price') IS DISTINCT FROM 'number' THEN RAISE EXCEPTION 'Invalid price' USING ERRCODE='22023'; END IF;
      v_price:=(v_fields->>'price')::numeric;
      IF v_price<0 OR v_price>99999999.99 OR v_price<>round(v_price,2) THEN RAISE EXCEPTION 'Invalid price' USING ERRCODE='22023'; END IF;
      v_metadata:=v_fields->'metadata_patch';
      IF jsonb_typeof(v_metadata) IS DISTINCT FROM 'object'
        OR v_metadata - ARRAY['kind','featured','available','allow_half'] <> '{}'::jsonb
        OR coalesce(v_metadata->>'kind','') NOT IN ('SIMPLE','PIZZA','BURGER','SIDE','DRINK','COMBO')
        OR jsonb_typeof(v_metadata->'featured') IS DISTINCT FROM 'boolean'
        OR jsonb_typeof(v_metadata->'available') IS DISTINCT FROM 'boolean'
        OR jsonb_typeof(v_metadata->'allow_half') IS DISTINCT FROM 'boolean'
        OR (v_metadata->>'kind'<>'PIZZA' AND (v_metadata->>'allow_half')::boolean) THEN
        RAISE EXCEPTION 'Invalid metadata patch' USING ERRCODE='22023'; END IF;
      v_resource:='STOREFRONT_PRODUCT';
      IF v_id IS NULL THEN
        INSERT INTO public.neroxa_storefront_products(instance_id,category_id,name,slug,description,image_url,price,sort_order,active,metadata)
        VALUES(v_instance,v_category,trim(v_fields->>'name'),v_fields->>'slug',v_fields->>'description',v_fields->>'image_url',
          v_price,(v_fields->>'sort_order')::int,(v_fields->>'active')::boolean,v_metadata) RETURNING id INTO v_id;
      ELSE
        UPDATE public.neroxa_storefront_products p SET category_id=v_category,name=trim(v_fields->>'name'),slug=v_fields->>'slug',
          description=v_fields->>'description',image_url=v_fields->>'image_url',price=v_price,sort_order=(v_fields->>'sort_order')::int,
          active=(v_fields->>'active')::boolean,metadata=p.metadata||v_metadata,updated_at=clock_timestamp()
          WHERE p.id=v_id AND p.instance_id=v_instance;
        IF NOT FOUND THEN RAISE EXCEPTION 'Catalog row denied' USING ERRCODE='42501'; END IF;
      END IF;
    END IF;
  ELSE
    IF v_id IS NULL OR p_input - ARRAY['instance_id','id'] <> '{}'::jsonb THEN RAISE EXCEPTION 'Invalid delete' USING ERRCODE='22023'; END IF;
    v_action:='DELETE';
    IF p_operation='delete-category' THEN
      v_resource:='STOREFRONT_CATEGORY';
      -- Refuse preexisting corrupt cross-instance references before FK SET NULL.
      IF EXISTS(SELECT 1 FROM public.neroxa_storefront_products p WHERE p.category_id=v_id AND p.instance_id<>v_instance) THEN
        RAISE EXCEPTION 'Category reference scope mismatch' USING ERRCODE='42501'; END IF;
      DELETE FROM public.neroxa_storefront_categories c WHERE c.id=v_id AND c.instance_id=v_instance;
    ELSE
      v_resource:='STOREFRONT_PRODUCT';
      IF EXISTS(SELECT 1 FROM public.neroxa_storefront_product_addon_groups l JOIN public.neroxa_storefront_addon_groups g ON g.id=l.group_id
        WHERE l.product_id=v_id AND g.instance_id<>v_instance) THEN
        RAISE EXCEPTION 'Product link scope mismatch' USING ERRCODE='42501'; END IF;
      DELETE FROM public.neroxa_storefront_products p WHERE p.id=v_id AND p.instance_id=v_instance;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Catalog row denied' USING ERRCODE='42501'; END IF;
  END IF;
  v_audit:=public.record_neroxa_audit(v_action,v_resource,v_id,v_org,jsonb_build_object('instance_id',v_instance,'operation',p_operation));
  IF v_audit IS NULL THEN RAISE EXCEPTION 'Audit required' USING ERRCODE='55000'; END IF;
  RETURN jsonb_build_object('instance_id',v_instance,'id',v_id,'audit_id',v_audit,'committed',true);
END
$fn$;
REVOKE ALL ON FUNCTION private.neroxa_master_catalog_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime;
-- No grants until independent review; not a migration, not admitted.
COMMIT;

       OR coalesce(v_fields->>'max_selections','') !~ '^[0-9]{1,2}
    IF p_input - ARRAY['instance_id','id','fields'] <> '{}'::jsonb THEN RAISE EXCEPTION 'Unexpected fields' USING ERRCODE='22023'; END IF;
    v_fields:=p_input->'fields';
    IF jsonb_typeof(v_fields) IS DISTINCT FROM 'object' OR v_fields->>'instance_id' IS DISTINCT FROM v_instance::text
       OR jsonb_typeof(v_fields->'name') IS DISTINCT FROM 'string'
       OR length(trim(v_fields->>'name')) NOT BETWEEN 1 AND 200
       OR coalesce(v_fields->>'slug','') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
       OR length(v_fields->>'slug')>200
       OR jsonb_typeof(v_fields->'active') IS DISTINCT FROM 'boolean'
       OR coalesce(v_fields->>'sort_order','') !~ '^[0-9]{1,7}$' THEN
      RAISE EXCEPTION 'Invalid catalog fields' USING ERRCODE='22023';
    END IF;
    v_action:=CASE WHEN v_id IS NULL THEN 'CREATE' ELSE 'UPDATE' END;
    IF p_operation='save-category' THEN
      IF v_fields - ARRAY['instance_id','name','slug','description','image_url','sort_order','active','updated_at'] <> '{}'::jsonb THEN
        RAISE EXCEPTION 'Unexpected category fields' USING ERRCODE='22023'; END IF;
      v_resource:='STOREFRONT_CATEGORY';
      IF v_id IS NULL THEN
        INSERT INTO public.neroxa_storefront_categories(instance_id,name,slug,description,image_url,sort_order,active)
        VALUES(v_instance,trim(v_fields->>'name'),v_fields->>'slug',v_fields->>'description',v_fields->>'image_url',
          (v_fields->>'sort_order')::int,(v_fields->>'active')::boolean) RETURNING id INTO v_id;
      ELSE
        UPDATE public.neroxa_storefront_categories c SET name=trim(v_fields->>'name'),slug=v_fields->>'slug',
          description=v_fields->>'description',image_url=v_fields->>'image_url',sort_order=(v_fields->>'sort_order')::int,
          active=(v_fields->>'active')::boolean,updated_at=clock_timestamp()
          WHERE c.id=v_id AND c.instance_id=v_instance;
        IF NOT FOUND THEN RAISE EXCEPTION 'Catalog row denied' USING ERRCODE='42501'; END IF;
      END IF;
    ELSE
      IF v_fields - ARRAY['instance_id','category_id','name','slug','description','image_url','price','active','sort_order','metadata_patch','updated_at'] <> '{}'::jsonb THEN
        RAISE EXCEPTION 'Unexpected product fields' USING ERRCODE='22023'; END IF;
      v_category:=nullif(v_fields->>'category_id','')::uuid;
      IF v_category IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.neroxa_storefront_categories c
        WHERE c.id=v_category AND c.instance_id=v_instance) THEN
        RAISE EXCEPTION 'Category scope denied' USING ERRCODE='42501'; END IF;
      IF jsonb_typeof(v_fields->'price') IS DISTINCT FROM 'number' THEN RAISE EXCEPTION 'Invalid price' USING ERRCODE='22023'; END IF;
      v_price:=(v_fields->>'price')::numeric;
      IF v_price<0 OR v_price>99999999.99 OR v_price<>round(v_price,2) THEN RAISE EXCEPTION 'Invalid price' USING ERRCODE='22023'; END IF;
      v_metadata:=v_fields->'metadata_patch';
      IF jsonb_typeof(v_metadata) IS DISTINCT FROM 'object'
        OR v_metadata - ARRAY['kind','featured','available','allow_half'] <> '{}'::jsonb
        OR coalesce(v_metadata->>'kind','') NOT IN ('SIMPLE','PIZZA','BURGER','SIDE','DRINK','COMBO')
        OR jsonb_typeof(v_metadata->'featured') IS DISTINCT FROM 'boolean'
        OR jsonb_typeof(v_metadata->'available') IS DISTINCT FROM 'boolean'
        OR jsonb_typeof(v_metadata->'allow_half') IS DISTINCT FROM 'boolean'
        OR (v_metadata->>'kind'<>'PIZZA' AND (v_metadata->>'allow_half')::boolean) THEN
        RAISE EXCEPTION 'Invalid metadata patch' USING ERRCODE='22023'; END IF;
      v_resource:='STOREFRONT_PRODUCT';
      IF v_id IS NULL THEN
        INSERT INTO public.neroxa_storefront_products(instance_id,category_id,name,slug,description,image_url,price,sort_order,active,metadata)
        VALUES(v_instance,v_category,trim(v_fields->>'name'),v_fields->>'slug',v_fields->>'description',v_fields->>'image_url',
          v_price,(v_fields->>'sort_order')::int,(v_fields->>'active')::boolean,v_metadata) RETURNING id INTO v_id;
      ELSE
        UPDATE public.neroxa_storefront_products p SET category_id=v_category,name=trim(v_fields->>'name'),slug=v_fields->>'slug',
          description=v_fields->>'description',image_url=v_fields->>'image_url',price=v_price,sort_order=(v_fields->>'sort_order')::int,
          active=(v_fields->>'active')::boolean,metadata=p.metadata||v_metadata,updated_at=clock_timestamp()
          WHERE p.id=v_id AND p.instance_id=v_instance;
        IF NOT FOUND THEN RAISE EXCEPTION 'Catalog row denied' USING ERRCODE='42501'; END IF;
      END IF;
    END IF;
  ELSE
    IF v_id IS NULL OR p_input - ARRAY['instance_id','id'] <> '{}'::jsonb THEN RAISE EXCEPTION 'Invalid delete' USING ERRCODE='22023'; END IF;
    v_action:='DELETE';
    IF p_operation='delete-category' THEN
      v_resource:='STOREFRONT_CATEGORY';
      -- Refuse preexisting corrupt cross-instance references before FK SET NULL.
      IF EXISTS(SELECT 1 FROM public.neroxa_storefront_products p WHERE p.category_id=v_id AND p.instance_id<>v_instance) THEN
        RAISE EXCEPTION 'Category reference scope mismatch' USING ERRCODE='42501'; END IF;
      DELETE FROM public.neroxa_storefront_categories c WHERE c.id=v_id AND c.instance_id=v_instance;
    ELSE
      v_resource:='STOREFRONT_PRODUCT';
      IF EXISTS(SELECT 1 FROM public.neroxa_storefront_product_addon_groups l JOIN public.neroxa_storefront_addon_groups g ON g.id=l.group_id
        WHERE l.product_id=v_id AND g.instance_id<>v_instance) THEN
        RAISE EXCEPTION 'Product link scope mismatch' USING ERRCODE='42501'; END IF;
      DELETE FROM public.neroxa_storefront_products p WHERE p.id=v_id AND p.instance_id=v_instance;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Catalog row denied' USING ERRCODE='42501'; END IF;
  END IF;
  v_audit:=public.record_neroxa_audit(v_action,v_resource,v_id,v_org,jsonb_build_object('instance_id',v_instance,'operation',p_operation));
  IF v_audit IS NULL THEN RAISE EXCEPTION 'Audit required' USING ERRCODE='55000'; END IF;
  RETURN jsonb_build_object('instance_id',v_instance,'id',v_id,'audit_id',v_audit,'committed',true);
END
$fn$;
REVOKE ALL ON FUNCTION private.neroxa_master_catalog_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime;
-- No grants until independent review; not a migration, not admitted.
COMMIT;

       OR coalesce(v_fields->>'sort_order','') !~ '^[0-9]{1,7}
    IF p_input - ARRAY['instance_id','id','fields'] <> '{}'::jsonb THEN RAISE EXCEPTION 'Unexpected fields' USING ERRCODE='22023'; END IF;
    v_fields:=p_input->'fields';
    IF jsonb_typeof(v_fields) IS DISTINCT FROM 'object' OR v_fields->>'instance_id' IS DISTINCT FROM v_instance::text
       OR jsonb_typeof(v_fields->'name') IS DISTINCT FROM 'string'
       OR length(trim(v_fields->>'name')) NOT BETWEEN 1 AND 200
       OR coalesce(v_fields->>'slug','') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
       OR length(v_fields->>'slug')>200
       OR jsonb_typeof(v_fields->'active') IS DISTINCT FROM 'boolean'
       OR coalesce(v_fields->>'sort_order','') !~ '^[0-9]{1,7}$' THEN
      RAISE EXCEPTION 'Invalid catalog fields' USING ERRCODE='22023';
    END IF;
    v_action:=CASE WHEN v_id IS NULL THEN 'CREATE' ELSE 'UPDATE' END;
    IF p_operation='save-category' THEN
      IF v_fields - ARRAY['instance_id','name','slug','description','image_url','sort_order','active','updated_at'] <> '{}'::jsonb THEN
        RAISE EXCEPTION 'Unexpected category fields' USING ERRCODE='22023'; END IF;
      v_resource:='STOREFRONT_CATEGORY';
      IF v_id IS NULL THEN
        INSERT INTO public.neroxa_storefront_categories(instance_id,name,slug,description,image_url,sort_order,active)
        VALUES(v_instance,trim(v_fields->>'name'),v_fields->>'slug',v_fields->>'description',v_fields->>'image_url',
          (v_fields->>'sort_order')::int,(v_fields->>'active')::boolean) RETURNING id INTO v_id;
      ELSE
        UPDATE public.neroxa_storefront_categories c SET name=trim(v_fields->>'name'),slug=v_fields->>'slug',
          description=v_fields->>'description',image_url=v_fields->>'image_url',sort_order=(v_fields->>'sort_order')::int,
          active=(v_fields->>'active')::boolean,updated_at=clock_timestamp()
          WHERE c.id=v_id AND c.instance_id=v_instance;
        IF NOT FOUND THEN RAISE EXCEPTION 'Catalog row denied' USING ERRCODE='42501'; END IF;
      END IF;
    ELSE
      IF v_fields - ARRAY['instance_id','category_id','name','slug','description','image_url','price','active','sort_order','metadata_patch','updated_at'] <> '{}'::jsonb THEN
        RAISE EXCEPTION 'Unexpected product fields' USING ERRCODE='22023'; END IF;
      v_category:=nullif(v_fields->>'category_id','')::uuid;
      IF v_category IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.neroxa_storefront_categories c
        WHERE c.id=v_category AND c.instance_id=v_instance) THEN
        RAISE EXCEPTION 'Category scope denied' USING ERRCODE='42501'; END IF;
      IF jsonb_typeof(v_fields->'price') IS DISTINCT FROM 'number' THEN RAISE EXCEPTION 'Invalid price' USING ERRCODE='22023'; END IF;
      v_price:=(v_fields->>'price')::numeric;
      IF v_price<0 OR v_price>99999999.99 OR v_price<>round(v_price,2) THEN RAISE EXCEPTION 'Invalid price' USING ERRCODE='22023'; END IF;
      v_metadata:=v_fields->'metadata_patch';
      IF jsonb_typeof(v_metadata) IS DISTINCT FROM 'object'
        OR v_metadata - ARRAY['kind','featured','available','allow_half'] <> '{}'::jsonb
        OR coalesce(v_metadata->>'kind','') NOT IN ('SIMPLE','PIZZA','BURGER','SIDE','DRINK','COMBO')
        OR jsonb_typeof(v_metadata->'featured') IS DISTINCT FROM 'boolean'
        OR jsonb_typeof(v_metadata->'available') IS DISTINCT FROM 'boolean'
        OR jsonb_typeof(v_metadata->'allow_half') IS DISTINCT FROM 'boolean'
        OR (v_metadata->>'kind'<>'PIZZA' AND (v_metadata->>'allow_half')::boolean) THEN
        RAISE EXCEPTION 'Invalid metadata patch' USING ERRCODE='22023'; END IF;
      v_resource:='STOREFRONT_PRODUCT';
      IF v_id IS NULL THEN
        INSERT INTO public.neroxa_storefront_products(instance_id,category_id,name,slug,description,image_url,price,sort_order,active,metadata)
        VALUES(v_instance,v_category,trim(v_fields->>'name'),v_fields->>'slug',v_fields->>'description',v_fields->>'image_url',
          v_price,(v_fields->>'sort_order')::int,(v_fields->>'active')::boolean,v_metadata) RETURNING id INTO v_id;
      ELSE
        UPDATE public.neroxa_storefront_products p SET category_id=v_category,name=trim(v_fields->>'name'),slug=v_fields->>'slug',
          description=v_fields->>'description',image_url=v_fields->>'image_url',price=v_price,sort_order=(v_fields->>'sort_order')::int,
          active=(v_fields->>'active')::boolean,metadata=p.metadata||v_metadata,updated_at=clock_timestamp()
          WHERE p.id=v_id AND p.instance_id=v_instance;
        IF NOT FOUND THEN RAISE EXCEPTION 'Catalog row denied' USING ERRCODE='42501'; END IF;
      END IF;
    END IF;
  ELSE
    IF v_id IS NULL OR p_input - ARRAY['instance_id','id'] <> '{}'::jsonb THEN RAISE EXCEPTION 'Invalid delete' USING ERRCODE='22023'; END IF;
    v_action:='DELETE';
    IF p_operation='delete-category' THEN
      v_resource:='STOREFRONT_CATEGORY';
      -- Refuse preexisting corrupt cross-instance references before FK SET NULL.
      IF EXISTS(SELECT 1 FROM public.neroxa_storefront_products p WHERE p.category_id=v_id AND p.instance_id<>v_instance) THEN
        RAISE EXCEPTION 'Category reference scope mismatch' USING ERRCODE='42501'; END IF;
      DELETE FROM public.neroxa_storefront_categories c WHERE c.id=v_id AND c.instance_id=v_instance;
    ELSE
      v_resource:='STOREFRONT_PRODUCT';
      IF EXISTS(SELECT 1 FROM public.neroxa_storefront_product_addon_groups l JOIN public.neroxa_storefront_addon_groups g ON g.id=l.group_id
        WHERE l.product_id=v_id AND g.instance_id<>v_instance) THEN
        RAISE EXCEPTION 'Product link scope mismatch' USING ERRCODE='42501'; END IF;
      DELETE FROM public.neroxa_storefront_products p WHERE p.id=v_id AND p.instance_id=v_instance;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Catalog row denied' USING ERRCODE='42501'; END IF;
  END IF;
  v_audit:=public.record_neroxa_audit(v_action,v_resource,v_id,v_org,jsonb_build_object('instance_id',v_instance,'operation',p_operation));
  IF v_audit IS NULL THEN RAISE EXCEPTION 'Audit required' USING ERRCODE='55000'; END IF;
  RETURN jsonb_build_object('instance_id',v_instance,'id',v_id,'audit_id',v_audit,'committed',true);
END
$fn$;
REVOKE ALL ON FUNCTION private.neroxa_master_catalog_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime;
-- No grants until independent review; not a migration, not admitted.
COMMIT;

       OR jsonb_typeof(v_fields->'addons') IS DISTINCT FROM 'array'
       OR jsonb_typeof(v_fields->'product_ids') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION 'Invalid group fields' USING ERRCODE='22023';
    END IF;
    v_min:=(v_fields->>'min_selections')::int;
    v_max:=(v_fields->>'max_selections')::int;
    v_required:=(v_fields->>'required')::boolean;
    v_active:=(v_fields->>'active')::boolean;
    IF v_max<greatest(v_min,CASE WHEN v_required THEN 1 ELSE 0 END,1)
       OR v_max>50 OR jsonb_array_length(v_fields->'addons')>100
       OR jsonb_array_length(v_fields->'product_ids')>200
       OR (NOT v_active AND jsonb_array_length(v_fields->'product_ids')>0) THEN
      RAISE EXCEPTION 'Invalid group limits or inactive links' USING ERRCODE='22023';
    END IF;
    -- Validate every product before writing. No cross-store link or duplicate.
    FOR v_entry IN SELECT value FROM jsonb_array_elements(v_fields->'product_ids') LOOP
      IF jsonb_typeof(v_entry) IS DISTINCT FROM 'string' THEN
        RAISE EXCEPTION 'Invalid product identity' USING ERRCODE='22023'; END IF;
      v_product:=(v_entry#>>'{}')::uuid;
      IF v_product=ANY(v_products) OR NOT EXISTS(SELECT 1 FROM public.neroxa_storefront_products p
        WHERE p.id=v_product AND p.instance_id=v_instance) THEN
        RAISE EXCEPTION 'Product link scope denied' USING ERRCODE='42501'; END IF;
      v_products:=array_append(v_products,v_product);
    END LOOP;
    v_action:=CASE WHEN v_id IS NULL THEN 'CREATE' ELSE 'UPDATE' END;
    v_resource:='STOREFRONT_ADDON_GROUP';
    IF v_id IS NULL THEN
      INSERT INTO public.neroxa_storefront_addon_groups(instance_id,name,required,min_selections,max_selections,active,sort_order)
      VALUES(v_instance,trim(v_fields->>'name'),v_required,v_min,v_max,v_active,(v_fields->>'sort_order')::int)
      RETURNING id INTO v_group;
    ELSE
      UPDATE public.neroxa_storefront_addon_groups g SET name=trim(v_fields->>'name'),
        required=v_required,min_selections=v_min,max_selections=v_max,active=v_active,
        sort_order=(v_fields->>'sort_order')::int,updated_at=clock_timestamp()
      WHERE g.id=v_id AND g.instance_id=v_instance RETURNING g.id INTO v_group;
      IF NOT FOUND THEN RAISE EXCEPTION 'Group scope denied' USING ERRCODE='42501'; END IF;
      IF EXISTS(SELECT 1 FROM public.neroxa_storefront_product_addon_groups l
        JOIN public.neroxa_storefront_products p ON p.id=l.product_id
        WHERE l.group_id=v_group AND p.instance_id<>v_instance) THEN
        RAISE EXCEPTION 'Existing group link scope mismatch' USING ERRCODE='42501'; END IF;
    END IF;
    FOR v_entry IN SELECT value FROM jsonb_array_elements(v_fields->'addons') LOOP
      IF jsonb_typeof(v_entry) IS DISTINCT FROM 'object'
         OR v_entry - ARRAY['id','name','price_delta','active','sort_order'] <> '{}'::jsonb
         OR jsonb_typeof(v_entry->'name') IS DISTINCT FROM 'string'
         OR length(trim(v_entry->>'name')) NOT BETWEEN 1 AND 200
         OR jsonb_typeof(v_entry->'price_delta') IS DISTINCT FROM 'number'
         OR jsonb_typeof(v_entry->'active') IS DISTINCT FROM 'boolean'
         OR coalesce(v_entry->>'sort_order','') !~ '^[0-9]{1,7}
    IF p_input - ARRAY['instance_id','id','fields'] <> '{}'::jsonb THEN RAISE EXCEPTION 'Unexpected fields' USING ERRCODE='22023'; END IF;
    v_fields:=p_input->'fields';
    IF jsonb_typeof(v_fields) IS DISTINCT FROM 'object' OR v_fields->>'instance_id' IS DISTINCT FROM v_instance::text
       OR jsonb_typeof(v_fields->'name') IS DISTINCT FROM 'string'
       OR length(trim(v_fields->>'name')) NOT BETWEEN 1 AND 200
       OR coalesce(v_fields->>'slug','') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
       OR length(v_fields->>'slug')>200
       OR jsonb_typeof(v_fields->'active') IS DISTINCT FROM 'boolean'
       OR coalesce(v_fields->>'sort_order','') !~ '^[0-9]{1,7}$' THEN
      RAISE EXCEPTION 'Invalid catalog fields' USING ERRCODE='22023';
    END IF;
    v_action:=CASE WHEN v_id IS NULL THEN 'CREATE' ELSE 'UPDATE' END;
    IF p_operation='save-category' THEN
      IF v_fields - ARRAY['instance_id','name','slug','description','image_url','sort_order','active','updated_at'] <> '{}'::jsonb THEN
        RAISE EXCEPTION 'Unexpected category fields' USING ERRCODE='22023'; END IF;
      v_resource:='STOREFRONT_CATEGORY';
      IF v_id IS NULL THEN
        INSERT INTO public.neroxa_storefront_categories(instance_id,name,slug,description,image_url,sort_order,active)
        VALUES(v_instance,trim(v_fields->>'name'),v_fields->>'slug',v_fields->>'description',v_fields->>'image_url',
          (v_fields->>'sort_order')::int,(v_fields->>'active')::boolean) RETURNING id INTO v_id;
      ELSE
        UPDATE public.neroxa_storefront_categories c SET name=trim(v_fields->>'name'),slug=v_fields->>'slug',
          description=v_fields->>'description',image_url=v_fields->>'image_url',sort_order=(v_fields->>'sort_order')::int,
          active=(v_fields->>'active')::boolean,updated_at=clock_timestamp()
          WHERE c.id=v_id AND c.instance_id=v_instance;
        IF NOT FOUND THEN RAISE EXCEPTION 'Catalog row denied' USING ERRCODE='42501'; END IF;
      END IF;
    ELSE
      IF v_fields - ARRAY['instance_id','category_id','name','slug','description','image_url','price','active','sort_order','metadata_patch','updated_at'] <> '{}'::jsonb THEN
        RAISE EXCEPTION 'Unexpected product fields' USING ERRCODE='22023'; END IF;
      v_category:=nullif(v_fields->>'category_id','')::uuid;
      IF v_category IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.neroxa_storefront_categories c
        WHERE c.id=v_category AND c.instance_id=v_instance) THEN
        RAISE EXCEPTION 'Category scope denied' USING ERRCODE='42501'; END IF;
      IF jsonb_typeof(v_fields->'price') IS DISTINCT FROM 'number' THEN RAISE EXCEPTION 'Invalid price' USING ERRCODE='22023'; END IF;
      v_price:=(v_fields->>'price')::numeric;
      IF v_price<0 OR v_price>99999999.99 OR v_price<>round(v_price,2) THEN RAISE EXCEPTION 'Invalid price' USING ERRCODE='22023'; END IF;
      v_metadata:=v_fields->'metadata_patch';
      IF jsonb_typeof(v_metadata) IS DISTINCT FROM 'object'
        OR v_metadata - ARRAY['kind','featured','available','allow_half'] <> '{}'::jsonb
        OR coalesce(v_metadata->>'kind','') NOT IN ('SIMPLE','PIZZA','BURGER','SIDE','DRINK','COMBO')
        OR jsonb_typeof(v_metadata->'featured') IS DISTINCT FROM 'boolean'
        OR jsonb_typeof(v_metadata->'available') IS DISTINCT FROM 'boolean'
        OR jsonb_typeof(v_metadata->'allow_half') IS DISTINCT FROM 'boolean'
        OR (v_metadata->>'kind'<>'PIZZA' AND (v_metadata->>'allow_half')::boolean) THEN
        RAISE EXCEPTION 'Invalid metadata patch' USING ERRCODE='22023'; END IF;
      v_resource:='STOREFRONT_PRODUCT';
      IF v_id IS NULL THEN
        INSERT INTO public.neroxa_storefront_products(instance_id,category_id,name,slug,description,image_url,price,sort_order,active,metadata)
        VALUES(v_instance,v_category,trim(v_fields->>'name'),v_fields->>'slug',v_fields->>'description',v_fields->>'image_url',
          v_price,(v_fields->>'sort_order')::int,(v_fields->>'active')::boolean,v_metadata) RETURNING id INTO v_id;
      ELSE
        UPDATE public.neroxa_storefront_products p SET category_id=v_category,name=trim(v_fields->>'name'),slug=v_fields->>'slug',
          description=v_fields->>'description',image_url=v_fields->>'image_url',price=v_price,sort_order=(v_fields->>'sort_order')::int,
          active=(v_fields->>'active')::boolean,metadata=p.metadata||v_metadata,updated_at=clock_timestamp()
          WHERE p.id=v_id AND p.instance_id=v_instance;
        IF NOT FOUND THEN RAISE EXCEPTION 'Catalog row denied' USING ERRCODE='42501'; END IF;
      END IF;
    END IF;
  ELSE
    IF v_id IS NULL OR p_input - ARRAY['instance_id','id'] <> '{}'::jsonb THEN RAISE EXCEPTION 'Invalid delete' USING ERRCODE='22023'; END IF;
    v_action:='DELETE';
    IF p_operation='delete-category' THEN
      v_resource:='STOREFRONT_CATEGORY';
      -- Refuse preexisting corrupt cross-instance references before FK SET NULL.
      IF EXISTS(SELECT 1 FROM public.neroxa_storefront_products p WHERE p.category_id=v_id AND p.instance_id<>v_instance) THEN
        RAISE EXCEPTION 'Category reference scope mismatch' USING ERRCODE='42501'; END IF;
      DELETE FROM public.neroxa_storefront_categories c WHERE c.id=v_id AND c.instance_id=v_instance;
    ELSE
      v_resource:='STOREFRONT_PRODUCT';
      IF EXISTS(SELECT 1 FROM public.neroxa_storefront_product_addon_groups l JOIN public.neroxa_storefront_addon_groups g ON g.id=l.group_id
        WHERE l.product_id=v_id AND g.instance_id<>v_instance) THEN
        RAISE EXCEPTION 'Product link scope mismatch' USING ERRCODE='42501'; END IF;
      DELETE FROM public.neroxa_storefront_products p WHERE p.id=v_id AND p.instance_id=v_instance;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Catalog row denied' USING ERRCODE='42501'; END IF;
  END IF;
  v_audit:=public.record_neroxa_audit(v_action,v_resource,v_id,v_org,jsonb_build_object('instance_id',v_instance,'operation',p_operation));
  IF v_audit IS NULL THEN RAISE EXCEPTION 'Audit required' USING ERRCODE='55000'; END IF;
  RETURN jsonb_build_object('instance_id',v_instance,'id',v_id,'audit_id',v_audit,'committed',true);
END
$fn$;
REVOKE ALL ON FUNCTION private.neroxa_master_catalog_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime;
-- No grants until independent review; not a migration, not admitted.
COMMIT;
 THEN
        RAISE EXCEPTION 'Invalid addon fields' USING ERRCODE='22023'; END IF;
      v_price:=(v_entry->>'price_delta')::numeric;
      IF v_price<0 OR v_price>99999999.99 OR v_price<>round(v_price,2) THEN
        RAISE EXCEPTION 'Invalid addon price' USING ERRCODE='22023'; END IF;
      v_addon:=nullif(v_entry->>'id','')::uuid;
      IF v_addon IS NULL THEN
        INSERT INTO public.neroxa_storefront_addons(group_id,name,price_delta,active,sort_order)
        VALUES(v_group,trim(v_entry->>'name'),v_price,(v_entry->>'active')::boolean,(v_entry->>'sort_order')::int)
        RETURNING id INTO v_addon;
      ELSE
        IF v_addon=ANY(v_seen) THEN RAISE EXCEPTION 'Duplicate addon identity' USING ERRCODE='22023'; END IF;
        UPDATE public.neroxa_storefront_addons a SET name=trim(v_entry->>'name'),price_delta=v_price,
          active=(v_entry->>'active')::boolean,sort_order=(v_entry->>'sort_order')::int,updated_at=clock_timestamp()
        WHERE a.id=v_addon AND a.group_id=v_group;
        IF NOT FOUND THEN RAISE EXCEPTION 'Addon scope denied' USING ERRCODE='42501'; END IF;
      END IF;
      v_seen:=array_append(v_seen,v_addon);
    END LOOP;
    -- Omitted existing addons are retired, not physically deleted.
    UPDATE public.neroxa_storefront_addons a SET active=false,updated_at=clock_timestamp()
      WHERE a.group_id=v_group AND a.active AND NOT(a.id=ANY(v_seen));
    SELECT count(*) INTO v_choices FROM public.neroxa_storefront_addons a WHERE a.group_id=v_group AND a.active;
    IF cardinality(v_products)>0 AND v_choices<greatest(v_min,CASE WHEN v_required THEN 1 ELSE 0 END) THEN
      RAISE EXCEPTION 'Insufficient active addon choices' USING ERRCODE='22023'; END IF;
    DELETE FROM public.neroxa_storefront_product_addon_groups l
      WHERE l.group_id=v_group AND NOT(l.product_id=ANY(v_products));
    INSERT INTO public.neroxa_storefront_product_addon_groups(product_id,group_id,sort_order)
      SELECT x.product_id,v_group,(v_fields->>'sort_order')::int FROM unnest(v_products) AS x(product_id)
      ON CONFLICT(product_id,group_id) DO UPDATE SET sort_order=excluded.sort_order;
    v_id:=v_group;
  ELSIF p_operation IN ('save-category','save-product') THEN
    IF p_input - ARRAY['instance_id','id','fields'] <> '{}'::jsonb THEN RAISE EXCEPTION 'Unexpected fields' USING ERRCODE='22023'; END IF;
    v_fields:=p_input->'fields';
    IF jsonb_typeof(v_fields) IS DISTINCT FROM 'object' OR v_fields->>'instance_id' IS DISTINCT FROM v_instance::text
       OR jsonb_typeof(v_fields->'name') IS DISTINCT FROM 'string'
       OR length(trim(v_fields->>'name')) NOT BETWEEN 1 AND 200
       OR coalesce(v_fields->>'slug','') !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
       OR length(v_fields->>'slug')>200
       OR jsonb_typeof(v_fields->'active') IS DISTINCT FROM 'boolean'
       OR coalesce(v_fields->>'sort_order','') !~ '^[0-9]{1,7}$' THEN
      RAISE EXCEPTION 'Invalid catalog fields' USING ERRCODE='22023';
    END IF;
    v_action:=CASE WHEN v_id IS NULL THEN 'CREATE' ELSE 'UPDATE' END;
    IF p_operation='save-category' THEN
      IF v_fields - ARRAY['instance_id','name','slug','description','image_url','sort_order','active','updated_at'] <> '{}'::jsonb THEN
        RAISE EXCEPTION 'Unexpected category fields' USING ERRCODE='22023'; END IF;
      v_resource:='STOREFRONT_CATEGORY';
      IF v_id IS NULL THEN
        INSERT INTO public.neroxa_storefront_categories(instance_id,name,slug,description,image_url,sort_order,active)
        VALUES(v_instance,trim(v_fields->>'name'),v_fields->>'slug',v_fields->>'description',v_fields->>'image_url',
          (v_fields->>'sort_order')::int,(v_fields->>'active')::boolean) RETURNING id INTO v_id;
      ELSE
        UPDATE public.neroxa_storefront_categories c SET name=trim(v_fields->>'name'),slug=v_fields->>'slug',
          description=v_fields->>'description',image_url=v_fields->>'image_url',sort_order=(v_fields->>'sort_order')::int,
          active=(v_fields->>'active')::boolean,updated_at=clock_timestamp()
          WHERE c.id=v_id AND c.instance_id=v_instance;
        IF NOT FOUND THEN RAISE EXCEPTION 'Catalog row denied' USING ERRCODE='42501'; END IF;
      END IF;
    ELSE
      IF v_fields - ARRAY['instance_id','category_id','name','slug','description','image_url','price','active','sort_order','metadata_patch','updated_at'] <> '{}'::jsonb THEN
        RAISE EXCEPTION 'Unexpected product fields' USING ERRCODE='22023'; END IF;
      v_category:=nullif(v_fields->>'category_id','')::uuid;
      IF v_category IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.neroxa_storefront_categories c
        WHERE c.id=v_category AND c.instance_id=v_instance) THEN
        RAISE EXCEPTION 'Category scope denied' USING ERRCODE='42501'; END IF;
      IF jsonb_typeof(v_fields->'price') IS DISTINCT FROM 'number' THEN RAISE EXCEPTION 'Invalid price' USING ERRCODE='22023'; END IF;
      v_price:=(v_fields->>'price')::numeric;
      IF v_price<0 OR v_price>99999999.99 OR v_price<>round(v_price,2) THEN RAISE EXCEPTION 'Invalid price' USING ERRCODE='22023'; END IF;
      v_metadata:=v_fields->'metadata_patch';
      IF jsonb_typeof(v_metadata) IS DISTINCT FROM 'object'
        OR v_metadata - ARRAY['kind','featured','available','allow_half'] <> '{}'::jsonb
        OR coalesce(v_metadata->>'kind','') NOT IN ('SIMPLE','PIZZA','BURGER','SIDE','DRINK','COMBO')
        OR jsonb_typeof(v_metadata->'featured') IS DISTINCT FROM 'boolean'
        OR jsonb_typeof(v_metadata->'available') IS DISTINCT FROM 'boolean'
        OR jsonb_typeof(v_metadata->'allow_half') IS DISTINCT FROM 'boolean'
        OR (v_metadata->>'kind'<>'PIZZA' AND (v_metadata->>'allow_half')::boolean) THEN
        RAISE EXCEPTION 'Invalid metadata patch' USING ERRCODE='22023'; END IF;
      v_resource:='STOREFRONT_PRODUCT';
      IF v_id IS NULL THEN
        INSERT INTO public.neroxa_storefront_products(instance_id,category_id,name,slug,description,image_url,price,sort_order,active,metadata)
        VALUES(v_instance,v_category,trim(v_fields->>'name'),v_fields->>'slug',v_fields->>'description',v_fields->>'image_url',
          v_price,(v_fields->>'sort_order')::int,(v_fields->>'active')::boolean,v_metadata) RETURNING id INTO v_id;
      ELSE
        UPDATE public.neroxa_storefront_products p SET category_id=v_category,name=trim(v_fields->>'name'),slug=v_fields->>'slug',
          description=v_fields->>'description',image_url=v_fields->>'image_url',price=v_price,sort_order=(v_fields->>'sort_order')::int,
          active=(v_fields->>'active')::boolean,metadata=p.metadata||v_metadata,updated_at=clock_timestamp()
          WHERE p.id=v_id AND p.instance_id=v_instance;
        IF NOT FOUND THEN RAISE EXCEPTION 'Catalog row denied' USING ERRCODE='42501'; END IF;
      END IF;
    END IF;
  ELSE
    IF v_id IS NULL OR p_input - ARRAY['instance_id','id'] <> '{}'::jsonb THEN RAISE EXCEPTION 'Invalid delete' USING ERRCODE='22023'; END IF;
    v_action:='DELETE';
    IF p_operation='delete-category' THEN
      v_resource:='STOREFRONT_CATEGORY';
      -- Refuse preexisting corrupt cross-instance references before FK SET NULL.
      IF EXISTS(SELECT 1 FROM public.neroxa_storefront_products p WHERE p.category_id=v_id AND p.instance_id<>v_instance) THEN
        RAISE EXCEPTION 'Category reference scope mismatch' USING ERRCODE='42501'; END IF;
      DELETE FROM public.neroxa_storefront_categories c WHERE c.id=v_id AND c.instance_id=v_instance;
    ELSE
      v_resource:='STOREFRONT_PRODUCT';
      IF EXISTS(SELECT 1 FROM public.neroxa_storefront_product_addon_groups l JOIN public.neroxa_storefront_addon_groups g ON g.id=l.group_id
        WHERE l.product_id=v_id AND g.instance_id<>v_instance) THEN
        RAISE EXCEPTION 'Product link scope mismatch' USING ERRCODE='42501'; END IF;
      DELETE FROM public.neroxa_storefront_products p WHERE p.id=v_id AND p.instance_id=v_instance;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Catalog row denied' USING ERRCODE='42501'; END IF;
  END IF;
  v_audit:=public.record_neroxa_audit(v_action,v_resource,v_id,v_org,jsonb_build_object('instance_id',v_instance,'operation',p_operation));
  IF v_audit IS NULL THEN RAISE EXCEPTION 'Audit required' USING ERRCODE='55000'; END IF;
  RETURN jsonb_build_object('instance_id',v_instance,'id',v_id,'audit_id',v_audit,'committed',true);
END
$fn$;
REVOKE ALL ON FUNCTION private.neroxa_master_catalog_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime;
-- No grants until independent review; not a migration, not admitted.
COMMIT;
