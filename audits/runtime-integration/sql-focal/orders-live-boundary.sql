BEGIN;
-- REVIEW ONLY. Production-shaped Orders boundary; isolated synthetic execution only.
-- No role creation, grants, live credentials, provider calls or admission.
CREATE TABLE private.neroxa_orders_live_intents_v1 (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 billing_id uuid NOT NULL UNIQUE REFERENCES public.neroxa_billing_records(id),
 subscription_id uuid NOT NULL REFERENCES public.neroxa_subscriptions(id),
 contract_id uuid NOT NULL REFERENCES public.neroxa_contracts(id),
 organization_id uuid NOT NULL,
 merchant_id text NOT NULL CHECK (merchant_id ~ '^[1-9][0-9]{0,17}$'),
 application_id text NOT NULL CHECK (application_id ~ '^[1-9][0-9]{0,17}$'),
 amount_cents bigint NOT NULL CHECK (amount_cents BETWEEN 1 AND 999999999999),
 due_date date NOT NULL,
 state text NOT NULL DEFAULT 'RESERVED' CHECK (state IN ('RESERVED','CREATING','READY','CONFIRMED')),
 order_id text UNIQUE CHECK (order_id ~ '^ORD[0-9A-Z]{26}$'),
 payment_id text UNIQUE CHECK (payment_id ~ '^PAY[0-9A-Z]{26}$'),
 approved_at timestamptz,
 observed_at timestamptz,
 recorded_paid_at timestamptz,
 approval_reconciled_at timestamptz,
 approval_audit_id uuid REFERENCES public.neroxa_audit_logs(id),
 audit_id uuid REFERENCES public.neroxa_audit_logs(id),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK ((state IN ('READY','CONFIRMED'))=(order_id IS NOT NULL)),
 CHECK ((state='CONFIRMED')=(payment_id IS NOT NULL AND observed_at IS NOT NULL AND recorded_paid_at IS NOT NULL AND audit_id IS NOT NULL)),
 CHECK (approved_at IS NULL OR state='CONFIRMED'),
 CHECK ((approval_reconciled_at IS NULL)=(approval_audit_id IS NULL)),
 CHECK (approval_reconciled_at IS NULL OR approved_at IS NOT NULL)
);
ALTER TABLE private.neroxa_orders_live_intents_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.neroxa_orders_live_intents_v1 FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
CREATE FUNCTION private.neroxa_orders_live_core_v1(p_operation text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $core$
DECLARE
 v_keys text[]; v_i private.neroxa_orders_live_intents_v1%ROWTYPE;
 v_s public.neroxa_subscriptions%ROWTYPE; v_b public.neroxa_billing_records%ROWTYPE;
 v_c public.neroxa_contracts%ROWTYPE;
 v_sub uuid; v_bill uuid; v_id uuid; v_first uuid;
 v_today date:=(clock_timestamp() AT TIME ZONE 'America/Sao_Paulo')::date;
 v_order text; v_payment text; v_approved timestamptz; v_observed timestamptz; v_recorded timestamptz; v_next date; v_audit uuid;
BEGIN
 IF jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR octet_length(p_input::text)>4096 THEN RAISE EXCEPTION 'Invalid Orders input' USING ERRCODE='22023'; END IF;
 v_keys:=CASE p_operation WHEN 'reserve' THEN ARRAY['billing_id','merchant_id','application_id'] WHEN 'claim' THEN ARRAY['id'] WHEN 'attach' THEN ARRAY['id','order_id'] WHEN 'read' THEN ARRAY['id'] WHEN 'confirm' THEN ARRAY['id','order_id','payment_id','merchant_id','application_id','amount_cents','approved_at'] WHEN 'confirm-observed' THEN ARRAY['id','order_id','payment_id','merchant_id','application_id','amount_cents','evidence'] WHEN 'reconcile-approval' THEN ARRAY['id','order_id','payment_id','merchant_id','application_id','amount_cents','approved_at','evidence'] ELSE NULL END;
 IF v_keys IS NULL OR p_input-v_keys<>'{}'::jsonb OR NOT p_input ?& v_keys OR EXISTS(SELECT 1 FROM jsonb_each(p_input)e WHERE jsonb_typeof(e.value) IS DISTINCT FROM CASE WHEN e.key='amount_cents' THEN 'number' ELSE 'string' END) THEN RAISE EXCEPTION 'Invalid Orders fields' USING ERRCODE='22023'; END IF;
 IF p_operation='reserve' THEN
   v_bill:=(p_input->>'billing_id')::uuid;
   IF p_input->>'merchant_id' !~ '^[1-9][0-9]{0,17}$' OR p_input->>'application_id' !~ '^[1-9][0-9]{0,17}$' THEN RAISE EXCEPTION 'Invalid merchant/application' USING ERRCODE='22023'; END IF;
 ELSE
   v_id:=(p_input->>'id')::uuid;
   SELECT billing_id INTO v_bill FROM private.neroxa_orders_live_intents_v1 WHERE id=v_id;
   IF NOT FOUND THEN RAISE EXCEPTION 'Intent unavailable' USING ERRCODE='22023'; END IF;
 END IF;
 SELECT subscription_id INTO v_sub FROM public.neroxa_billing_records WHERE id=v_bill;
 SELECT * INTO v_s FROM public.neroxa_subscriptions WHERE id=v_sub FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Subscription unavailable' USING ERRCODE='22023'; END IF;
 SELECT * INTO v_b FROM public.neroxa_billing_records WHERE id=v_bill AND subscription_id=v_sub AND organization_id=v_s.organization_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Billing unavailable' USING ERRCODE='22023'; END IF;
 SELECT * INTO v_c FROM public.neroxa_contracts WHERE id=v_s.contract_id AND client_id=v_s.organization_id AND plan_id=v_s.plan_id FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Contract unavailable' USING ERRCODE='22023'; END IF;
 SELECT * INTO v_i FROM private.neroxa_orders_live_intents_v1 WHERE billing_id=v_bill FOR UPDATE;
 IF v_i.id IS NOT NULL AND (v_i.subscription_id IS DISTINCT FROM v_s.id OR v_i.contract_id IS DISTINCT FROM v_c.id OR v_i.organization_id IS DISTINCT FROM v_s.organization_id OR v_i.amount_cents IS DISTINCT FROM (v_b.amount*100)::bigint OR v_i.due_date IS DISTINCT FROM v_b.due_date) THEN RAISE EXCEPTION 'Intent scope conflict' USING ERRCODE='22023'; END IF;
 IF p_operation<>'reserve' AND v_i.id IS DISTINCT FROM v_id THEN RAISE EXCEPTION 'Intent unavailable' USING ERRCODE='22023'; END IF;
 IF p_operation IN ('confirm','confirm-observed','reconcile-approval') THEN
   IF (p_operation='confirm-observed' AND p_input->>'evidence' IS DISTINCT FROM 'ORDERS_PROCESSED_ACCREDITED') OR (p_operation='reconcile-approval' AND p_input->>'evidence' IS DISTINCT FROM 'ACCOUNT_MONEY_SETTLEMENT_DATE') THEN RAISE EXCEPTION 'Invalid Orders evidence source' USING ERRCODE='22023'; END IF;
   IF p_operation<>'confirm-observed' THEN
   IF p_input->>'approved_at' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?(Z|[+-][0-9]{2}:[0-9]{2})$' THEN RAISE EXCEPTION 'Explicit provider approval timestamp required' USING ERRCODE='22023'; END IF;
   v_approved:=(p_input->>'approved_at')::timestamptz;
   IF NOT isfinite(v_approved) OR v_approved<v_i.created_at-interval '5 minutes' OR v_approved>clock_timestamp()+interval '5 minutes' THEN RAISE EXCEPTION 'Provider approval timestamp mismatch' USING ERRCODE='22023'; END IF;
   END IF;
   v_order:=p_input->>'order_id'; v_payment:=p_input->>'payment_id';
   IF v_order IS DISTINCT FROM v_i.order_id OR v_order !~ '^ORD[0-9A-Z]{26}$' OR v_payment !~ '^PAY[0-9A-Z]{26}$' OR p_input->>'merchant_id' IS DISTINCT FROM v_i.merchant_id OR p_input->>'application_id' IS DISTINCT FROM v_i.application_id OR p_input->>'amount_cents' !~ '^[1-9][0-9]{0,11}$' OR (p_input->>'amount_cents')::bigint IS DISTINCT FROM v_i.amount_cents THEN RAISE EXCEPTION 'Orders proof mismatch' USING ERRCODE='22023'; END IF;
   IF EXISTS(SELECT 1 FROM private.neroxa_orders_finance_holds_v1 WHERE intent_id=v_i.id) THEN RAISE EXCEPTION 'Orders financial review required' USING ERRCODE='22023'; END IF;
   IF p_operation='reconcile-approval' THEN
     IF v_i.state<>'CONFIRMED' OR v_i.payment_id IS DISTINCT FROM v_payment OR v_b.status<>'PAID' OR v_b.gateway_provider IS DISTINCT FROM 'MERCADO_PAGO' OR v_b.gateway_payment_id IS DISTINCT FROM v_payment OR v_b.paid_at IS DISTINCT FROM v_i.recorded_paid_at OR v_approved>v_i.observed_at+interval '5 minutes' THEN RAISE EXCEPTION 'Approval reconciliation mismatch' USING ERRCODE='22023'; END IF;
     IF v_i.approved_at IS NOT NULL THEN
       IF v_i.approved_at IS DISTINCT FROM v_approved THEN RAISE EXCEPTION 'Conflicting approval timestamp' USING ERRCODE='22023'; END IF;
       RETURN jsonb_build_object('id',v_i.id,'state','CONFIRMED','changed',false,'paymentId',v_i.payment_id,'approvedAt',v_i.approved_at,'approvalAuditId',v_i.approval_audit_id);
     END IF;
     IF v_b.gateway_status IS DISTINCT FROM 'APPROVED_RECONCILIATION_PENDING' THEN RAISE EXCEPTION 'Approval reconciliation state conflict' USING ERRCODE='22023'; END IF;
     INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
       VALUES(NULL,v_s.organization_id,'ORDERS_APPROVAL_RECONCILED','BILLING_RECORD',v_bill,jsonb_build_object('source','ACCOUNT_MONEY_SETTLEMENT_DATE','intent_id',v_i.id,'approved_at',v_approved)) RETURNING id INTO v_audit;
     IF v_audit IS NULL THEN RAISE EXCEPTION 'Missing reconciliation audit'; END IF;
     UPDATE private.neroxa_orders_live_intents_v1 SET approved_at=v_approved,approval_reconciled_at=clock_timestamp(),approval_audit_id=v_audit WHERE id=v_i.id RETURNING * INTO v_i;
     UPDATE public.neroxa_billing_records SET gateway_status='APPROVED' WHERE id=v_bill;
     RETURN jsonb_build_object('id',v_i.id,'state','CONFIRMED','changed',true,'paymentId',v_i.payment_id,'approvedAt',v_i.approved_at,'approvalAuditId',v_i.approval_audit_id);
   END IF;
   IF v_i.state='CONFIRMED' THEN
     IF v_i.payment_id IS DISTINCT FROM v_payment OR (p_operation='confirm' AND v_i.approved_at IS DISTINCT FROM v_approved) THEN RAISE EXCEPTION 'Conflicting confirmation' USING ERRCODE='22023'; END IF;
     RETURN jsonb_build_object('id',v_i.id,'billingId',v_bill,'mode','PRODUCTION','state','CONFIRMED','changed',false,'orderId',v_i.order_id,'paymentId',v_i.payment_id,'audit_id',v_i.audit_id);
   END IF;
 END IF;
 IF p_operation<>'read' THEN
 IF v_s.status NOT IN ('TRIAL','ACTIVE','PAST_DUE') OR v_b.status NOT IN ('PENDING','OVERDUE') OR v_s.gateway_provider IS NOT NULL OR v_s.gateway_subscription_id IS NOT NULL OR v_s.checkout_url IS NOT NULL OR v_c.status<>'ACTIVE' OR v_c.signature_status<>'SIGNED' OR v_c.commercial_model<>'SUBSCRIPTION' OR v_c.currency<>'BRL' OR v_c.billing_period IS NULL OR v_c.billing_period NOT IN ('MONTHLY','YEARLY') OR v_c.recurring_value IS NULL OR v_c.recurring_value<=0 OR v_s.price IS DISTINCT FROM v_c.recurring_value OR v_b.amount IS DISTINCT FROM v_c.recurring_value OR v_s.current_period_start IS NULL OR v_s.current_period_end IS NULL OR (v_c.ended_at IS NOT NULL AND v_b.due_date>=v_c.ended_at) THEN RAISE EXCEPTION 'Contract or billing not eligible' USING ERRCODE='22023'; END IF;
 IF v_b.gateway_payment_id IS NOT NULL OR v_b.gateway_event_id IS NOT NULL OR v_b.gateway_provider IS DISTINCT FROM (CASE WHEN v_i.id IS NULL THEN NULL ELSE 'MERCADO_PAGO' END) THEN RAISE EXCEPTION 'Gateway ownership conflict' USING ERRCODE='22023'; END IF;
 SELECT id INTO v_first FROM public.neroxa_billing_records WHERE subscription_id=v_sub AND status IN ('PENDING','OVERDUE') ORDER BY due_date,created_at,id LIMIT 1;
 IF v_first IS DISTINCT FROM v_bill OR v_b.reference_month IS DISTINCT FROM date_trunc('month',v_b.due_date::timestamp)::date OR (v_s.status='TRIAL' AND (v_b.due_date IS DISTINCT FROM v_s.current_period_start OR v_s.current_period_end<=v_today)) OR (v_s.status IN ('ACTIVE','PAST_DUE') AND (v_b.due_date IS DISTINCT FROM v_s.current_period_end OR v_b.due_date>v_today OR NOT EXISTS(SELECT 1 FROM public.neroxa_billing_records WHERE subscription_id=v_sub AND organization_id=v_s.organization_id AND due_date=v_s.current_period_start AND amount=v_c.recurring_value AND status='PAID'))) THEN RAISE EXCEPTION 'Wrong billing period' USING ERRCODE='22023'; END IF;
 IF v_s.status IN ('TRIAL','PAST_DUE') AND EXISTS(SELECT 1 FROM public.neroxa_system_instances WHERE subscription_id=v_sub AND status<>'ACTIVE') THEN RAISE EXCEPTION 'Instance lifecycle review required' USING ERRCODE='22023'; END IF;

 END IF;
 IF p_operation='reserve' THEN
   IF v_i.id IS NULL THEN
     INSERT INTO private.neroxa_orders_live_intents_v1(billing_id,subscription_id,contract_id,organization_id,merchant_id,application_id,amount_cents,due_date)
       VALUES(v_bill,v_sub,v_c.id,v_s.organization_id,p_input->>'merchant_id',p_input->>'application_id',(v_b.amount*100)::bigint,v_b.due_date) RETURNING * INTO v_i;
     UPDATE public.neroxa_billing_records SET gateway_provider='MERCADO_PAGO',gateway_status='RESERVED' WHERE id=v_bill;
     INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
       VALUES(NULL,v_s.organization_id,'GATEWAY_INTENT_RESERVED','BILLING_RECORD',v_bill,jsonb_build_object('source','ORDERS_SERVICE','intent_id',v_i.id));
   ELSIF v_i.merchant_id IS DISTINCT FROM p_input->>'merchant_id' OR v_i.application_id IS DISTINCT FROM p_input->>'application_id' THEN RAISE EXCEPTION 'Merchant/application conflict' USING ERRCODE='22023';
   END IF;
 ELSIF p_operation='claim' THEN
   IF v_i.state<>'RESERVED' THEN RAISE EXCEPTION 'Order already claimed; reconcile before retry' USING ERRCODE='22023'; END IF;
   UPDATE private.neroxa_orders_live_intents_v1 SET state='CREATING' WHERE id=v_i.id RETURNING * INTO v_i;
 ELSIF p_operation='attach' THEN
   v_order:=p_input->>'order_id';
   IF v_order !~ '^ORD[0-9A-Z]{26}$' OR NOT (v_i.state='CREATING' OR (v_i.state='READY' AND v_i.order_id=v_order)) THEN RAISE EXCEPTION 'Order conflict' USING ERRCODE='22023'; END IF;
   UPDATE private.neroxa_orders_live_intents_v1 SET state='READY',order_id=v_order WHERE id=v_i.id RETURNING * INTO v_i;
 ELSIF p_operation IN ('confirm','confirm-observed') THEN
   IF v_i.state<>'READY' THEN RAISE EXCEPTION 'Order not attached' USING ERRCODE='22023'; END IF;
   -- Same subscription-first lock order and period rules as reviewed manual finance.
   -- Lock the payment identity globally, including legacy gateway allocations.
   PERFORM pg_advisory_xact_lock(hashtextextended('NEROXA_MP_PAYMENT:'||v_payment,0));
   IF EXISTS(SELECT 1 FROM public.neroxa_billing_records WHERE gateway_provider='MERCADO_PAGO' AND gateway_payment_id=v_payment) THEN RAISE EXCEPTION 'Payment already allocated' USING ERRCODE='22023'; END IF;
   -- paid_at records the booked payment; provider approval stays separate when unavailable.
   v_observed:=clock_timestamp();
   v_recorded:=coalesce(v_approved,v_observed);
   UPDATE public.neroxa_billing_records SET status='PAID',paid_at=v_recorded,payment_method='MERCADO_PAGO',gateway_payment_id=v_payment,gateway_status=CASE WHEN v_approved IS NULL THEN 'APPROVED_RECONCILIATION_PENDING' ELSE 'APPROVED' END WHERE id=v_bill;
   PERFORM private.neroxa_advance_paid_period_v1(v_sub,v_bill);
   INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
     VALUES(NULL,v_s.organization_id,'GATEWAY_PAYMENT_CONFIRMED','BILLING_RECORD',v_bill,jsonb_build_object('source','ORDERS_SERVICE','intent_id',v_i.id,'status','PAID','approval_timestamp_known',v_approved IS NOT NULL,'recorded_paid_at',v_recorded)) RETURNING id INTO v_audit;
   IF v_audit IS NULL THEN RAISE EXCEPTION 'Missing payment audit'; END IF;
   UPDATE private.neroxa_orders_live_intents_v1 SET state='CONFIRMED',payment_id=v_payment,approved_at=v_approved,observed_at=v_observed,recorded_paid_at=v_recorded,audit_id=v_audit WHERE id=v_i.id RETURNING * INTO v_i;
   RETURN jsonb_build_object('id',v_i.id,'billingId',v_bill,'mode','PRODUCTION','state','CONFIRMED','changed',true,'orderId',v_i.order_id,'paymentId',v_i.payment_id,'audit_id',v_audit);
 END IF;
 IF p_operation='read' THEN
   RETURN jsonb_build_object('id',v_i.id,'billingId',v_bill,'amountCents',v_i.amount_cents,'currency','BRL','mode','PRODUCTION','state',v_i.state,'orderId',v_i.order_id,'merchantId',v_i.merchant_id,'applicationId',v_i.application_id,'paymentId',v_i.payment_id,'approvedAt',v_i.approved_at,'observedAt',v_i.observed_at,'recordedPaidAt',v_i.recorded_paid_at,'approvalReconciledAt',v_i.approval_reconciled_at);
 END IF;
 RETURN jsonb_build_object('id',v_i.id,'billingId',v_bill,'amountCents',v_i.amount_cents,'currency','BRL','mode','PRODUCTION','state',v_i.state,'orderId',v_i.order_id,'merchantId',v_i.merchant_id,'applicationId',v_i.application_id);
END
$core$;
REVOKE ALL ON FUNCTION private.neroxa_orders_live_core_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;

-- Intentionally no SECURITY DEFINER entry point or grant. The core is owner-only.
COMMIT;
