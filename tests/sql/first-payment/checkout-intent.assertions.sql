\set ON_ERROR_STOP on
-- Exercise issuance -> provider response -> reconciliation without network calls.
DO $$
DECLARE
  b uuid;
  org uuid;
  i uuid;
  c uuid;
  s uuid;
  v_case record;
  v_time timestamptz := '2026-12-10 12:00:00+00';
BEGIN
  PERFORM set_config('neroxa.fixture.role','SUPER_ADMIN',true);
  FOR v_case IN SELECT * FROM (VALUES
    (149.90,79.90,229.80),
    (249.90,149.90,399.80),
    (499.90,249.90,749.80),
    (0.00,79.90,79.90)
  ) AS cases(setup,monthly,total)
  LOOP
    b := fixture_reconciliation.make_invoice(v_case.setup,v_case.monthly);
    SELECT organization_id,subscription_id INTO org,s FROM public.neroxa_billing_records WHERE id=b;
    i := fixture_reconciliation.issue_initial_intent(b,org,v_time);
    IF fixture_reconciliation.issue_initial_intent(b,org,v_time + interval '1 minute')
       IS DISTINCT FROM i THEN RAISE EXCEPTION 'duplicate issuance'; END IF;
    IF NOT EXISTS (SELECT 1 FROM fixture_reconciliation.intents t
      WHERE t.id=i AND t.invoice_id=b AND t.organization_id=org
        AND t.amount=v_case.total AND t.expires_at=v_time + interval '2 hours')
      THEN RAISE EXCEPTION 'invalid issued intent'; END IF;
    IF fixture_reconciliation.pay(i,'issued-payment-'||i::text,v_case.total)
       IS DISTINCT FROM 'RECORDED' THEN RAISE EXCEPTION 'payment rejected'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.neroxa_subscriptions sub
      JOIN public.neroxa_billing_records bill ON bill.subscription_id=sub.id
      WHERE sub.id=s AND bill.id=b AND bill.status='PAID'
      AND bill.amount=v_case.total AND sub.price=v_case.monthly)
      THEN RAISE EXCEPTION 'financial amount changed'; END IF;
    BEGIN
      PERFORM fixture_reconciliation.issue_initial_intent(b,org,v_time);
      RAISE EXCEPTION 'expected rejection';
    EXCEPTION WHEN raise_exception THEN
      IF SQLERRM <> 'invoice not eligible for initial checkout' THEN RAISE; END IF;
    END;
  END LOOP;

  b := fixture_reconciliation.make_invoice(249.90,149.90);
  SELECT organization_id,subscription_id INTO org,s FROM public.neroxa_billing_records WHERE id=b;
  SELECT contract_id INTO c FROM public.neroxa_subscriptions WHERE id=s;
  BEGIN
    PERFORM fixture_reconciliation.issue_initial_intent(b,gen_random_uuid(),v_time);
    RAISE EXCEPTION 'expected rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'invoice not available' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM fixture_reconciliation.issue_initial_intent(gen_random_uuid(),org,v_time);
    RAISE EXCEPTION 'expected rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'invoice not available' THEN RAISE; END IF;
  END;
  PERFORM set_config('neroxa.fixture.role','SUPPORT',true);
  BEGIN
    PERFORM fixture_reconciliation.issue_initial_intent(b,org,v_time);
    RAISE EXCEPTION 'expected rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'fixture actor denied' THEN RAISE; END IF;
  END;
  PERFORM set_config('neroxa.fixture.role','SUPER_ADMIN',true);
  UPDATE public.neroxa_billing_records SET amount=149.90 WHERE id=b;
  BEGIN
    PERFORM fixture_reconciliation.issue_initial_intent(b,org,v_time);
    RAISE EXCEPTION 'expected rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'invoice not eligible for initial checkout' THEN RAISE; END IF;
  END;
  UPDATE public.neroxa_billing_records SET amount=399.80 WHERE id=b;
  UPDATE public.neroxa_contracts SET signature_status='NOT_SENT' WHERE id=c;
  BEGIN
    PERFORM fixture_reconciliation.issue_initial_intent(b,org,v_time);
    RAISE EXCEPTION 'expected rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'invoice not eligible for initial checkout' THEN RAISE; END IF;
  END;
  UPDATE public.neroxa_contracts SET signature_status='SIGNED' WHERE id=c;
  UPDATE public.neroxa_proposals SET setup_value=299.90 WHERE id=
    (SELECT proposal_id FROM public.neroxa_contracts WHERE id=c);
  BEGIN
    PERFORM fixture_reconciliation.issue_initial_intent(b,org,v_time);
    RAISE EXCEPTION 'expected rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'invoice not eligible for initial checkout' THEN RAISE; END IF;
  END;
  UPDATE public.neroxa_proposals SET setup_value=249.90 WHERE id=
    (SELECT proposal_id FROM public.neroxa_contracts WHERE id=c);
  IF EXISTS(SELECT 1 FROM fixture_reconciliation.intents t WHERE t.invoice_id=b) THEN
    RAISE EXCEPTION 'rejected issuance created an intent';
  END IF;
  i := fixture_reconciliation.issue_initial_intent(b,org,v_time);
  BEGIN
    PERFORM fixture_reconciliation.issue_initial_intent(b,org,v_time + interval '2 hours');
    RAISE EXCEPTION 'expected rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'existing intent requires review' THEN RAISE; END IF;
  END;
  IF (SELECT count(*) FROM fixture_reconciliation.intents t WHERE t.invoice_id=b) <> 1
     THEN RAISE EXCEPTION 'expired intent was replaced'; END IF;
END;
$$;
SELECT 'PASS: 4 end-to-end checkout cases and 7 rejected issuance scenarios' AS result;
