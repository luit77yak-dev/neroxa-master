DO $closed_final$
DECLARE r record;
BEGIN
 IF (SELECT count(*) FROM public.neroxa_plans WHERE slug='food-personalizado'
     AND NOT active AND price_monthly=0 AND setup_price=0 AND gateway_provider IS NULL
     AND gateway_plan_id IS NULL AND gateway_status='NOT_CONFIGURED') <> 1
 OR (SELECT count(*) FROM public.neroxa_plans WHERE active
     AND slug IN ('essencial-neroxa-food','profissional','premium')) <> 3
 THEN RAISE EXCEPTION 'PROPOSAL_ONLY_CATALOG_NOT_CLOSED'; END IF;

 FOR r IN SELECT oid,relname,relowner,relacl,relrowsecurity FROM pg_class
   WHERE relnamespace='neroxa_preacceptance'::regnamespace AND relkind='r'
 LOOP
  IF NOT r.relrowsecurity OR r.relowner<>'postgres'::regrole
   OR EXISTS (SELECT 1 FROM aclexplode(coalesce(r.relacl,acldefault('r',r.relowner))) a
              WHERE a.grantee<>r.relowner)
  THEN RAISE EXCEPTION 'PROPOSAL_ONLY_TABLE_BOUNDARY: %',r.relname; END IF;
  EXECUTE format('SELECT EXISTS (SELECT 1 FROM neroxa_preacceptance.%I)',r.relname) INTO STRICT r;
  IF r.exists THEN RAISE EXCEPTION 'PROPOSAL_ONLY_TABLE_NOT_EMPTY'; END IF;
 END LOOP;

 IF EXISTS (
  SELECT 1 FROM pg_proc p
  WHERE (p.pronamespace='neroxa_preacceptance'::regnamespace
    OR p.oid IN ('public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)'::regprocedure,
                 'public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)'::regprocedure))
   AND (p.proowner<>'postgres'::regrole OR
    NOT coalesce(p.proconfig @> ARRAY['search_path=""'],false) OR EXISTS (
     SELECT 1 FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
     WHERE a.grantee<>p.proowner))
 ) OR EXISTS (
  SELECT 1 FROM pg_namespace n CROSS JOIN LATERAL aclexplode(coalesce(n.nspacl,acldefault('n',n.nspowner))) a
  WHERE n.nspname='neroxa_preacceptance' AND (a.grantee<>n.nspowner OR n.nspowner<>'postgres'::regrole)
 ) THEN RAISE EXCEPTION 'PROPOSAL_ONLY_RUNTIME_ACL'; END IF;

 IF (SELECT count(*) FROM (VALUES
   ('neroxa_plans','a_proposal_stage_plan_fence','proposal_stage_plan_fence'),
   ('neroxa_contracts','a_proposal_stage_contract_fence','proposal_stage_later_fence'),
   ('neroxa_subscriptions','a_proposal_stage_subscription_fence','proposal_stage_later_fence'),
   ('neroxa_system_instances','a_proposal_stage_instance_fence','proposal_stage_later_fence'),
   ('neroxa_proposals','a_proposal_stage_write_fence','proposal_stage_write_fence')
  ) v(rel,trigger_name,fn)
  JOIN pg_trigger t ON t.tgrelid=to_regclass('public.'||v.rel) AND t.tgname=v.trigger_name
  JOIN pg_proc p ON p.oid=t.tgfoid AND p.proname=v.fn AND p.pronamespace='neroxa_preacceptance'::regnamespace
  WHERE t.tgenabled='O' AND NOT t.tgisinternal) <> 5
  OR NOT EXISTS (
   SELECT 1 FROM pg_trigger t WHERE t.tgrelid='public.neroxa_proposals'::regclass
    AND t.tgname='a_proposal_stage_write_fence'
    AND encode(t.tgargs,'hex')=(SELECT encode(convert_to(id::text,'UTF8'),'hex')||'00'
      FROM public.neroxa_plans WHERE slug='food-personalizado'))
 THEN RAISE EXCEPTION 'PROPOSAL_ONLY_FENCE_MISSING'; END IF;
END $closed_final$;
