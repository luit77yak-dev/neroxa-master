-- Synthetic fixture only. No production migration, grants, or gateway calls.
\set ON_ERROR_STOP on
DO $$
BEGIN
  IF current_database() <> 'neroxa_first_payment_fixture' THEN
    RAISE EXCEPTION 'Not the isolated fixture database';
  END IF;
END;
$$;

CREATE SCHEMA fixture_reconciliation;
REVOKE ALL ON SCHEMA fixture_reconciliation FROM PUBLIC;

CREATE TABLE fixture_reconciliation.intents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_id uuid NOT NULL UNIQUE REFERENCES public.neroxa_billing_records(id),
  organization_id uuid NOT NULL,
  subscription_id uuid NOT NULL,
  contract_id uuid NOT NULL,
  amount numeric(12,2) NOT NULL CHECK (amount > 0),
  currency text NOT NULL CHECK (currency = 'BRL'),
  environment text NOT NULL CHECK (environment = 'TEST'),
  collector text NOT NULL CHECK (length(trim(collector)) > 0),
  reference text NOT NULL UNIQUE CHECK (length(trim(reference)) > 0),
  issued_at timestamptz NOT NULL,
  expires_at timestamptz NOT NULL CHECK (expires_at > issued_at)
);

CREATE TABLE fixture_reconciliation.receipts (
  invoice_id uuid PRIMARY KEY REFERENCES public.neroxa_billing_records(id),
  intent_id uuid NOT NULL UNIQUE REFERENCES fixture_reconciliation.intents(id),
  payment_id text NOT NULL UNIQUE CHECK (length(trim(payment_id)) > 0),
  amount numeric(12,2) NOT NULL,
  approved_at timestamptz NOT NULL
);

-- Inputs represent a trusted, authenticated provider read in this fixture.
-- Signature verification, live environment and authorization are NOT implemented.
CREATE FUNCTION fixture_reconciliation.reconcile_initial(
  p_intent uuid, p_payment text, p_reference text, p_amount numeric,
  p_currency text, p_environment text, p_collector text,
  p_status text, p_approved_at timestamptz
) RETURNS text
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
  v_intent fixture_reconciliation.intents%rowtype;
  v_bill public.neroxa_billing_records%rowtype;
  v_sub public.neroxa_subscriptions%rowtype;
  v_contract public.neroxa_contracts%rowtype;
  v_receipt fixture_reconciliation.receipts%rowtype;
BEGIN
  IF NOT public.neroxa_has_platform_role(ARRAY['SUPER_ADMIN'::public.neroxa_platform_role]) THEN
    RAISE EXCEPTION 'fixture actor denied';
  END IF;
  SELECT * INTO STRICT v_intent FROM fixture_reconciliation.intents WHERE id=p_intent FOR UPDATE;
  SELECT * INTO STRICT v_bill FROM public.neroxa_billing_records WHERE id=v_intent.invoice_id FOR UPDATE;
  SELECT * INTO STRICT v_sub FROM public.neroxa_subscriptions WHERE id=v_intent.subscription_id FOR UPDATE;
  SELECT * INTO STRICT v_contract FROM public.neroxa_contracts WHERE id=v_intent.contract_id FOR SHARE;

  IF v_bill.organization_id IS DISTINCT FROM v_intent.organization_id
     OR v_bill.subscription_id IS DISTINCT FROM v_sub.id
     OR v_sub.organization_id IS DISTINCT FROM v_intent.organization_id
     OR v_sub.contract_id IS DISTINCT FROM v_contract.id
     OR v_contract.client_id IS DISTINCT FROM v_intent.organization_id
     OR v_contract.currency IS DISTINCT FROM 'BRL'
     OR v_contract.commercial_model IS DISTINCT FROM 'SUBSCRIPTION'
     OR v_contract.billing_period IS DISTINCT FROM 'MONTHLY'
     OR v_contract.signature_status IS DISTINCT FROM 'SIGNED'
     OR v_contract.recurring_value IS NULL
     OR v_contract.recurring_value <= 0
     OR v_contract.recurring_value::text = 'NaN'
     OR v_contract.setup_value < 0
     OR v_contract.setup_value::text = 'NaN'
     OR v_sub.price IS DISTINCT FROM v_contract.recurring_value
     OR v_bill.amount IS DISTINCT FROM v_contract.setup_value + v_contract.recurring_value
     OR v_bill.amount IS DISTINCT FROM v_intent.amount THEN
    RAISE EXCEPTION 'invoice binding mismatch';
  END IF;
  IF p_payment IS NULL OR trim(p_payment) = '' OR p_payment <> trim(p_payment)
     OR p_reference IS DISTINCT FROM v_intent.reference
     OR p_amount IS DISTINCT FROM v_intent.amount
     OR p_currency IS DISTINCT FROM v_intent.currency
     OR p_environment IS DISTINCT FROM v_intent.environment
     OR p_collector IS DISTINCT FROM v_intent.collector THEN
    RAISE EXCEPTION 'provider payment mismatch';
  END IF;
  IF p_status IS DISTINCT FROM 'APPROVED' THEN RETURN 'REVIEW_NON_APPROVED'; END IF;

  SELECT * INTO v_receipt FROM fixture_reconciliation.receipts WHERE invoice_id=v_bill.id;
  IF FOUND THEN
    IF v_receipt.payment_id = p_payment AND v_receipt.intent_id = v_intent.id
       AND v_bill.status = 'PAID' AND v_bill.gateway_payment_id = p_payment THEN
      RETURN 'ALREADY_RECORDED';
    END IF;
    RAISE EXCEPTION 'invoice already reconciled';
  END IF;
  IF v_bill.status NOT IN ('PENDING','OVERDUE')
     OR v_bill.gateway_payment_id IS NOT NULL
     OR v_sub.status IS DISTINCT FROM 'TRIAL'
     OR v_contract.status IS DISTINCT FROM 'ACTIVE'
     OR p_approved_at IS NULL OR NOT isfinite(p_approved_at)
     OR p_approved_at < v_intent.issued_at OR p_approved_at > v_intent.expires_at THEN
    RAISE EXCEPTION 'payment requires manual review';
  END IF;
  -- Unique payment_id prevents reusing one payment for another invoice.
  -- All writes roll back together if any step fails.
  INSERT INTO fixture_reconciliation.receipts(invoice_id,intent_id,payment_id,amount,approved_at)
    VALUES(v_bill.id,v_intent.id,p_payment,p_amount,p_approved_at);
  UPDATE public.neroxa_billing_records
    SET status='PAID',gateway_provider='MERCADO_PAGO',gateway_payment_id=p_payment,
        gateway_status='APPROVED'
    WHERE id=v_bill.id;
  UPDATE public.neroxa_subscriptions
    SET status='ACTIVE',gateway_provider='MERCADO_PAGO',gateway_status='INITIAL_PAYMENT_APPROVED'
    WHERE id=v_sub.id;
  -- ACTIVE is financial eligibility only. No delivery, period change or access grant.
  RETURN 'RECORDED';
END;
$$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA fixture_reconciliation FROM PUBLIC;

CREATE FUNCTION fixture_reconciliation.make_intent() RETURNS uuid
LANGUAGE plpgsql AS $$
DECLARE
  c uuid;
  s uuid;
  i uuid;
BEGIN
  c := public.fixture_contract(249.90,149.90);
  s := public.activate_neroxa_contract_and_subscription(c);
  INSERT INTO fixture_reconciliation.intents(
    invoice_id,organization_id,subscription_id,contract_id,amount,currency,
    environment,collector,reference,issued_at,expires_at
  )
  SELECT b.id,b.organization_id,s,c,b.amount,'BRL','TEST','fixture-collector',
    gen_random_uuid()::text,'2026-12-10 12:00:00+00','2026-12-10 14:00:00+00'
  FROM public.neroxa_billing_records b WHERE b.subscription_id=s RETURNING id INTO i;
  RETURN i;
END;
$$;
REVOKE ALL ON FUNCTION fixture_reconciliation.make_intent() FROM PUBLIC;
