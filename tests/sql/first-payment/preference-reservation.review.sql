-- Disposable fixture; not a production migration or exposed RPC.
\set ON_ERROR_STOP on
DO $$
BEGIN
  IF current_database() <> 'neroxa_first_payment_fixture' THEN
    RAISE EXCEPTION 'Not the isolated fixture database';
  END IF;
END;
$$;

CREATE TABLE fixture_reconciliation.preferences (
  intent_id uuid PRIMARY KEY REFERENCES fixture_reconciliation.intents(id),
  state text NOT NULL CHECK (state IN ('CLAIMED','READY','UNCERTAIN')),
  provider_id text UNIQUE,
  checkout_url text,
  CHECK ((state='READY' AND provider_id IS NOT NULL AND checkout_url IS NOT NULL)
    OR (state<>'READY' AND provider_id IS NULL AND checkout_url IS NULL))
);

CREATE FUNCTION fixture_reconciliation.reserve_preference(
  p_invoice uuid, p_org uuid, p_now timestamptz
) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog,pg_temp
AS $$
DECLARE
  i uuid;
  t fixture_reconciliation.intents%rowtype;
  r fixture_reconciliation.preferences%rowtype;
  c public.neroxa_contracts%rowtype;
BEGIN
  -- Existing issuance locks the invoice and checks actor, ownership, proposal and price.
  i := fixture_reconciliation.issue_initial_intent(p_invoice,p_org,p_now);
  SELECT * INTO STRICT t FROM fixture_reconciliation.intents WHERE id=i;
  SELECT * INTO STRICT c FROM public.neroxa_contracts WHERE id=t.contract_id;
  SELECT * INTO r FROM fixture_reconciliation.preferences WHERE intent_id=i FOR UPDATE;
  IF FOUND THEN
    IF r.state='READY' THEN
      RETURN jsonb_build_object('state','READY','checkoutUrl',r.checkout_url,
        'expiresAt',(extract(epoch FROM t.expires_at)*1000)::bigint);
    END IF;
    RETURN jsonb_build_object('state','BLOCKED');
  END IF;
  INSERT INTO fixture_reconciliation.preferences(intent_id,state) VALUES(i,'CLAIMED');
  -- The canonical provider reference is persisted before any provider request.
  -- This fixture has not yet performed network I/O.
  RETURN jsonb_build_object('state','CLAIMED','claim',jsonb_build_object(
    'reference',t.reference,'invoiceId',t.invoice_id,'organizationId',t.organization_id,
    'setupCents',(c.setup_value*100)::bigint,'monthlyCents',(c.recurring_value*100)::bigint,
    'amountCents',(t.amount*100)::bigint,
    'issuedAt',(extract(epoch FROM t.issued_at)*1000)::bigint,
    'expiresAt',(extract(epoch FROM t.expires_at)*1000)::bigint));
END;
$$;

CREATE FUNCTION fixture_reconciliation.save_preference(
  p_reference text, p_provider_id text, p_url text
) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog,pg_temp
AS $$
DECLARE
  r fixture_reconciliation.preferences%rowtype;
BEGIN
  IF NOT public.neroxa_has_platform_role(ARRAY['SUPER_ADMIN'::public.neroxa_platform_role]) THEN
    RAISE EXCEPTION 'fixture actor denied';
  END IF;
  IF p_provider_id IS NULL OR length(trim(p_provider_id))=0 OR length(p_provider_id)>200
     OR p_provider_id<>trim(p_provider_id)
     OR p_url IS NULL OR p_url !~ '^https://sandbox[.]mercadopago[.]com[.]br/checkout/[A-Za-z0-9_-]+$'
     THEN RAISE EXCEPTION 'invalid fixture preference'; END IF;
  SELECT p.* INTO STRICT r FROM fixture_reconciliation.preferences p
    JOIN fixture_reconciliation.intents t ON t.id=p.intent_id
    WHERE t.reference=p_reference FOR UPDATE OF p;
  IF r.state='READY' AND r.provider_id=p_provider_id AND r.checkout_url=p_url THEN RETURN; END IF;
  IF r.state<>'CLAIMED' THEN RAISE EXCEPTION 'preference requires review'; END IF;
  UPDATE fixture_reconciliation.preferences SET state='READY',
    provider_id=p_provider_id,checkout_url=p_url WHERE intent_id=r.intent_id;
END;
$$;

CREATE FUNCTION fixture_reconciliation.mark_preference_uncertain(p_reference text)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog,pg_temp
AS $$
BEGIN
  IF NOT public.neroxa_has_platform_role(ARRAY['SUPER_ADMIN'::public.neroxa_platform_role]) THEN
    RAISE EXCEPTION 'fixture actor denied';
  END IF;
  UPDATE fixture_reconciliation.preferences p SET state='UNCERTAIN'
    FROM fixture_reconciliation.intents t WHERE t.id=p.intent_id
      AND t.reference=p_reference AND p.state='CLAIMED';
END;
$$;

REVOKE ALL ON FUNCTION fixture_reconciliation.reserve_preference(uuid,uuid,timestamptz) FROM PUBLIC;
REVOKE ALL ON FUNCTION fixture_reconciliation.save_preference(text,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION fixture_reconciliation.mark_preference_uncertain(text) FROM PUBLIC;
