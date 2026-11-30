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
-- Checkout service is separate from the webhook and cannot confirm or reverse payment.
CREATE FUNCTION private.neroxa_orders_live_checkout_v1(p_operation text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $service$
BEGIN
 IF session_user::text IS DISTINCT FROM 'neroxa_commercial_orders_checkout' OR current_database()<>'postgres' OR NOT coalesce((SELECT ssl FROM pg_catalog.pg_stat_ssl WHERE pid=pg_backend_pid()),false) THEN RAISE EXCEPTION 'Dedicated Orders checkout TLS identity required' USING ERRCODE='42501'; END IF;
 IF p_operation IN ('reserve','claim','attach') THEN RETURN private.neroxa_orders_live_core_v1(p_operation,p_input); END IF;
 RAISE EXCEPTION 'Orders checkout operation denied' USING ERRCODE='42501';
END
$service$;
REVOKE ALL ON FUNCTION private.neroxa_orders_live_checkout_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
COMMIT;
