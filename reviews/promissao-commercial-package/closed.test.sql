-- Only the disposable CI database. The package transaction is still open.
DO $check$
DECLARE r record;
BEGIN
 IF EXISTS(SELECT 1 FROM catalog_before b WHERE NOT EXISTS(SELECT 1 FROM public.neroxa_plans p WHERE to_jsonb(p)=b.snapshot))
 OR (SELECT count(*) FROM public.neroxa_plans)<>(SELECT count(*)+1 FROM catalog_before)
 OR (SELECT count(*) FROM public.neroxa_proposals)<>2
 OR (SELECT count(*) FROM public.neroxa_contracts)<>2
 OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions)
 OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
 OR EXISTS(SELECT 1 FROM public.neroxa_system_instances)
 OR EXISTS(SELECT 1 FROM public.neroxa_provisioning_jobs)
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.training_windows)
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.training_orders)
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.instrument_registration_approvals)
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.signature_authorizations)
 OR NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='neroxa_preacceptance.signature_authorizations'::regclass AND relrowsecurity)
 OR has_table_privilege('authenticated','neroxa_preacceptance.signature_authorizations','INSERT,UPDATE,DELETE')
 OR has_function_privilege('service_role','neroxa_preacceptance.signature_authorized(uuid,jsonb,text,text,text,boolean)','EXECUTE')
 OR NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='neroxa_preacceptance.instrument_registration_approvals'::regclass AND relrowsecurity)
 OR has_function_privilege('authenticated','public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)','EXECUTE')
 OR has_function_privilege('anon','public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)','EXECUTE')
 OR has_function_privilege('service_role','public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)','EXECUTE')
 OR has_function_privilege('service_role','neroxa_preacceptance.training_dispatch(uuid,text,jsonb)','EXECUTE')
 OR has_function_privilege('authenticated','neroxa_preacceptance.open_training(uuid,uuid,uuid,timestamptz)','EXECUTE')
 OR (SELECT count(*) FROM public.neroxa_system_domains)<>1
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_system_domains WHERE domain='food.neroxa.ia.br')
 THEN RAISE EXCEPTION 'LEGACY_STATE_CHANGED'; END IF;
 BEGIN
  INSERT INTO public.neroxa_checkout_sessions(plan_id,amount)
  SELECT id,0 FROM public.neroxa_plans WHERE slug='food-personalizado';
  RAISE EXCEPTION 'CUSTOM_CHECKOUT_NOT_BLOCKED' USING ERRCODE='P0002';
 EXCEPTION WHEN check_violation THEN
  IF SQLERRM<>'CUSTOM_CHECKOUT_REQUIRES_NEGOTIATION' THEN RAISE; END IF;
 END;
 IF (SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND table_name IN ('neroxa_proposals','neroxa_contracts') AND column_name IN ('custom_scope','custom_scope_version'))<>4
 THEN RAISE EXCEPTION 'SCOPE_COLUMNS_MISSING'; END IF;
END $check$;
ROLLBACK;
DO $rollback_check$
BEGIN
 IF to_regnamespace('neroxa_preacceptance') IS NOT NULL
 OR to_regprocedure('public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)') IS NOT NULL
 OR to_regprocedure('public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)') IS NOT NULL
 OR EXISTS(SELECT 1 FROM public.neroxa_plans WHERE slug='food-personalizado')
 OR EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name IN ('neroxa_proposals','neroxa_contracts') AND column_name IN ('custom_scope','custom_scope_version'))
 OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions)
 OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
 THEN RAISE EXCEPTION 'ROLLBACK_INCOMPLETE'; END IF;
END $rollback_check$;
\echo PROMISSAO_COMMERCIAL_CLOSED_PACKAGE_PASS
