DO $$
DECLARE custom_id uuid; legacy_id uuid; session_id uuid; subs bigint; bills bigint;
BEGIN
 SELECT id INTO STRICT custom_id FROM public.neroxa_plans WHERE slug='food-personalizado' AND NOT active;
 SELECT id INTO STRICT legacy_id FROM public.neroxa_plans WHERE slug='essencial-neroxa-food';
 SELECT count(*) INTO subs FROM public.neroxa_subscriptions;
 SELECT count(*) INTO bills FROM public.neroxa_billing_records;
 IF EXISTS(SELECT snapshot FROM catalog_before EXCEPT SELECT to_jsonb(p) FROM public.neroxa_plans p) THEN
  RAISE EXCEPTION 'existing catalog changed';
 END IF;
 IF (SELECT count(*) FROM public.neroxa_plans)<>(SELECT count(*)+1 FROM catalog_before) THEN
  RAISE EXCEPTION 'unexpected catalog size';
 END IF;
 BEGIN
  INSERT INTO public.neroxa_checkout_sessions(plan_id,amount) VALUES(custom_id,249.80);
  RAISE EXCEPTION 'inactive custom checkout passed' USING ERRCODE='P0002';
 EXCEPTION WHEN check_violation THEN IF SQLERRM<>'CUSTOM_CHECKOUT_REQUIRES_NEGOTIATION' THEN RAISE; END IF; END;
 -- Simulate future release for negotiation only inside this rollback.
 UPDATE public.neroxa_plans SET active=true WHERE id=custom_id;
 BEGIN
  INSERT INTO public.neroxa_checkout_sessions(plan_id,amount) VALUES(custom_id,249.80);
  RAISE EXCEPTION 'active custom checkout passed' USING ERRCODE='P0002';
 EXCEPTION WHEN check_violation THEN IF SQLERRM<>'CUSTOM_CHECKOUT_REQUIRES_NEGOTIATION' THEN RAISE; END IF; END;
 INSERT INTO public.neroxa_checkout_sessions(plan_id,amount) VALUES(legacy_id,229.80) RETURNING id INTO session_id;
 BEGIN
  UPDATE public.neroxa_checkout_sessions SET plan_id=custom_id WHERE id=session_id;
  RAISE EXCEPTION 'checkout reassignment passed' USING ERRCODE='P0002';
 EXCEPTION WHEN check_violation THEN IF SQLERRM<>'CUSTOM_CHECKOUT_REQUIRES_NEGOTIATION' THEN RAISE; END IF; END;
 IF EXISTS(SELECT 1 FROM public.neroxa_checkout_sessions WHERE plan_id=custom_id)
 OR (SELECT count(*) FROM public.neroxa_subscriptions)<>subs
 OR (SELECT count(*) FROM public.neroxa_billing_records)<>bills THEN
  RAISE EXCEPTION 'unexpected financial record';
 END IF;
END $$;
ROLLBACK;
\echo PROMISSAO_CATALOG_ISOLATION_REVIEW_PASS
