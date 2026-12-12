-- These are synthetic identity claims; not an authenticated real customer.
\set cid '70000000-0000-4000-8000-000000000001'
BEGIN;
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000001',true),set_config('fixture.session','20000000-0000-4000-8000-000000000001',true);
DO $$
DECLARE c uuid:='70000000-0000-4000-8000-000000000001'; w timestamptz:=clock_timestamp()+interval '1 day';
BEGIN
 -- Early legacy activation and unsigned contracts must fail.
 BEGIN PERFORM public.activate_neroxa_contract_and_subscription(c); RAISE EXCEPTION 'early legacy activation passed' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE public.neroxa_contracts SET signature_status='PENDING_CUSTOMER' WHERE id=c; PERFORM neroxa_preacceptance.prepare(c,w); RAISE EXCEPTION 'unsigned accepted' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'SIGNED_CUSTOM_TERMS_REQUIRED' THEN RAISE; END IF; END;
 PERFORM neroxa_preacceptance.prepare(c,w);
 PERFORM neroxa_preacceptance.prepare(c,w);
 IF (SELECT count(*) FROM neroxa_preacceptance.reservations)<>1 OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions) OR EXISTS(SELECT 1 FROM public.neroxa_billing_records) THEN RAISE EXCEPTION 'Reservation charged or duplicated'; END IF;
 BEGIN PERFORM neroxa_preacceptance.start_billing(c); RAISE EXCEPTION 'early billing passed' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'ACCEPTANCE_REQUIRED' THEN RAISE; END IF; END;
 PERFORM neroxa_preacceptance.mark_ready(c,repeat('a',64));
 BEGIN PERFORM neroxa_preacceptance.accept(c,1,repeat('a',64),true); RAISE EXCEPTION 'platform accepted for customer' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000003',true),set_config('fixture.session','20000000-0000-4000-8000-000000000003',true);
DO $$ BEGIN
 BEGIN PERFORM neroxa_preacceptance.accept('70000000-0000-4000-8000-000000000001',1,repeat('a',64),true); RAISE EXCEPTION 'foreign tenant accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000004',true),set_config('fixture.session','20000000-0000-4000-8000-000000000004',true);
DO $$ BEGIN
 BEGIN PERFORM neroxa_preacceptance.accept('70000000-0000-4000-8000-000000000001',1,repeat('a',64),true); RAISE EXCEPTION 'operator accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000002',true),set_config('fixture.session','20000000-0000-4000-8000-000000000002',true);
DO $$
DECLARE c uuid:='70000000-0000-4000-8000-000000000001';
BEGIN
 BEGIN PERFORM neroxa_preacceptance.accept(c,2,repeat('a',64),true); RAISE EXCEPTION 'wrong contract version accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.accept(c,1,repeat('b',64),true); RAISE EXCEPTION 'wrong evidence accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.accept(c,1,repeat('a',64),false); RAISE EXCEPTION 'implicit acceptance accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE auth.sessions SET not_after=now()-interval '1 minute' WHERE user_id=auth.uid(); PERFORM neroxa_preacceptance.accept(c,1,repeat('a',64),true); RAISE EXCEPTION 'expired session accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE neroxa_preacceptance.reservations SET expires_at=now()-interval '1 minute' WHERE contract_id=c; PERFORM neroxa_preacceptance.accept(c,1,repeat('a',64),true); RAISE EXCEPTION 'expired preview accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM neroxa_preacceptance.accept(c,1,repeat('a',64),true);
 PERFORM neroxa_preacceptance.accept(c,1,repeat('a',64),true);
 IF EXISTS(SELECT 1 FROM public.neroxa_billing_records) OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions) THEN RAISE EXCEPTION 'Acceptance alone charged'; END IF;
END $$;
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000001',true),set_config('fixture.session','20000000-0000-4000-8000-000000000001',true);
DO $$
DECLARE c uuid:='70000000-0000-4000-8000-000000000001'; sid uuid; legacy uuid;
BEGIN
 BEGIN PERFORM public.activate_neroxa_contract_and_subscription(c); RAISE EXCEPTION 'legacy bypass after acceptance' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.revoke(c); PERFORM neroxa_preacceptance.start_billing(c); RAISE EXCEPTION 'revoked billing passed' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'ACCEPTANCE_REQUIRED' THEN RAISE; END IF; END;
 BEGIN UPDATE neroxa_preacceptance.reservations SET accepted_at=now()-interval '1 day' WHERE contract_id=c; PERFORM neroxa_preacceptance.start_billing(c); RAISE EXCEPTION 'silent date shift' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'ACCEPTANCE_DATE_RECONCILIATION_REQUIRED' THEN RAISE; END IF; END;
 sid:=neroxa_preacceptance.start_billing(c);
 IF sid IS DISTINCT FROM neroxa_preacceptance.start_billing(c) OR (SELECT count(*) FROM public.neroxa_subscriptions WHERE contract_id=c)<>1 OR (SELECT count(*) FROM public.neroxa_billing_records WHERE subscription_id=sid)<>1 THEN RAISE EXCEPTION 'billing replay failed'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_billing_records WHERE subscription_id=sid AND amount=99.90 AND status='PENDING' AND paid_at IS NULL AND due_date=current_date) OR NOT EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE id=sid AND status='TRIAL') THEN RAISE EXCEPTION 'payment or amount mismatch'; END IF;
 legacy:=public.activate_neroxa_contract_and_subscription('70000000-0000-4000-8000-000000000002');
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_billing_records WHERE subscription_id=legacy AND amount=79.90 AND status='PENDING') THEN RAISE EXCEPTION 'legacy plan broken'; END IF;
 IF has_schema_privilege('authenticated','neroxa_preacceptance','USAGE') OR has_function_privilege('authenticated','neroxa_preacceptance.accept(uuid,integer,text,boolean)','EXECUTE') OR has_function_privilege('anon','neroxa_preacceptance.start_billing(uuid)','EXECUTE') THEN RAISE EXCEPTION 'browser grant'; END IF;
END $$;
COMMIT;
\echo PROMISSAO_PREACCEPTANCE_BILLING_REVIEW_PASS
