\set ON_ERROR_STOP on
-- Local synthetic data only.
CREATE FUNCTION fixture_reconciliation.pay(i uuid, payment text, amount numeric DEFAULT 399.80,
  currency text DEFAULT 'BRL', environment text DEFAULT 'TEST',
  status text DEFAULT 'APPROVED', approved timestamptz DEFAULT '2026-12-10 13:00:00+00')
RETURNS text LANGUAGE sql AS $$
  SELECT fixture_reconciliation.reconcile_initial(i,payment,reference,amount,currency,
    environment,'fixture-collector',status,approved)
  FROM fixture_reconciliation.intents WHERE id=i
$$;
REVOKE ALL ON FUNCTION fixture_reconciliation.pay(uuid,text,numeric,text,text,text,timestamptz) FROM PUBLIC;

DO $$
DECLARE
  i uuid;
  j uuid;
  r text;
  v_start date;
  v_end date;
  v_sub uuid;
  v_bill uuid;
  v_case record;
BEGIN
  PERFORM set_config('neroxa.fixture.role','SUPER_ADMIN',true);
  i := fixture_reconciliation.make_intent();
  SELECT subscription_id,invoice_id INTO v_sub,v_bill FROM fixture_reconciliation.intents WHERE id=i;
  SELECT current_period_start,current_period_end INTO v_start,v_end FROM public.neroxa_subscriptions WHERE id=v_sub;
  IF fixture_reconciliation.pay(i,'payment-a',399.80,'BRL','TEST','PENDING') <> 'REVIEW_NON_APPROVED'
     THEN RAISE EXCEPTION 'pending payment incorrectly accepted'; END IF;
  IF EXISTS(SELECT 1 FROM fixture_reconciliation.receipts WHERE intent_id=i) THEN
    RAISE EXCEPTION 'pending payment wrote receipt'; END IF;
  IF fixture_reconciliation.pay(i,'payment-a') <> 'RECORDED'
     THEN RAISE EXCEPTION 'valid payment rejected'; END IF;
  IF fixture_reconciliation.pay(i,'payment-a') <> 'ALREADY_RECORDED'
     THEN RAISE EXCEPTION 'replay not idempotent'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.neroxa_billing_records WHERE id=v_bill AND status='PAID'
    AND amount=399.80 AND gateway_payment_id='payment-a') THEN RAISE EXCEPTION 'invoice not paid'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE id=v_sub AND status='ACTIVE'
    AND price=149.90 AND current_period_start=v_start AND current_period_end=v_end)
    THEN RAISE EXCEPTION 'recurring price or dates changed'; END IF;

  BEGIN
    PERFORM fixture_reconciliation.pay(i,'different-payment');
    RAISE EXCEPTION 'expected rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'invoice already reconciled' THEN RAISE; END IF;
  END;

  j := fixture_reconciliation.make_intent();
  BEGIN
    PERFORM fixture_reconciliation.pay(j,'payment-a');
    RAISE EXCEPTION 'expected unique violation';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;
  IF EXISTS(SELECT 1 FROM fixture_reconciliation.receipts WHERE intent_id=j)
     OR NOT EXISTS(SELECT 1 FROM public.neroxa_billing_records b JOIN fixture_reconciliation.intents t
       ON t.invoice_id=b.id WHERE t.id=j AND b.status='PENDING') THEN
    RAISE EXCEPTION 'duplicate payment altered other invoice'; END IF;

  FOR v_case IN SELECT * FROM (VALUES
    ('wrong amount',149.90,'BRL','TEST','2026-12-10 13:00:00+00'::timestamptz,'provider payment mismatch'),
    ('wrong currency',399.80,'USD','TEST','2026-12-10 13:00:00+00'::timestamptz,'provider payment mismatch'),
    ('wrong environment',399.80,'BRL','LIVE','2026-12-10 13:00:00+00'::timestamptz,'provider payment mismatch'),
    ('expired',399.80,'BRL','TEST','2026-12-10 15:00:00+00'::timestamptz,'payment requires manual review'),
    ('before issuance',399.80,'BRL','TEST','2026-12-10 11:00:00+00'::timestamptz,'payment requires manual review')
  ) AS cases(kind,amount,currency,environment,approved,expected)
  LOOP
    i := fixture_reconciliation.make_intent();
    BEGIN
      PERFORM fixture_reconciliation.pay(i,'payment-'||v_case.kind,v_case.amount,v_case.currency,
        v_case.environment,'APPROVED',v_case.approved);
      RAISE EXCEPTION 'expected rejection';
    EXCEPTION WHEN raise_exception THEN
      IF SQLERRM <> v_case.expected THEN RAISE; END IF;
    END;
    IF EXISTS(SELECT 1 FROM fixture_reconciliation.receipts WHERE intent_id=i)
       OR NOT EXISTS(SELECT 1 FROM public.neroxa_billing_records b JOIN fixture_reconciliation.intents t
         ON t.invoice_id=b.id WHERE t.id=i AND b.status='PENDING')
       THEN RAISE EXCEPTION 'rejection modified invoice'; END IF;
  END LOOP;

  i := fixture_reconciliation.make_intent();
  UPDATE fixture_reconciliation.intents SET organization_id=gen_random_uuid() WHERE id=i;
  BEGIN
    PERFORM fixture_reconciliation.pay(i,'wrong-org');
    RAISE EXCEPTION 'expected rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'invoice binding mismatch' THEN RAISE; END IF;
  END;

  i := fixture_reconciliation.make_intent();
  PERFORM set_config('neroxa.fixture.role','SUPPORT',true);
  BEGIN
    PERFORM fixture_reconciliation.pay(i,'denied');
    RAISE EXCEPTION 'expected rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'fixture actor denied' THEN RAISE; END IF;
  END;
END;
$$;

-- Force a late failure after receipt and invoice writes; verify atomic rollback.
CREATE FUNCTION fixture_reconciliation.fail_activation() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.status='ACTIVE' THEN RAISE EXCEPTION 'fixture injected failure'; END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER fixture_fail_activation BEFORE UPDATE ON public.neroxa_subscriptions
FOR EACH ROW EXECUTE FUNCTION fixture_reconciliation.fail_activation();
DO $$
DECLARE i uuid;
BEGIN
  PERFORM set_config('neroxa.fixture.role','SUPER_ADMIN',true);
  i := fixture_reconciliation.make_intent();
  BEGIN
    PERFORM fixture_reconciliation.pay(i,'rollback-payment');
    RAISE EXCEPTION 'expected failure';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'fixture injected failure' THEN RAISE; END IF;
  END;
  IF EXISTS(SELECT 1 FROM fixture_reconciliation.receipts WHERE intent_id=i)
     OR NOT EXISTS(SELECT 1 FROM fixture_reconciliation.intents t
       JOIN public.neroxa_billing_records b ON b.id=t.invoice_id
       JOIN public.neroxa_subscriptions s ON s.id=t.subscription_id
       WHERE t.id=i AND b.status='PENDING' AND b.gateway_payment_id IS NULL AND s.status='TRIAL')
     THEN RAISE EXCEPTION 'partial financial write escaped rollback'; END IF;
END;
$$;
DROP TRIGGER fixture_fail_activation ON public.neroxa_subscriptions;
SELECT 'PASS: 13 reconciliation scenarios including atomic rollback' AS result;
