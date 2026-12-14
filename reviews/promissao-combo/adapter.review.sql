-- HOLD. Review-only integration for frozen PDV; not a standalone migration.
-- Scope MUST come from the verified existing operator context.
CREATE FUNCTION neroxa_promissao_ops.prepare_pdv_combo(i uuid,j jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $combo_native$
DECLARE p public.neroxa_storefront_products; q jsonb; base numeric; amount numeric;
BEGIN
 IF i IS NULL OR i IS DISTINCT FROM neroxa_promissao_ops.promissao_pdv_scope() THEN
  RAISE EXCEPTION 'COMBO_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
 IF jsonb_typeof(j) IS DISTINCT FROM 'object' OR octet_length(j::text)>8192
 OR j-ARRAY['selection_contract','product_id','revision','quantity','choices','expected_unit_price']<>'{}'::jsonb
 OR j->>'selection_contract' IS DISTINCT FROM 'PDV_COMBO_V1'
 OR coalesce(j->>'product_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
 OR jsonb_typeof(j->'expected_unit_price') IS DISTINCT FROM 'number'
 OR coalesce(j->>'expected_unit_price','') !~ '^[0-9]{1,5}(\.[0-9]{1,2})?$'
 THEN RAISE EXCEPTION 'COMBO_INVALID_INPUT' USING ERRCODE='22023'; END IF;
 base:=(j->>'expected_unit_price')::numeric;
 -- Lock both product and category through the transaction, not just the offer.
 SELECT x.* INTO p FROM public.neroxa_storefront_products x
 JOIN public.neroxa_storefront_categories c ON c.id=x.category_id AND c.instance_id=x.instance_id
 WHERE x.instance_id=i AND x.id=(j->>'product_id')::uuid AND x.active AND c.active
 AND x.metadata->>'kind'='COMBO' AND x.metadata->>'available' IS DISTINCT FROM 'false'
 FOR SHARE OF x,c;
 IF NOT FOUND OR p.price IS NULL OR p.price NOT BETWEEN 0.01 AND 10000 OR p.price<>round(p.price,2)
 THEN RAISE EXCEPTION 'COMBO_PRODUCT_UNAVAILABLE' USING ERRCODE='42501'; END IF;
 q:=neroxa_promissao_combo_review.prepare_combo(i,jsonb_build_object(
  'selection_contract','PDV_COMBO_V1','offer_id',p.id,'revision',j->'revision','quantity',j->'quantity',
  'choices',j->'choices','expected_unit_price_cents',(base*100)::integer));
 IF p.price IS DISTINCT FROM base OR q->>'name' IS DISTINCT FROM p.name
 OR (q->>'unit_price_cents')::numeric IS DISTINCT FROM p.price*100 THEN
  RAISE EXCEPTION 'COMBO_CATALOG_CHANGED' USING ERRCODE='PT409'; END IF;
 amount:=(q->>'line_total_cents')::numeric/100;
 RETURN jsonb_build_object('product_id',p.id,'product_name',p.name,'quantity',q->'quantity',
  'unit_price',p.price,'line_total',amount,'addons','[]'::jsonb,'is_half',false,'crust_price',0,
  'selection_snapshot',q||jsonb_build_object('contract','PDV_COMBO_V1'));
END $combo_native$;
REVOKE ALL ON FUNCTION neroxa_promissao_ops.prepare_pdv_combo(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION neroxa_promissao_ops.combo_item_label(q jsonb) RETURNS text
LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path='' AS $label$
 SELECT CASE WHEN q->>'contract'='PDV_COMBO_V1' AND jsonb_typeof(q->'choices')='array' THEN
  coalesce((SELECT ' ['||string_agg((v->>'quantity')||' × '||(v->>'name'),', ' ORDER BY v->>'flavor_id')||']'
   FROM jsonb_array_elements(q->'choices') v),'') ELSE '' END
$label$;
REVOKE ALL ON FUNCTION neroxa_promissao_ops.combo_item_label(jsonb) FROM PUBLIC,anon,authenticated,service_role;
