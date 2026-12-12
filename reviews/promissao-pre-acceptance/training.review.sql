-- HOLD: isolated, authenticated training. Never a production order or payment.
CREATE TABLE neroxa_preacceptance.training_windows(
 contract_id uuid PRIMARY KEY REFERENCES neroxa_preacceptance.native_preparations(contract_id) ON DELETE RESTRICT,
 instance_id uuid NOT NULL UNIQUE REFERENCES public.neroxa_system_instances(id),
 owner_id uuid NOT NULL REFERENCES auth.users(id),
 authorized_by uuid NOT NULL REFERENCES auth.users(id),
 opened_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 expires_at timestamptz NOT NULL,
 revoked_at timestamptz,
 CHECK(expires_at>opened_at AND expires_at<=opened_at+interval '24 hours')
);
CREATE TABLE neroxa_preacceptance.training_orders(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 contract_id uuid NOT NULL REFERENCES neroxa_preacceptance.training_windows(contract_id) ON DELETE RESTRICT,
 request_id uuid NOT NULL,
 number integer NOT NULL CHECK(number BETWEEN 1 AND 100),
 items jsonb NOT NULL CHECK(jsonb_typeof(items)='array' AND jsonb_array_length(items) BETWEEN 1 AND 20),
 status text NOT NULL DEFAULT 'RECEIVED' CHECK(status IN ('RECEIVED','CONFIRMED','PREPARING','READY','CANCELLED')),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(contract_id,request_id), UNIQUE(contract_id,number)
);
ALTER TABLE neroxa_preacceptance.training_windows ENABLE ROW LEVEL SECURITY;
ALTER TABLE neroxa_preacceptance.training_orders ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_preacceptance.training_windows,neroxa_preacceptance.training_orders FROM PUBLIC,anon,authenticated,service_role;

-- No browser/server bridge action grants a window. A separately authorized
-- installer must explicitly assign the actual signing owner and validity.
CREATE FUNCTION neroxa_preacceptance.open_training(cid uuid,expected_instance uuid,owner uuid,until_at timestamptz) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $open$
DECLARE u uuid:=neroxa_preacceptance.platform_actor(); r neroxa_preacceptance.reservations; n neroxa_preacceptance.native_preparations; w neroxa_preacceptance.training_windows;
BEGIN
 PERFORM neroxa_preacceptance.review_closed_environment(cid);
 SELECT * INTO STRICT r FROM neroxa_preacceptance.reservations WHERE contract_id=cid FOR UPDATE;
 SELECT * INTO STRICT n FROM neroxa_preacceptance.native_preparations WHERE contract_id=cid;
 IF expected_instance IS DISTINCT FROM n.instance_id OR owner IS NULL OR owner=u
 OR until_at IS NULL OR until_at<=clock_timestamp() OR until_at>least(r.expires_at,clock_timestamp()+interval '24 hours')
 OR NOT (r.terms->'scope')?&ARRAY['central','catalogo','pdv','cozinha','tv']
 OR NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.contract_packets p WHERE p.contract_id=cid AND p.customer_by=owner)
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_organization_members m WHERE m.organization_id=r.client_id AND m.user_id=owner AND m.active AND m.role='OWNER')
 OR EXISTS(SELECT 1 FROM public.neroxa_platform_members m WHERE m.user_id=owner AND m.active)
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_system_instances i WHERE i.id=n.instance_id AND i.status='PROVISIONING' AND i.subscription_id IS NULL AND i.organization_id=r.client_id)
 THEN RAISE EXCEPTION 'TRAINING_WINDOW_DENIED' USING ERRCODE='42501'; END IF;
 INSERT INTO neroxa_preacceptance.training_windows(contract_id,instance_id,owner_id,authorized_by,expires_at)
 VALUES(cid,n.instance_id,owner,u,until_at) ON CONFLICT(contract_id) DO NOTHING;
 SELECT * INTO STRICT w FROM neroxa_preacceptance.training_windows WHERE contract_id=cid;
 IF w.owner_id IS DISTINCT FROM owner OR w.expires_at IS DISTINCT FROM until_at OR w.revoked_at IS NOT NULL
 THEN RAISE EXCEPTION 'TRAINING_WINDOW_CONFLICT' USING ERRCODE='42501'; END IF;
END $open$;

CREATE FUNCTION neroxa_preacceptance.close_training(cid uuid) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $close$
BEGIN
 PERFORM neroxa_preacceptance.platform_actor();
 PERFORM 1 FROM public.neroxa_contracts WHERE id=cid FOR UPDATE;
 UPDATE neroxa_preacceptance.training_windows SET revoked_at=clock_timestamp() WHERE contract_id=cid AND revoked_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'TRAINING_WINDOW_UNAVAILABLE' USING ERRCODE='42501'; END IF;
END $close$;

-- All actions revalidate the actual session, bilateral instrument, organization,
-- exact owner, reserved instance and window; no native membership/domain grant.
CREATE FUNCTION neroxa_preacceptance.training_context(cid uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $context$
DECLARE u uuid:=neroxa_preacceptance.actor(); r neroxa_preacceptance.reservations; w neroxa_preacceptance.training_windows; doc jsonb;
BEGIN
 doc:=neroxa_preacceptance.bound_signed_document(cid);
 SELECT * INTO STRICT r FROM neroxa_preacceptance.reservations WHERE contract_id=cid FOR SHARE;
 SELECT * INTO w FROM neroxa_preacceptance.training_windows WHERE contract_id=cid FOR SHARE;
 IF w.contract_id IS NULL OR w.owner_id IS DISTINCT FROM u OR w.revoked_at IS NOT NULL
 OR w.expires_at<=clock_timestamp() OR r.expires_at<=clock_timestamp() OR r.state NOT IN ('RESERVED','READY_FOR_ACCEPTANCE')
 OR NOT (r.terms->'scope')?&ARRAY['central','catalogo','pdv','cozinha','tv']
 OR NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.contract_packets p WHERE p.contract_id=cid AND p.customer_by=u)
 OR EXISTS(SELECT 1 FROM public.neroxa_platform_members m WHERE m.user_id=u AND m.active)
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_organization_members m WHERE m.organization_id=r.client_id AND m.user_id=u AND m.active AND m.role='OWNER')
 OR NOT EXISTS(SELECT 1 FROM neroxa_preacceptance.native_preparations n JOIN public.neroxa_system_instances i ON i.id=n.instance_id WHERE n.contract_id=cid AND i.id=w.instance_id AND i.organization_id=r.client_id AND i.plan_id=r.plan_id AND i.status='PROVISIONING' AND i.subscription_id IS NULL)
 OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE contract_id=cid)
 THEN RAISE EXCEPTION 'TRAINING_ACCESS_DENIED' USING ERRCODE='42501'; END IF;
 -- Keep live identity/membership locked for the operation; no stale admission.
 PERFORM 1 FROM auth.sessions s JOIN auth.users a ON a.id=s.user_id
 WHERE s.id=(auth.jwt()->>'session_id')::uuid AND s.user_id=u AND (s.not_after IS NULL OR s.not_after>clock_timestamp())
 AND a.deleted_at IS NULL AND a.email_confirmed_at IS NOT NULL AND (a.banned_until IS NULL OR a.banned_until<=clock_timestamp()) FOR SHARE OF s,a;
 IF NOT FOUND THEN RAISE EXCEPTION 'TRAINING_ACCESS_DENIED' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM public.neroxa_organization_members m WHERE m.organization_id=r.client_id AND m.user_id=u AND m.active AND m.role='OWNER' FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'TRAINING_ACCESS_DENIED' USING ERRCODE='42501'; END IF;
 RETURN w.instance_id;
END $context$;

CREATE FUNCTION neroxa_preacceptance.training_dispatch(cid uuid,action text,payload jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $training$
DECLARE iid uuid:=neroxa_preacceptance.training_context(cid); o neroxa_preacceptance.training_orders; rid uuid; product_id text; qty integer; cents integer; num integer; next_status text; rows jsonb; raw_items jsonb; item jsonb; prepared jsonb:='[]'::jsonb;
BEGIN
 IF jsonb_typeof(payload) IS DISTINCT FROM 'object' OR octet_length(payload::text)>2048 THEN RAISE EXCEPTION 'TRAINING_INVALID_INPUT' USING ERRCODE='22023'; END IF;
 IF action IN ('training_create','training_quote') THEN
  IF (action='training_create' AND (payload-ARRAY['request_id','items']<>'{}'::jsonb OR coalesce(payload->>'request_id','') !~ '^[0-9a-fA-F-]{36}$'))
  OR (action='training_quote' AND payload-ARRAY['items']<>'{}'::jsonb)
  OR jsonb_typeof(payload->'items') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'TRAINING_INVALID_INPUT' USING ERRCODE='22023'; END IF;
  raw_items:=payload->'items';
  IF jsonb_array_length(raw_items) NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'TRAINING_INVALID_INPUT' USING ERRCODE='22023'; END IF;
  IF action='training_quote' AND jsonb_array_length(raw_items)<>1 THEN RAISE EXCEPTION 'TRAINING_INVALID_INPUT' USING ERRCODE='22023'; END IF;
  rid:=(payload->>'request_id')::uuid;
  FOR item IN SELECT value FROM jsonb_array_elements(raw_items) LOOP
   IF jsonb_typeof(item) IS DISTINCT FROM 'object' OR item-ARRAY['product','quantity']<>'{}'::jsonb
   OR jsonb_typeof(item->'quantity') IS DISTINCT FROM 'number' OR coalesce(item->>'quantity','') !~ '^([1-9]|10)$'
   THEN RAISE EXCEPTION 'TRAINING_INVALID_INPUT' USING ERRCODE='22023'; END IF;
   product_id:=item->>'product'; qty:=(item->>'quantity')::integer;
   cents:=CASE product_id WHEN 'calabresa' THEN 4000 WHEN 'frango' THEN 4200 WHEN 'meio-a-meio' THEN 4200 ELSE NULL END;
   IF cents IS NULL THEN RAISE EXCEPTION 'TRAINING_INVALID_PRODUCT' USING ERRCODE='22023'; END IF;
   prepared:=prepared||jsonb_build_array(jsonb_build_object('product',product_id,'quantity',qty,'unit_cents',cents));
  END LOOP;
  IF action='training_quote' THEN
   RETURN jsonb_build_object('unit_price',cents::numeric/100,'line_total',cents::numeric*qty/100);
  END IF;
  -- All items are validated first; one receipt and one order for the full cart.
  SELECT * INTO o FROM neroxa_preacceptance.training_orders t WHERE t.contract_id=cid AND t.request_id=rid;
  IF FOUND THEN
   IF o.items IS DISTINCT FROM prepared THEN RAISE EXCEPTION 'TRAINING_REQUEST_CONFLICT' USING ERRCODE='22023'; END IF;
  ELSE
   SELECT coalesce(max(t.number),0)+1 INTO num FROM neroxa_preacceptance.training_orders t WHERE t.contract_id=cid;
   IF num>100 THEN RAISE EXCEPTION 'TRAINING_LIMIT' USING ERRCODE='22023'; END IF;
   INSERT INTO neroxa_preacceptance.training_orders(contract_id,request_id,number,items)
   VALUES(cid,rid,num,prepared);
  END IF;
 ELSIF action='training_advance' THEN
  IF payload-ARRAY['order_id','expected_status','next_status']<>'{}'::jsonb OR coalesce(payload->>'order_id','') !~ '^[0-9a-fA-F-]{36}$'
  THEN RAISE EXCEPTION 'TRAINING_INVALID_INPUT' USING ERRCODE='22023'; END IF;
  SELECT * INTO o FROM neroxa_preacceptance.training_orders t WHERE t.id=(payload->>'order_id')::uuid AND t.contract_id=cid FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'TRAINING_ACCESS_DENIED' USING ERRCODE='42501'; END IF;
  next_status:=payload->>'next_status';
  IF o.status IS DISTINCT FROM payload->>'expected_status' THEN RAISE EXCEPTION 'TRAINING_VERSION_CONFLICT' USING ERRCODE='PT409'; END IF;
  IF NOT coalesce((o.status,next_status) IN (('RECEIVED','CONFIRMED'),('CONFIRMED','PREPARING'),('PREPARING','READY'),('RECEIVED','CANCELLED'),('CONFIRMED','CANCELLED'),('PREPARING','CANCELLED')),false)
  THEN RAISE EXCEPTION 'TRAINING_TRANSITION_DENIED' USING ERRCODE='42501'; END IF;
  UPDATE neroxa_preacceptance.training_orders SET status=next_status,updated_at=clock_timestamp() WHERE id=o.id AND contract_id=cid;
 ELSIF action NOT IN ('training_snapshot','training_tv') OR payload<>'{}'::jsonb THEN
  RAISE EXCEPTION 'TRAINING_ACTION_DENIED' USING ERRCODE='42501';
 END IF;
 IF action='training_tv' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('number',t.number,'status',t.status) ORDER BY t.number),'[]'::jsonb) INTO rows
  FROM neroxa_preacceptance.training_orders t WHERE t.contract_id=cid AND t.status IN ('CONFIRMED','PREPARING','READY');
 ELSE
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',t.id,'number',t.number,'items',t.items,'status',t.status) ORDER BY t.number),'[]'::jsonb) INTO rows
  FROM neroxa_preacceptance.training_orders t WHERE t.contract_id=cid;
 END IF;
 RETURN jsonb_build_object('mode','TRAINING_ONLY','contract_id',cid,'instance_id',iid,'orders',rows,'billing',false,'assist_enabled',(SELECT (terms->'scope')?'assist_textual' FROM neroxa_preacceptance.reservations WHERE contract_id=cid),'expires_at',(SELECT expires_at FROM neroxa_preacceptance.training_windows WHERE contract_id=cid));
END $training$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA neroxa_preacceptance FROM PUBLIC,anon,authenticated,service_role;
-- No live order, checkout, stock, customer, payment, membership or domain operation.
