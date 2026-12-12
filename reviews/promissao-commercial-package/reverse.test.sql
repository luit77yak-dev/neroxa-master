-- Disposable database only, committed closed installation was reversed.
DO $verify$
BEGIN
 IF EXISTS(SELECT 1 FROM catalog_before b WHERE NOT EXISTS(SELECT 1 FROM public.neroxa_plans p WHERE to_jsonb(p)=b.snapshot))
 OR (SELECT count(*) FROM public.neroxa_plans)<>(SELECT count(*) FROM catalog_before)
 OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions)
 OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
 OR EXISTS(SELECT 1 FROM public.neroxa_system_instances)
 OR (SELECT count(*) FROM public.neroxa_proposals)<>2 OR (SELECT count(*) FROM public.neroxa_contracts)<>2
 OR (SELECT count(*) FROM public.neroxa_system_domains)<>1
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_system_domains WHERE domain='food.neroxa.ia.br')
 OR to_regnamespace('neroxa_preacceptance') IS NOT NULL
 OR to_regprocedure('public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)') IS NOT NULL
 THEN RAISE EXCEPTION 'POST_COMMIT_REVERSAL_MISMATCH'; END IF;
END $verify$;
\echo PROMISSAO_POST_COMMIT_REVERSAL_PASS
