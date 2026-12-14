-- Every GRANT here is exclusively in the disposable transaction.
GRANT USAGE ON SCHEMA neroxa_promissao_ops TO promissao_combo_lab_pdv,promissao_combo_lab_snapshot;
GRANT USAGE ON SCHEMA neroxa_promissao_combo_review TO promissao_combo_lab_pdv;
GRANT EXECUTE ON FUNCTION neroxa_promissao_ops.promissao_pdv_scope(),neroxa_promissao_ops.prepare_pdv_combo(uuid,jsonb),neroxa_promissao_combo_review.prepare_combo(uuid,jsonb) TO promissao_combo_lab_pdv;
GRANT EXECUTE ON FUNCTION neroxa_promissao_ops.combo_item_label(jsonb) TO promissao_combo_lab_snapshot;
-- SELECT FOR SHARE requires an UPDATE privilege; restrict it to one column
-- and deny actual writes with restrictive RLS even if another policy is added.
GRANT SELECT,UPDATE(id) ON public.neroxa_storefront_products,public.neroxa_storefront_categories TO promissao_combo_lab_pdv;
GRANT SELECT,UPDATE(enabled) ON neroxa_promissao_combo_review.offers,neroxa_promissao_combo_review.flavors TO promissao_combo_lab_pdv;
DO $policy$
DECLARE t regclass;
BEGIN
 FOREACH t IN ARRAY ARRAY['public.neroxa_storefront_products'::regclass,'public.neroxa_storefront_categories'::regclass,'neroxa_promissao_combo_review.offers'::regclass,'neroxa_promissao_combo_review.flavors'::regclass] LOOP
  EXECUTE format('CREATE POLICY combo_lab_read ON %s FOR SELECT TO promissao_combo_lab_pdv USING(instance_id=neroxa_promissao_ops.promissao_pdv_scope())',t);
  EXECUTE format('CREATE POLICY combo_lab_lock ON %s FOR UPDATE TO promissao_combo_lab_pdv USING(instance_id=neroxa_promissao_ops.promissao_pdv_scope()) WITH CHECK(false)',t);
  EXECUTE format('CREATE POLICY combo_lab_no_write ON %s AS RESTRICTIVE FOR UPDATE TO promissao_combo_lab_pdv USING(true) WITH CHECK(false)',t);
 END LOOP;
END $policy$;
GRANT INSERT ON public.combo_lab_lines TO promissao_combo_lab_pdv;
CREATE POLICY combo_lab_insert ON public.combo_lab_lines FOR INSERT TO promissao_combo_lab_pdv WITH CHECK(instance_id=neroxa_promissao_ops.promissao_pdv_scope());
GRANT SELECT ON public.combo_lab_lines TO promissao_combo_lab_snapshot;
CREATE POLICY combo_lab_snapshot ON public.combo_lab_lines FOR SELECT TO promissao_combo_lab_snapshot USING(instance_id='10000000-0000-4000-8000-000000000001');
SET LOCAL ROLE promissao_combo_lab_pdv;
DO $pdv$
DECLARE i uuid:=neroxa_promissao_ops.promissao_pdv_scope(); j jsonb; q jsonb;
BEGIN
 j:='{"selection_contract":"PDV_COMBO_V1","product_id":"30000000-0000-4000-8000-000000000001","revision":1,"quantity":2,"expected_unit_price":109.99,"choices":[{"flavor_id":"40000000-0000-4000-8000-000000000002","quantity":1},{"flavor_id":"40000000-0000-4000-8000-000000000001","quantity":2}]}';
 q:=neroxa_promissao_ops.prepare_pdv_combo(i,j);
 IF (q->>'line_total')::numeric IS DISTINCT FROM 219.98::numeric OR (q->>'unit_price')::numeric IS DISTINCT FROM 109.99::numeric
 OR q->'selection_snapshot'->>'contract' IS DISTINCT FROM 'PDV_COMBO_V1'
 OR q IS DISTINCT FROM neroxa_promissao_ops.prepare_pdv_combo(i,j)
 THEN RAISE EXCEPTION 'adapter readback mismatch'; END IF;
 BEGIN PERFORM neroxa_promissao_ops.prepare_pdv_combo('10000000-0000-4000-8000-000000000002',j); RAISE EXCEPTION 'foreign scope accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_promissao_ops.prepare_pdv_combo(i,j||'{"product_id":"30000000-0000-4000-8000-000000000002"}'); RAISE EXCEPTION 'foreign product accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_promissao_ops.prepare_pdv_combo(i,j||'{"expected_unit_price":1}'); RAISE EXCEPTION 'altered price accepted' USING ERRCODE='P0002'; EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
 BEGIN UPDATE public.neroxa_storefront_products SET id=id WHERE instance_id=i; RAISE EXCEPTION 'product write permitted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE neroxa_promissao_combo_review.offers SET enabled=false WHERE instance_id=i; RAISE EXCEPTION 'offer write permitted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 INSERT INTO public.combo_lab_lines VALUES(i,(q->>'product_id')::uuid,(q->>'quantity')::integer,(q->>'unit_price')::numeric,(q->>'line_total')::numeric,q->'selection_snapshot');
 IF EXISTS(SELECT 1 FROM public.neroxa_storefront_products WHERE instance_id<>i) THEN RAISE EXCEPTION 'foreign catalog visible'; END IF;
END $pdv$;
RESET ROLE;
-- A subsequent catalog edit must not change the recorded selection.
UPDATE neroxa_promissao_combo_review.flavors SET name='Renamed' WHERE name='A';
UPDATE public.neroxa_storefront_categories SET active=false WHERE instance_id='10000000-0000-4000-8000-000000000001';
SET LOCAL ROLE promissao_combo_lab_pdv;
DO $inactive$
BEGIN
 BEGIN PERFORM neroxa_promissao_ops.prepare_pdv_combo(neroxa_promissao_ops.promissao_pdv_scope(),'{"selection_contract":"PDV_COMBO_V1","product_id":"30000000-0000-4000-8000-000000000001","revision":1,"quantity":2,"expected_unit_price":109.99,"choices":[{"flavor_id":"40000000-0000-4000-8000-000000000001","quantity":3}]}'); RAISE EXCEPTION 'inactive category accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $inactive$;
RESET ROLE;
SET LOCAL ROLE promissao_combo_lab_snapshot;
DO $snapshot$
DECLARE l text;
BEGIN
 SELECT neroxa_promissao_ops.combo_item_label(selection_snapshot) INTO STRICT l FROM public.combo_lab_lines;
 IF l IS DISTINCT FROM ' [2 × A, 1 × B]' OR neroxa_promissao_ops.combo_item_label('{}') IS DISTINCT FROM '' THEN RAISE EXCEPTION 'kitchen snapshot mismatch'; END IF;
 IF has_function_privilege(current_user,'neroxa_promissao_ops.prepare_pdv_combo(uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'reader can quote'; END IF;
END $snapshot$;
RESET ROLE;
DO $final$
BEGIN
 IF has_function_privilege('authenticated','neroxa_promissao_ops.prepare_pdv_combo(uuid,jsonb)','EXECUTE')
 OR has_function_privilege('service_role','neroxa_promissao_ops.prepare_pdv_combo(uuid,jsonb)','EXECUTE')
 OR has_function_privilege('anon','neroxa_promissao_ops.combo_item_label(jsonb)','EXECUTE')
 OR (SELECT count(*) FROM public.combo_lab_lines)<>1
 THEN RAISE EXCEPTION 'lab boundary failed'; END IF;
END $final$;
ROLLBACK;
\echo PROMISSAO_COMBO_ADAPTER_SCOPE_PASS
