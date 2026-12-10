-- Candidate issuance in the same disposable database used by reconciliation tests.
-- Not a migration, provider integration, or production endpoint.
\set ON_ERROR_STOP on
DO $$
BEGIN
  IF current_database() <> 'neroxa_first_payment_fixture' THEN
    RAISE EXCEPTION 'Not the isolated fixture database';
  END IF;
END;
$$;

-- The organization comes from an authorized server context in this fixture.
-- The clock and collector are synthetic; real identity and provider configuration
-- must be established at the server boundary, not supplied by a browser.
CREATE FUNCTION fixture_reconciliation.issue_initial_intent(
  p_invoice uuid, p_authorized_org uuid, p_fixture_now timestamptz
) RETURNS uuid
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
  b public.neroxa_billing_records%rowtype;
  s public.neroxa_subscriptions%rowtype;
  c public.neroxa_contracts%rowtype;
  p public.neroxa_proposals%rowtype;
  t fixture_reconciliation.intents%rowtype;
  result uuid;
BEGIN
  IF NOT public.neroxa_has_platform_role(ARRAY['SUPER_ADMIN'::public.neroxa_platform_role]) THEN
    RAISE EXCEPTION 'fixture actor denied';
  END IF;
  IF p_authorized_org IS NULL OR p_fixture_now IS NULL OR NOT isfinite(p_fixture_now) THEN
    RAISE EXCEPTION 'invalid fixture context';
  END IF;
  SELECT * INTO b FROM public.neroxa_billing_records WHERE id=p_invoice
    AND organization_id=p_authorized_org FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'invoice not available'; END IF;
  SELECT * INTO STRICT s FROM public.neroxa_subscriptions WHERE id=b.subscription_id FOR UPDATE;
  SELECT * INTO STRICT c FROM public.neroxa_contracts WHERE id=s.contract_id FOR SHARE;
  SELECT * INTO STRICT p FROM public.neroxa_proposals WHERE id=c.proposal_id FOR SHARE;

  IF b.status IS DISTINCT FROM 'PENDING' OR b.gateway_payment_id IS NOT NULL
     OR s.status IS DISTINCT FROM 'TRIAL'
     OR s.organization_id IS DISTINCT FROM p_authorized_org
     OR c.client_id IS DISTINCT FROM p_authorized_org
     OR c.plan_id IS DISTINCT FROM s.plan_id
     OR c.status IS DISTINCT FROM 'ACTIVE'
     OR c.signature_status IS DISTINCT FROM 'SIGNED'
     OR c.commercial_model IS DISTINCT FROM 'SUBSCRIPTION'
     OR c.billing_period IS DISTINCT FROM 'MONTHLY'
     OR c.currency IS DISTINCT FROM 'BRL'
     OR c.system_id IS NULL
     OR p.status IS DISTINCT FROM 'ACCEPTED'
     OR p.client_id IS DISTINCT FROM c.client_id
     OR p.plan_id IS DISTINCT FROM c.plan_id
     OR p.system_id IS DISTINCT FROM c.system_id
     OR p.commercial_model IS DISTINCT FROM c.commercial_model
     OR p.billing_period IS DISTINCT FROM c.billing_period
     OR p.currency IS DISTINCT FROM c.currency
     OR p.setup_value IS DISTINCT FROM c.setup_value
     OR p.recurring_value IS DISTINCT FROM c.recurring_value
     OR coalesce(p.maintenance_value,0) <> 0 OR coalesce(c.maintenance_value,0) <> 0
     OR c.recurring_value IS NULL OR c.recurring_value <= 0
     OR c.recurring_value::text = 'NaN' OR c.setup_value::text = 'NaN'
     OR c.setup_value < 0
     OR s.price IS DISTINCT FROM c.recurring_value
     OR b.amount IS DISTINCT FROM c.setup_value + c.recurring_value
     OR EXISTS (SELECT 1 FROM public.neroxa_billing_records other
          WHERE other.subscription_id=s.id AND other.id<>b.id) THEN
    RAISE EXCEPTION 'invoice not eligible for initial checkout';
  END IF;

  SELECT * INTO t FROM fixture_reconciliation.intents WHERE invoice_id=b.id;
  IF FOUND THEN
    IF t.organization_id IS DISTINCT FROM b.organization_id
       OR t.subscription_id IS DISTINCT FROM s.id
       OR t.contract_id IS DISTINCT FROM c.id
       OR t.amount IS DISTINCT FROM b.amount
       OR t.currency IS DISTINCT FROM c.currency
       OR t.environment IS DISTINCT FROM 'TEST'
       OR t.collector IS DISTINCT FROM 'fixture-collector'
       OR p_fixture_now < t.issued_at OR p_fixture_now >= t.expires_at THEN
      RAISE EXCEPTION 'existing intent requires review';
    END IF;
    RETURN t.id;
  END IF;

  INSERT INTO fixture_reconciliation.intents(
    invoice_id,organization_id,subscription_id,contract_id,amount,currency,
    environment,collector,reference,issued_at,expires_at
  ) VALUES(
    b.id,b.organization_id,s.id,c.id,b.amount,c.currency,'TEST','fixture-collector',
    'neroxa_contract_v1:' || gen_random_uuid()::text,p_fixture_now,p_fixture_now + interval '2 hours'
  ) RETURNING id INTO result;
  RETURN result;
END;
$$;
REVOKE ALL ON FUNCTION fixture_reconciliation.issue_initial_intent(uuid,uuid,timestamptz) FROM PUBLIC;

-- Use the actual issuance function in the end-to-end test rather than
-- constructing a payment intent directly.
CREATE FUNCTION fixture_reconciliation.make_invoice(setup numeric, monthly numeric)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
  c uuid;
  s uuid;
  b uuid;
BEGIN
  c := public.fixture_contract(setup,monthly);
  s := public.activate_neroxa_contract_and_subscription(c);
  SELECT id INTO STRICT b FROM public.neroxa_billing_records WHERE subscription_id=s;
  RETURN b;
END;
$$;
REVOKE ALL ON FUNCTION fixture_reconciliation.make_invoice(numeric,numeric) FROM PUBLIC;
