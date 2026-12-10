\set ON_ERROR_STOP on
-- Synthetic data only; the schema and candidate are loaded by the isolated job.
DO $$
DECLARE
  v_case record;
  v_id uuid;
  v_subscription uuid;
  v_price numeric;
  v_amount numeric;
  v_count integer;
BEGIN
  PERFORM set_config('neroxa.fixture.role','SUPER_ADMIN',true);
  FOR v_case IN SELECT * FROM (VALUES
    (149.90,79.90,229.80),
    (249.90,149.90,399.80),
    (499.90,249.90,749.80),
    (0.00,79.90,79.90),
    (0.10,0.20,0.30),
    (9999999999.98,0.01,9999999999.99)
  ) AS cases(setup,monthly,first_amount)
  LOOP
    v_id := public.fixture_contract(v_case.setup,v_case.monthly);
    v_subscription := public.activate_neroxa_contract_and_subscription(v_id);
    SELECT price INTO STRICT v_price FROM public.neroxa_subscriptions WHERE id=v_subscription;
    SELECT amount INTO STRICT v_amount FROM public.neroxa_billing_records WHERE subscription_id=v_subscription;
    IF v_price IS DISTINCT FROM v_case.monthly OR v_amount IS DISTINCT FROM v_case.first_amount THEN
      RAISE EXCEPTION 'Incorrect first payment or recurring price';
    END IF;
    -- An already active contract must not produce a second invoice.
    BEGIN
      PERFORM public.activate_neroxa_contract_and_subscription(v_id);
      RAISE EXCEPTION 'Expected repeated activation rejection';
    EXCEPTION WHEN raise_exception THEN
      IF SQLERRM <> 'Somente contratos em rascunho podem ser ativados' THEN RAISE; END IF;
    END;
    SELECT count(*) INTO v_count FROM public.neroxa_billing_records WHERE subscription_id=v_subscription;
    IF v_count <> 1 THEN RAISE EXCEPTION 'Duplicate billing'; END IF;
  END LOOP;

  -- A legacy linked subscription follows the existing return path without backfill.
  v_id := public.fixture_contract(149.90,79.90);
  INSERT INTO public.neroxa_subscriptions(organization_id,contract_id,plan_id,status,price,started_at)
    SELECT client_id,id,plan_id,'TRIAL',recurring_value,now() FROM public.neroxa_contracts WHERE id=v_id
    RETURNING id INTO v_subscription;
  INSERT INTO public.neroxa_billing_records(organization_id,subscription_id,reference_month,amount,due_date,status)
    SELECT client_id,v_subscription,date_trunc('month',current_date)::date,recurring_value,current_date,'PAID'
    FROM public.neroxa_contracts WHERE id=v_id;
  IF public.activate_neroxa_contract_and_subscription(v_id) IS DISTINCT FROM v_subscription THEN
    RAISE EXCEPTION 'Existing subscription changed';
  END IF;
  SELECT amount INTO STRICT v_amount FROM public.neroxa_billing_records WHERE subscription_id=v_subscription;
  IF v_amount <> 79.90 THEN RAISE EXCEPTION 'Historical invoice changed'; END IF;

  -- Annual activation keeps existing amount; permanent activation creates no subscription.
  v_id := public.fixture_contract(149.90,799.00,'YEARLY');
  v_subscription := public.activate_neroxa_contract_and_subscription(v_id);
  SELECT amount INTO STRICT v_amount FROM public.neroxa_billing_records WHERE subscription_id=v_subscription;
  IF v_amount <> 799.00 THEN RAISE EXCEPTION 'Annual behavior changed'; END IF;
  v_id := public.fixture_contract(149.90,79.90);
  UPDATE public.neroxa_contracts SET commercial_model='PERMANENT' WHERE id=v_id;
  IF public.activate_neroxa_contract_and_subscription(v_id) IS NOT NULL THEN
    RAISE EXCEPTION 'Permanent behavior changed';
  END IF;
END;
$$;

DO $$
DECLARE
  v_case record;
  v_id uuid;
  v_expected text;
BEGIN
  PERFORM set_config('neroxa.fixture.role','SUPER_ADMIN',true);
  FOR v_case IN SELECT * FROM (VALUES
    ('negative setup','Condições inválidas para primeira cobrança mensal'),
    ('nonfinite setup','Condições inválidas para primeira cobrança mensal'),
    ('nonfinite recurring','Condições inválidas para primeira cobrança mensal'),
    ('overflow','Primeira cobrança fora do intervalo financeiro'),
    ('wrong currency','Condições inválidas para primeira cobrança mensal'),
    ('missing proposal','Condições inválidas para primeira cobrança mensal'),
    ('wrong organization','Condições da proposta aceita divergem do contrato'),
    ('changed price','Condições da proposta aceita divergem do contrato'),
    ('maintenance','Condições inválidas para primeira cobrança mensal'),
    ('unsigned','O contrato precisa estar assinado pelas duas partes antes da ativação'),
    ('denied','Sem permissão para ativar contratos comerciais')
  ) AS cases(kind,expected)
  LOOP
    v_id := public.fixture_contract(149.90,79.90);
    CASE v_case.kind
      WHEN 'negative setup' THEN UPDATE public.neroxa_contracts SET setup_value=-1 WHERE id=v_id;
      WHEN 'nonfinite setup' THEN UPDATE public.neroxa_contracts SET setup_value='NaN'::numeric WHERE id=v_id;
      WHEN 'nonfinite recurring' THEN UPDATE public.neroxa_contracts SET recurring_value='NaN'::numeric WHERE id=v_id;
      WHEN 'overflow' THEN
        UPDATE public.neroxa_contracts SET setup_value=9999999999.99 WHERE id=v_id;
        UPDATE public.neroxa_proposals SET setup_value=9999999999.99 WHERE id=(SELECT proposal_id FROM public.neroxa_contracts WHERE id=v_id);
      WHEN 'wrong currency' THEN UPDATE public.neroxa_contracts SET currency='USD' WHERE id=v_id;
      WHEN 'missing proposal' THEN UPDATE public.neroxa_contracts SET proposal_id=NULL WHERE id=v_id;
      WHEN 'wrong organization' THEN UPDATE public.neroxa_contracts SET client_id=gen_random_uuid() WHERE id=v_id;
      WHEN 'changed price' THEN UPDATE public.neroxa_contracts SET recurring_value=89.90 WHERE id=v_id;
      WHEN 'maintenance' THEN UPDATE public.neroxa_contracts SET maintenance_value=1 WHERE id=v_id;
      WHEN 'unsigned' THEN UPDATE public.neroxa_contracts SET signature_status='NOT_SENT' WHERE id=v_id;
      WHEN 'denied' THEN PERFORM set_config('neroxa.fixture.role','SUPPORT',true);
    END CASE;
    BEGIN
      PERFORM public.activate_neroxa_contract_and_subscription(v_id);
      RAISE EXCEPTION 'Expected rejection: %',v_case.kind;
    EXCEPTION WHEN raise_exception THEN
      IF SQLERRM <> v_case.expected THEN RAISE; END IF;
    END;
    IF EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE contract_id=v_id) THEN
      RAISE EXCEPTION 'Rejected contract created a subscription';
    END IF;
    IF (SELECT status FROM public.neroxa_contracts WHERE id=v_id) <> 'DRAFT' THEN
      RAISE EXCEPTION 'Rejected contract status changed';
    END IF;
    PERFORM set_config('neroxa.fixture.role','SUPER_ADMIN',true);
  END LOOP;
END;
$$;
SELECT 'PASS: 20 isolated activation scenarios' AS result;
