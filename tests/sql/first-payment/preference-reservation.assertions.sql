\set ON_ERROR_STOP on
DO $$
DECLARE
  b uuid;
  org uuid;
  claim jsonb;
  ref text;
  now_at timestamptz := '2026-12-10 12:00:00+00';
  url text := 'https://sandbox.mercadopago.com.br/checkout/fixture-a';
BEGIN
  PERFORM set_config('neroxa.fixture.role','SUPER_ADMIN',true);
  b := fixture_reconciliation.make_invoice(249.90,149.90);
  SELECT organization_id INTO org FROM public.neroxa_billing_records WHERE id=b;
  claim := fixture_reconciliation.reserve_preference(b,org,now_at);
  ref := claim#>>'{claim,reference}';
  IF claim->>'state' IS DISTINCT FROM 'CLAIMED'
     OR ref IS NULL OR ref !~ '^neroxa_contract_v1:[0-9a-f-]{36}$'
     OR claim#>>'{claim,amountCents}' IS DISTINCT FROM '39980'
     OR claim#>>'{claim,monthlyCents}' IS DISTINCT FROM '14990'
     OR claim#>>'{claim,setupCents}' IS DISTINCT FROM '24990' THEN
    RAISE EXCEPTION 'invalid reservation';
  END IF;
  IF fixture_reconciliation.reserve_preference(b,org,now_at)->>'state' IS DISTINCT FROM 'BLOCKED'
    THEN RAISE EXCEPTION 'second claim granted'; END IF;
  BEGIN
    PERFORM fixture_reconciliation.save_preference(ref,'provider-a','https://fixture.invalid/checkout/a');
    RAISE EXCEPTION 'expected rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'invalid fixture preference' THEN RAISE; END IF;
  END;
  PERFORM fixture_reconciliation.save_preference(ref,'provider-a',url);
  PERFORM fixture_reconciliation.save_preference(ref,'provider-a',url);
  PERFORM fixture_reconciliation.mark_preference_uncertain(ref);
  claim := fixture_reconciliation.reserve_preference(b,org,now_at);
  IF claim->>'state' IS DISTINCT FROM 'READY' OR claim->>'checkoutUrl' IS DISTINCT FROM url THEN
    RAISE EXCEPTION 'ready result lost';
  END IF;
  BEGIN
    PERFORM fixture_reconciliation.save_preference(ref,'provider-other',url);
    RAISE EXCEPTION 'expected rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'preference requires review' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM fixture_reconciliation.reserve_preference(b,gen_random_uuid(),now_at);
    RAISE EXCEPTION 'expected rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'invoice not available' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM fixture_reconciliation.reserve_preference(b,org,now_at + interval '2 hours');
    RAISE EXCEPTION 'expected rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'existing intent requires review' THEN RAISE; END IF;
  END;

  b := fixture_reconciliation.make_invoice(0,79.90);
  SELECT organization_id INTO org FROM public.neroxa_billing_records WHERE id=b;
  claim := fixture_reconciliation.reserve_preference(b,org,now_at);
  ref := claim#>>'{claim,reference}';
  IF claim#>>'{claim,amountCents}' IS DISTINCT FROM '7990'
    THEN RAISE EXCEPTION 'free setup changed total'; END IF;
  PERFORM fixture_reconciliation.mark_preference_uncertain(ref);
  IF fixture_reconciliation.reserve_preference(b,org,now_at)->>'state' IS DISTINCT FROM 'BLOCKED'
    THEN RAISE EXCEPTION 'uncertain creation retried'; END IF;
  BEGIN
    PERFORM fixture_reconciliation.save_preference(ref,'provider-b',url);
    RAISE EXCEPTION 'expected rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'preference requires review' THEN RAISE; END IF;
  END;
  IF NOT EXISTS(SELECT 1 FROM fixture_reconciliation.preferences r JOIN fixture_reconciliation.intents t
    ON t.id=r.intent_id WHERE t.reference=ref AND r.state='UNCERTAIN' AND r.provider_id IS NULL)
    THEN RAISE EXCEPTION 'uncertain state lost'; END IF;
END;
$$;
SELECT 'PASS: reservation lifecycle, authorization, expiry and uncertain outcome' AS result;
