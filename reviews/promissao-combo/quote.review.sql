-- HOLD: disposable PostgreSQL candidate, not an installation or public API.
-- Separate from frozen commercial and isolated-host artifacts. No orders,
-- payments, catalog activation, external grants or changes to legacy guards.
CREATE SCHEMA neroxa_promissao_combo_review;
REVOKE ALL ON SCHEMA neroxa_promissao_combo_review FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE neroxa_promissao_combo_review.offers (
 instance_id uuid NOT NULL, offer_id uuid NOT NULL,
 name text NOT NULL CHECK(length(btrim(name)) BETWEEN 1 AND 150),
 revision integer NOT NULL CHECK(revision>0),
 price_cents integer NOT NULL CHECK(price_cents BETWEEN 1 AND 10000000),
 selection_count integer NOT NULL CHECK(selection_count IN (3,12,18,24)),
 repetition_allowed boolean, enabled boolean NOT NULL DEFAULT false,
 CHECK(NOT enabled OR repetition_allowed IS NOT NULL),
 PRIMARY KEY(instance_id,offer_id)
);
CREATE TABLE neroxa_promissao_combo_review.flavors (
 instance_id uuid NOT NULL, offer_id uuid NOT NULL, flavor_id uuid NOT NULL,
 name text NOT NULL CHECK(length(btrim(name)) BETWEEN 1 AND 150),
 enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(instance_id,offer_id,flavor_id),
 FOREIGN KEY(instance_id,offer_id) REFERENCES neroxa_promissao_combo_review.offers(instance_id,offer_id) ON DELETE RESTRICT
);
ALTER TABLE neroxa_promissao_combo_review.offers ENABLE ROW LEVEL SECURITY;
ALTER TABLE neroxa_promissao_combo_review.flavors ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_promissao_combo_review.offers,neroxa_promissao_combo_review.flavors FROM PUBLIC,anon,authenticated,service_role;
-- The instance argument MUST be obtained from the already-authorized server
-- scope in a later integration. Never accept it from a browser as authority.
-- Both quotation and order registration must use the same validator and lock
-- the authoritative offer/configuration before persisting an immutable snapshot.
CREATE FUNCTION neroxa_promissao_combo_review.prepare_combo(i uuid,j jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $combo$
DECLARE o neroxa_promissao_combo_review.offers; f neroxa_promissao_combo_review.flavors;
 item jsonb; fid uuid; qty integer; count_total integer:=0; bundles integer;
 ids uuid[]:=ARRAY[]::uuid[]; selection jsonb:='[]'::jsonb;
BEGIN
 IF i IS NULL OR jsonb_typeof(j) IS DISTINCT FROM 'object' OR octet_length(j::text)>8192
 OR j-ARRAY['selection_contract','offer_id','revision','quantity','choices','expected_unit_price_cents']<>'{}'::jsonb
 OR j->>'selection_contract' IS DISTINCT FROM 'PDV_COMBO_V1'
 OR coalesce(j->>'offer_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
 OR jsonb_typeof(j->'revision') IS DISTINCT FROM 'number' OR coalesce(j->>'revision','') !~ '^[1-9][0-9]{0,8}$'
 OR jsonb_typeof(j->'quantity') IS DISTINCT FROM 'number' OR coalesce(j->>'quantity','') !~ '^([1-9]|10)$'
 OR jsonb_typeof(j->'expected_unit_price_cents') IS DISTINCT FROM 'number' OR coalesce(j->>'expected_unit_price_cents','') !~ '^[1-9][0-9]{0,7}$'
 OR jsonb_typeof(j->'choices') IS DISTINCT FROM 'array'
 THEN RAISE EXCEPTION 'COMBO_INVALID_INPUT' USING ERRCODE='22023'; END IF;
 IF jsonb_array_length(j->'choices') NOT BETWEEN 1 AND 24 THEN RAISE EXCEPTION 'COMBO_INVALID_COUNT' USING ERRCODE='22023'; END IF;
 SELECT * INTO o FROM neroxa_promissao_combo_review.offers x WHERE x.instance_id=i AND x.offer_id=(j->>'offer_id')::uuid FOR SHARE;
 IF NOT FOUND OR NOT o.enabled OR o.repetition_allowed IS NULL THEN RAISE EXCEPTION 'COMBO_UNAVAILABLE' USING ERRCODE='42501'; END IF;
 IF o.revision IS DISTINCT FROM (j->>'revision')::integer OR o.price_cents IS DISTINCT FROM (j->>'expected_unit_price_cents')::integer THEN
  RAISE EXCEPTION 'COMBO_CATALOG_CHANGED' USING ERRCODE='PT409';
 END IF;
 bundles:=(j->>'quantity')::integer;
 FOR item IN SELECT value FROM jsonb_array_elements(j->'choices') LOOP
  IF jsonb_typeof(item) IS DISTINCT FROM 'object' OR item-ARRAY['flavor_id','quantity']<>'{}'::jsonb
  OR coalesce(item->>'flavor_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
  OR jsonb_typeof(item->'quantity') IS DISTINCT FROM 'number' OR coalesce(item->>'quantity','') !~ '^([1-9]|1[0-9]|2[0-4])$'
  THEN RAISE EXCEPTION 'COMBO_INVALID_CHOICE' USING ERRCODE='22023'; END IF;
  fid:=(item->>'flavor_id')::uuid; qty:=(item->>'quantity')::integer;
  IF fid=ANY(ids) OR (NOT o.repetition_allowed AND qty<>1) THEN RAISE EXCEPTION 'COMBO_REPETITION_DENIED' USING ERRCODE='22023'; END IF;
  ids:=array_append(ids,fid);
  SELECT * INTO f FROM neroxa_promissao_combo_review.flavors x WHERE x.instance_id=i AND x.offer_id=o.offer_id AND x.flavor_id=fid FOR SHARE;
  IF NOT FOUND OR NOT f.enabled THEN RAISE EXCEPTION 'COMBO_FLAVOR_UNAVAILABLE' USING ERRCODE='42501'; END IF;
  count_total:=count_total+qty;
  selection:=selection||jsonb_build_array(jsonb_build_object('flavor_id',fid,'name',f.name,'quantity',qty));
 END LOOP;
 IF count_total<>o.selection_count THEN RAISE EXCEPTION 'COMBO_INVALID_COUNT' USING ERRCODE='22023'; END IF;
 SELECT jsonb_agg(value ORDER BY value->>'flavor_id') INTO selection FROM jsonb_array_elements(selection);
 RETURN jsonb_build_object('selection_contract','PDV_COMBO_V1','instance_id',i,'offer_id',o.offer_id,'name',o.name,'revision',o.revision,
 'quantity',bundles,'selection_count',o.selection_count,'choices',selection,
 'unit_price_cents',o.price_cents,'line_total_cents',o.price_cents::bigint*bundles);
END $combo$;
REVOKE ALL ON FUNCTION neroxa_promissao_combo_review.prepare_combo(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
