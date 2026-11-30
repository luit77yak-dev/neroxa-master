BEGIN;
-- REVIEW ONLY. Synthetic proof contract; no provider status mapping or service grant yet.
-- Full refund is terminal; disputes/partial refund require review and never reopen automatically.
CREATE TABLE private.neroxa_orders_finance_holds_v1 (
 intent_id uuid PRIMARY KEY REFERENCES private.neroxa_orders_live_intents_v1(id),
 subscription_id uuid NOT NULL REFERENCES public.neroxa_subscriptions(id),
 reason text NOT NULL CHECK (reason IN ('FULL_REFUND','PARTIAL_REFUND','CHARGEBACK')),
 audit_id uuid NOT NULL REFERENCES public.neroxa_audit_logs(id),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE private.neroxa_orders_finance_holds_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.neroxa_orders_finance_holds_v1 FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;

-- A hold prevents any reactivation, regardless of which finance entry is used.
CREATE FUNCTION private.neroxa_orders_hold_guard_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $guard$
BEGIN
 IF NEW.status='ACTIVE' AND EXISTS(SELECT 1 FROM private.neroxa_orders_finance_holds_v1 h WHERE h.subscription_id=NEW.id) THEN
   RAISE EXCEPTION 'Orders financial review required' USING ERRCODE='22023';
 END IF;
 RETURN NEW;
END
$guard$;
REVOKE ALL ON FUNCTION private.neroxa_orders_hold_guard_v1() FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
CREATE TRIGGER trg_neroxa_orders_hold_guard_v1 BEFORE UPDATE OF status ON public.neroxa_subscriptions FOR EACH ROW EXECUTE FUNCTION private.neroxa_orders_hold_guard_v1();

CREATE FUNCTION private.neroxa_orders_reverse_core_v1(p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $core$
DECLARE
 i private.neroxa_orders_live_intents_v1%ROWTYPE; s public.neroxa_subscriptions%ROWTYPE;
 b public.neroxa_billing_records%ROWTYPE; h private.neroxa_orders_finance_holds_v1%ROWTYPE;
 sub_id uuid; bill_id uuid; intent uuid; reason text; audit uuid;
 keys text[]:=ARRAY['id','order_id','payment_id','merchant_id','application_id','amount_cents','reason'];
BEGIN
 IF jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR octet_length(p_input::text)>4096 OR p_input-keys<>'{}'::jsonb OR NOT p_input ?& keys OR EXISTS(SELECT 1 FROM jsonb_each(p_input)e WHERE jsonb_typeof(e.value) IS DISTINCT FROM CASE WHEN e.key='amount_cents' THEN 'number' ELSE 'string' END) THEN RAISE EXCEPTION 'Invalid reversal proof' USING ERRCODE='22023'; END IF;
 intent:=(p_input->>'id')::uuid; reason:=p_input->>'reason';
 IF reason NOT IN ('FULL_REFUND','PARTIAL_REFUND','CHARGEBACK') THEN RAISE EXCEPTION 'Unsupported reversal' USING ERRCODE='22023'; END IF;
 SELECT subscription_id,billing_id INTO sub_id,bill_id FROM private.neroxa_orders_live_intents_v1 WHERE id=intent;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown Orders intent' USING ERRCODE='22023'; END IF;
 SELECT * INTO s FROM public.neroxa_subscriptions WHERE id=sub_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Subscription unavailable' USING ERRCODE='22023'; END IF;
 SELECT * INTO b FROM public.neroxa_billing_records WHERE id=bill_id AND subscription_id=s.id AND organization_id=s.organization_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Billing unavailable' USING ERRCODE='22023'; END IF;
 SELECT * INTO i FROM private.neroxa_orders_live_intents_v1 WHERE id=intent FOR UPDATE;
 IF i.state IS DISTINCT FROM 'CONFIRMED' OR i.subscription_id IS DISTINCT FROM s.id OR i.billing_id IS DISTINCT FROM b.id OR i.organization_id IS DISTINCT FROM s.organization_id OR i.contract_id IS DISTINCT FROM s.contract_id OR i.amount_cents IS DISTINCT FROM (b.amount*100)::bigint OR i.order_id IS DISTINCT FROM p_input->>'order_id' OR i.payment_id IS DISTINCT FROM p_input->>'payment_id' OR i.merchant_id IS DISTINCT FROM p_input->>'merchant_id' OR i.application_id IS DISTINCT FROM p_input->>'application_id' OR p_input->>'amount_cents' !~ '^[1-9][0-9]{0,11}$' OR (p_input->>'amount_cents')::bigint IS DISTINCT FROM i.amount_cents OR b.gateway_provider IS DISTINCT FROM 'MERCADO_PAGO' OR b.gateway_payment_id IS DISTINCT FROM i.payment_id OR b.paid_at IS DISTINCT FROM i.recorded_paid_at THEN RAISE EXCEPTION 'Reversal proof mismatch' USING ERRCODE='22023'; END IF;
 SELECT * INTO h FROM private.neroxa_orders_finance_holds_v1 WHERE intent_id=intent;
 IF FOUND THEN
   IF h.reason IS DISTINCT FROM reason THEN RAISE EXCEPTION 'Conflicting reversal requires review' USING ERRCODE='22023'; END IF;
   RETURN jsonb_build_object('id',intent,'changed',false,'state','REVIEW_REQUIRED','audit_id',h.audit_id);
 END IF;
 IF b.status<>'PAID' THEN RAISE EXCEPTION 'Confirmed billing required' USING ERRCODE='22023'; END IF;
 INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
 VALUES(NULL,s.organization_id,'ORDERS_REVERSAL_REVIEW','BILLING_RECORD',b.id,jsonb_build_object('source','ORDERS_SERVICE','intent_id',intent,'reason',reason,'status','REVIEW_REQUIRED')) RETURNING id INTO audit;
 IF audit IS NULL THEN RAISE EXCEPTION 'Missing reversal audit'; END IF;
 INSERT INTO private.neroxa_orders_finance_holds_v1(intent_id,subscription_id,reason,audit_id) VALUES(intent,s.id,reason,audit);
 IF reason='FULL_REFUND' THEN
   UPDATE public.neroxa_billing_records SET status='REFUNDED',gateway_status='REFUNDED' WHERE id=b.id;
 ELSE
   UPDATE public.neroxa_billing_records SET gateway_status='REVIEW_REQUIRED' WHERE id=b.id;
 END IF;
 -- Preserve paid_at, period bounds, identifiers and terminal subscriptions.
 IF s.status IN ('ACTIVE','PAST_DUE') THEN UPDATE public.neroxa_subscriptions SET status='PAUSED' WHERE id=s.id; END IF;
 RETURN jsonb_build_object('id',intent,'changed',true,'state','REVIEW_REQUIRED','audit_id',audit);
END
$core$;
REVOKE ALL ON FUNCTION private.neroxa_orders_reverse_core_v1(jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
-- Closed service boundary. Dedicated role must be separately reviewed and admitted.
CREATE FUNCTION private.neroxa_orders_live_webhook_v1(p_operation text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $service$
BEGIN
 IF session_user::text IS DISTINCT FROM 'neroxa_commercial_orders_webhook' OR current_database()<>'postgres' OR NOT coalesce((SELECT ssl FROM pg_catalog.pg_stat_ssl WHERE pid=pg_backend_pid()),false) THEN RAISE EXCEPTION 'Dedicated Orders webhook TLS identity required' USING ERRCODE='42501'; END IF;
 IF p_operation IN ('read','confirm-observed') THEN RETURN private.neroxa_orders_live_core_v1(p_operation,p_input); END IF;
 IF p_operation='reverse' THEN RETURN private.neroxa_orders_reverse_core_v1(p_input); END IF;
 RAISE EXCEPTION 'Orders webhook operation denied' USING ERRCODE='42501';
END
$service$;
REVOKE ALL ON FUNCTION private.neroxa_orders_live_webhook_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
-- Separate, expiring payment capability. Never reuse a contract-signature token.
CREATE TABLE private.neroxa_orders_payment_links_v1 (
 billing_id uuid PRIMARY KEY REFERENCES public.neroxa_billing_records(id),
 organization_id uuid NOT NULL, subscription_id uuid NOT NULL, contract_id uuid NOT NULL,
 contract_version integer NOT NULL CHECK(contract_version>0),
 amount_cents bigint NOT NULL CHECK(amount_cents>0),
 due_date date NOT NULL, token_hash bytea NOT NULL UNIQUE CHECK(octet_length(token_hash)=32),
 issued_at timestamptz NOT NULL, expires_at timestamptz NOT NULL CHECK(expires_at>issued_at)
);
ALTER TABLE private.neroxa_orders_payment_links_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.neroxa_orders_payment_links_v1 FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
CREATE FUNCTION private.neroxa_issue_orders_payment_link_v1(p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $issuer$
DECLARE u uuid:=auth.uid(); sess uuid; r public.neroxa_platform_role;
 b public.neroxa_billing_records%ROWTYPE; s public.neroxa_subscriptions%ROWTYPE;
 c public.neroxa_contracts%ROWTYPE; t text; stamp timestamptz:=clock_timestamp(); audit uuid;
BEGIN
 IF jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR p_input-ARRAY['id']<>'{}'::jsonb OR jsonb_typeof(p_input->'id') IS DISTINCT FROM 'string' THEN RAISE EXCEPTION 'Invalid payment link input' USING ERRCODE='22023'; END IF;
 IF u IS NULL OR auth.jwt()->>'role' IS DISTINCT FROM 'authenticated' OR auth.jwt()->>'aal' IS DISTINCT FROM 'aal2' OR coalesce(auth.jwt()->>'session_id','') !~ '^[0-9a-fA-F-]{36}CREATE FUNCTION private.neroxa_orders_live_checkout_v1(p_operation text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $service$
BEGIN
 IF session_user::text IS DISTINCT FROM 'neroxa_commercial_orders_checkout' OR current_database()<>'postgres' OR NOT coalesce((SELECT ssl FROM pg_catalog.pg_stat_ssl WHERE pid=pg_backend_pid()),false) THEN RAISE EXCEPTION 'Dedicated Orders checkout TLS identity required' USING ERRCODE='42501'; END IF;
 IF p_operation IN ('resolve','reserve','claim','attach') THEN RETURN private.neroxa_orders_checkout_capability_core_v1(p_operation,p_input); END IF;
 RAISE EXCEPTION 'Orders checkout operation denied' USING ERRCODE='42501';
END
$service$;
REVOKE ALL ON FUNCTION private.neroxa_orders_live_checkout_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
COMMIT;
 OR coalesce(auth.jwt()->>'exp','') !~ '^[0-9]{1,12}CREATE FUNCTION private.neroxa_orders_live_checkout_v1(p_operation text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $service$
BEGIN
 IF session_user::text IS DISTINCT FROM 'neroxa_commercial_orders_checkout' OR current_database()<>'postgres' OR NOT coalesce((SELECT ssl FROM pg_catalog.pg_stat_ssl WHERE pid=pg_backend_pid()),false) THEN RAISE EXCEPTION 'Dedicated Orders checkout TLS identity required' USING ERRCODE='42501'; END IF;
 IF p_operation IN ('resolve','reserve','claim','attach') THEN RETURN private.neroxa_orders_checkout_capability_core_v1(p_operation,p_input); END IF;
 RAISE EXCEPTION 'Orders checkout operation denied' USING ERRCODE='42501';
END
$service$;
REVOKE ALL ON FUNCTION private.neroxa_orders_live_checkout_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
COMMIT;
 THEN RAISE EXCEPTION 'Session denied' USING ERRCODE='42501'; END IF;
 sess:=(auth.jwt()->>'session_id')::uuid;
 IF (auth.jwt()->>'exp')::bigint<=extract(epoch from clock_timestamp()) OR NOT EXISTS(SELECT 1 FROM auth.sessions WHERE id=sess AND user_id=u) THEN RAISE EXCEPTION 'Session denied' USING ERRCODE='42501'; END IF;
 SELECT role INTO r FROM public.neroxa_platform_members WHERE user_id=u AND active;
 IF r IS NULL OR r NOT IN ('SUPER_ADMIN','ADMIN','FINANCE') THEN RAISE EXCEPTION 'Platform denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO b FROM public.neroxa_billing_records WHERE id=(p_input->>'id')::uuid;
 IF NOT FOUND OR b.status NOT IN ('PENDING','OVERDUE') OR b.amount<=0 OR b.gateway_payment_id IS NOT NULL OR (b.gateway_provider IS NOT NULL AND b.gateway_provider<>'MERCADO_PAGO') THEN RAISE EXCEPTION 'Billing unavailable' USING ERRCODE='42501'; END IF;
 SELECT * INTO s FROM public.neroxa_subscriptions WHERE id=b.subscription_id AND organization_id=b.organization_id AND status IN ('TRIAL','ACTIVE','PAST_DUE');
 IF NOT FOUND THEN RAISE EXCEPTION 'Subscription unavailable' USING ERRCODE='42501'; END IF;
 SELECT * INTO c FROM public.neroxa_contracts WHERE id=s.contract_id AND client_id=b.organization_id AND status='ACTIVE' AND signature_status='SIGNED' AND commercial_model='SUBSCRIPTION' AND currency='BRL' AND recurring_value=b.amount;
 IF NOT FOUND THEN RAISE EXCEPTION 'Contract unavailable' USING ERRCODE='42501'; END IF;
 t:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');
 INSERT INTO private.neroxa_orders_payment_links_v1(billing_id,organization_id,subscription_id,contract_id,contract_version,amount_cents,due_date,token_hash,issued_at,expires_at)
 VALUES(b.id,b.organization_id,s.id,c.id,c.version,(b.amount*100)::bigint,b.due_date,sha256(convert_to(t,'UTF8')),stamp,stamp+interval '1 day')
 ON CONFLICT(billing_id) DO UPDATE SET organization_id=excluded.organization_id,subscription_id=excluded.subscription_id,contract_id=excluded.contract_id,contract_version=excluded.contract_version,amount_cents=excluded.amount_cents,due_date=excluded.due_date,token_hash=excluded.token_hash,issued_at=excluded.issued_at,expires_at=excluded.expires_at;
 audit:=public.record_neroxa_audit('ORDERS_PAYMENT_LINK_ISSUED','BILLING_RECORD',b.id,b.organization_id,jsonb_build_object('expires_at',stamp+interval '1 day'));
 IF audit IS NULL THEN RAISE EXCEPTION 'Missing payment link audit'; END IF;
 RETURN jsonb_build_object('id',b.id,'token',t,'expires_at',stamp+interval '1 day','audit_id',audit);
END
$issuer$;
REVOKE ALL ON FUNCTION private.neroxa_issue_orders_payment_link_v1(jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
CREATE FUNCTION private.neroxa_resolve_orders_payment_link_v1(p_token text,p_lock boolean)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $resolver$
DECLARE l private.neroxa_orders_payment_links_v1%ROWTYPE;
BEGIN
 IF p_token IS NULL OR p_token !~ '^[a-f0-9]{64}CREATE FUNCTION private.neroxa_orders_live_checkout_v1(p_operation text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $service$
BEGIN
 IF session_user::text IS DISTINCT FROM 'neroxa_commercial_orders_checkout' OR current_database()<>'postgres' OR NOT coalesce((SELECT ssl FROM pg_catalog.pg_stat_ssl WHERE pid=pg_backend_pid()),false) THEN RAISE EXCEPTION 'Dedicated Orders checkout TLS identity required' USING ERRCODE='42501'; END IF;
 IF p_operation IN ('resolve','reserve','claim','attach') THEN RETURN private.neroxa_orders_checkout_capability_core_v1(p_operation,p_input); END IF;
 RAISE EXCEPTION 'Orders checkout operation denied' USING ERRCODE='42501';
END
$service$;
REVOKE ALL ON FUNCTION private.neroxa_orders_live_checkout_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
COMMIT;
 THEN RAISE EXCEPTION 'Payment link unavailable' USING ERRCODE='42501'; END IF;
 IF p_lock THEN
   SELECT * INTO l FROM private.neroxa_orders_payment_links_v1 WHERE token_hash=sha256(convert_to(p_token,'UTF8')) FOR SHARE;
 ELSE
   SELECT * INTO l FROM private.neroxa_orders_payment_links_v1 WHERE token_hash=sha256(convert_to(p_token,'UTF8'));
 END IF;
 IF NOT FOUND OR l.expires_at<=clock_timestamp() OR NOT EXISTS(
 SELECT 1 FROM public.neroxa_billing_records b
 JOIN public.neroxa_subscriptions s ON s.id=b.subscription_id AND s.organization_id=b.organization_id
 JOIN public.neroxa_contracts c ON c.id=s.contract_id AND c.client_id=b.organization_id
 WHERE b.id=l.billing_id AND b.organization_id=l.organization_id AND s.id=l.subscription_id AND c.id=l.contract_id AND c.version=l.contract_version
 AND b.status IN ('PENDING','OVERDUE') AND b.gateway_payment_id IS NULL AND (b.gateway_provider IS NULL OR b.gateway_provider='MERCADO_PAGO')
 AND (b.amount*100)::bigint=l.amount_cents AND b.due_date=l.due_date
 AND s.status IN ('TRIAL','ACTIVE','PAST_DUE') AND c.status='ACTIVE' AND c.signature_status='SIGNED' AND c.commercial_model='SUBSCRIPTION' AND c.currency='BRL' AND c.recurring_value=b.amount
 ) THEN RAISE EXCEPTION 'Payment link unavailable' USING ERRCODE='42501'; END IF;
 RETURN l.billing_id;
END
$resolver$;
REVOKE ALL ON FUNCTION private.neroxa_resolve_orders_payment_link_v1(text,boolean) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
CREATE FUNCTION private.neroxa_orders_checkout_capability_core_v1(p_operation text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $capability$
DECLARE bill uuid; scoped jsonb;
BEGIN
 IF jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR octet_length(p_input::text)>4096 OR jsonb_typeof(p_input->'token') IS DISTINCT FROM 'string' THEN RAISE EXCEPTION 'Invalid checkout capability' USING ERRCODE='42501'; END IF;
 bill:=private.neroxa_resolve_orders_payment_link_v1(p_input->>'token',p_operation<>'resolve');
 scoped:=p_input-'token';
 IF p_operation='resolve' AND scoped='{}'::jsonb THEN RETURN jsonb_build_object('billingId',bill); END IF;
 IF p_operation='reserve' AND scoped->>'billing_id'=bill::text THEN RETURN private.neroxa_orders_live_core_v1(p_operation,scoped); END IF;
 IF p_operation IN ('claim','attach') AND EXISTS(SELECT 1 FROM private.neroxa_orders_live_intents_v1 WHERE id=(scoped->>'id')::uuid AND billing_id=bill) THEN RETURN private.neroxa_orders_live_core_v1(p_operation,scoped); END IF;
 RAISE EXCEPTION 'Checkout capability scope denied' USING ERRCODE='42501';
END
$capability$;
REVOKE ALL ON FUNCTION private.neroxa_orders_checkout_capability_core_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
-- Checkout service is separate from the webhook and cannot confirm or reverse payment.
CREATE FUNCTION private.neroxa_orders_live_checkout_v1(p_operation text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $service$
BEGIN
 IF session_user::text IS DISTINCT FROM 'neroxa_commercial_orders_checkout' OR current_database()<>'postgres' OR NOT coalesce((SELECT ssl FROM pg_catalog.pg_stat_ssl WHERE pid=pg_backend_pid()),false) THEN RAISE EXCEPTION 'Dedicated Orders checkout TLS identity required' USING ERRCODE='42501'; END IF;
 IF p_operation IN ('resolve','reserve','claim','attach') THEN RETURN private.neroxa_orders_checkout_capability_core_v1(p_operation,p_input); END IF;
 RAISE EXCEPTION 'Orders checkout operation denied' USING ERRCODE='42501';
END
$service$;
REVOKE ALL ON FUNCTION private.neroxa_orders_live_checkout_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
COMMIT;
