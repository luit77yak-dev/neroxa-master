BEGIN;
-- REVIEW ONLY. Closed persistence boundary. No roles, grants, live connections or callbacks.
CREATE TABLE private.neroxa_gateway_intents_v1 (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 billing_id uuid NOT NULL REFERENCES public.neroxa_billing_records(id),
 subscription_id uuid NOT NULL REFERENCES public.neroxa_subscriptions(id),
 contract_id uuid NOT NULL REFERENCES public.neroxa_contracts(id),
 organization_id uuid NOT NULL,
 mode text NOT NULL CHECK (mode IN ('TEST','PRODUCTION')),
 collector_id text NOT NULL CHECK (collector_id ~ '^[1-9][0-9]{0,17}$'),
 amount_cents bigint NOT NULL CHECK (amount_cents BETWEEN 1 AND 999999999999),
 currency text NOT NULL CHECK (currency='BRL'),
 due_date date NOT NULL,
 state text NOT NULL DEFAULT 'RESERVED' CHECK (state IN ('RESERVED','CREATING','READY','CONFIRMED')),
 preference_id text CHECK (preference_id ~ '^[A-Za-z0-9_-]{1,150}$'),
 payment_id text CHECK (payment_id ~ '^[1-9][0-9]{0,17}$'),
 approved_at timestamptz,
 audit_id uuid REFERENCES public.neroxa_audit_logs(id),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE (billing_id,mode),
 UNIQUE (mode,preference_id),
 UNIQUE (mode,payment_id),
 CHECK ((state IN ('READY','CONFIRMED'))=(preference_id IS NOT NULL)),
 CHECK ((state='CONFIRMED')=(payment_id IS NOT NULL AND approved_at IS NOT NULL)),
 CHECK (mode='PRODUCTION' OR audit_id IS NULL)
);
ALTER TABLE private.neroxa_gateway_intents_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.neroxa_gateway_intents_v1 FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;

-- Lock order: subscription, billing, contract, intent. Same finance locks as manual/renewal.
CREATE FUNCTION private.neroxa_gateway_core_v1(p_mode text,p_operation text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $core$
DECLARE
 v_keys text[]; v_i private.neroxa_gateway_intents_v1%ROWTYPE;
 v_s public.neroxa_subscriptions%ROWTYPE; v_b public.neroxa_billing_records%ROWTYPE;
 v_c public.neroxa_contracts%ROWTYPE; v_sub uuid; v_bill uuid; v_id uuid;
 v_collector text; v_payment text; v_preference text; v_approved timestamptz;
 v_today date:=(clock_timestamp() AT TIME ZONE 'America/Sao_Paulo')::date;
 v_first uuid; v_next date; v_audit uuid;
BEGIN
 IF p_mode NOT IN ('TEST','PRODUCTION') OR p_mode IS NULL OR jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR octet_length(p_input::text)>4096 THEN RAISE EXCEPTION 'Invalid gateway input' USING ERRCODE='22023'; END IF;
 v_keys:=CASE p_operation WHEN 'reserve' THEN ARRAY['billing_id','collector_id'] WHEN 'claim' THEN ARRAY['id'] WHEN 'attach' THEN ARRAY['id','preference_id'] WHEN 'read' THEN ARRAY['id'] WHEN 'confirm' THEN ARRAY['id','payment_id','collector_id','amount_cents','currency','approved_at'] ELSE NULL END;
 IF v_keys IS NULL OR p_input-v_keys<>'{}'::jsonb OR NOT p_input ?& v_keys OR EXISTS(SELECT 1 FROM jsonb_each(p_input)e WHERE jsonb_typeof(e.value) IS DISTINCT FROM CASE WHEN e.key='amount_cents' THEN 'number' ELSE 'string' END) THEN RAISE EXCEPTION 'Invalid gateway fields' USING ERRCODE='22023'; END IF;
 IF p_operation='reserve' THEN
   v_bill:=(p_input->>'billing_id')::uuid; v_collector:=p_input->>'collector_id';
   IF v_collector !~ '^[1-9][0-9]{0,17}$' THEN RAISE EXCEPTION 'Invalid collector' USING ERRCODE='22023'; END IF;
 ELSE
   v_id:=(p_input->>'id')::uuid;
   SELECT billing_id INTO v_bill FROM private.neroxa_gateway_intents_v1 WHERE id=v_id AND mode=p_mode;
   IF NOT FOUND THEN RAISE EXCEPTION 'Intent unavailable' USING ERRCODE='22023'; END IF;
 END IF;
 SELECT subscription_id INTO v_sub FROM public.neroxa_billing_records WHERE id=v_bill;
 SELECT * INTO v_s FROM public.neroxa_subscriptions WHERE id=v_sub FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Subscription unavailable' USING ERRCODE='22023'; END IF;
 SELECT * INTO v_b FROM public.neroxa_billing_records WHERE id=v_bill AND subscription_id=v_sub AND organization_id=v_s.organization_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Billing unavailable' USING ERRCODE='22023'; END IF;
 SELECT * INTO v_c FROM public.neroxa_contracts WHERE id=v_s.contract_id AND client_id=v_s.organization_id AND plan_id=v_s.plan_id FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Contract unavailable' USING ERRCODE='22023'; END IF;
 SELECT * INTO v_i FROM private.neroxa_gateway_intents_v1 WHERE billing_id=v_bill AND mode=p_mode FOR UPDATE;
 IF v_i.id IS NOT NULL AND (v_i.subscription_id IS DISTINCT FROM v_s.id OR v_i.contract_id IS DISTINCT FROM v_c.id OR v_i.organization_id IS DISTINCT FROM v_s.organization_id OR v_i.amount_cents IS DISTINCT FROM (v_b.amount*100)::bigint OR v_i.due_date IS DISTINCT FROM v_b.due_date) THEN RAISE EXCEPTION 'Intent scope conflict' USING ERRCODE='22023'; END IF;
 IF p_operation<>'reserve' AND v_i.id IS DISTINCT FROM v_id THEN RAISE EXCEPTION 'Intent unavailable' USING ERRCODE='22023'; END IF;

 -- Read/replay is non-mutating. A different payment for the same intent is rejected.
 IF p_operation='read' THEN
   RETURN jsonb_build_object('id',v_i.id,'billingId',v_i.billing_id,'amountCents',v_i.amount_cents,'currency',v_i.currency,'mode',v_i.mode,'state',v_i.state);
 END IF;
 IF p_operation='confirm' THEN
   v_payment:=p_input->>'payment_id'; v_collector:=p_input->>'collector_id';
   IF v_payment !~ '^[1-9][0-9]{0,17}$' OR v_collector IS DISTINCT FROM v_i.collector_id OR p_input->>'currency' IS DISTINCT FROM v_i.currency OR p_input->>'amount_cents' !~ '^[1-9][0-9]{0,11}$' OR (p_input->>'amount_cents')::bigint IS DISTINCT FROM v_i.amount_cents THEN RAISE EXCEPTION 'Provider proof mismatch' USING ERRCODE='22023'; END IF;
   v_approved:=(p_input->>'approved_at')::timestamptz;
   IF NOT isfinite(v_approved) OR v_approved<v_i.created_at-interval '5 minutes' OR v_approved>clock_timestamp()+interval '5 minutes' THEN RAISE EXCEPTION 'Provider timestamp mismatch' USING ERRCODE='22023'; END IF;
   IF v_i.state='CONFIRMED' THEN
     IF v_i.payment_id IS DISTINCT FROM v_payment OR v_i.approved_at IS DISTINCT FROM v_approved THEN RAISE EXCEPTION 'Conflicting payment replay' USING ERRCODE='22023'; END IF;
     RETURN jsonb_build_object('id',v_i.id,'billing_id',v_bill,'state','CONFIRMED','mode',p_mode,'changed',false,'audit_id',v_i.audit_id);
   END IF;
 END IF;

 -- Both modes verify the actual signed recurring contract. TEST never updates public finance.
 IF v_s.status NOT IN ('TRIAL','ACTIVE','PAST_DUE') OR v_b.status NOT IN ('PENDING','OVERDUE') OR v_s.gateway_provider IS NOT NULL OR v_s.gateway_subscription_id IS NOT NULL OR v_s.checkout_url IS NOT NULL OR v_c.status<>'ACTIVE' OR v_c.signature_status<>'SIGNED' OR v_c.commercial_model<>'SUBSCRIPTION' OR v_c.currency<>'BRL' OR v_c.billing_period IS NULL OR v_c.billing_period NOT IN ('MONTHLY','YEARLY') OR v_c.recurring_value IS NULL OR v_c.recurring_value<=0 OR v_s.price IS DISTINCT FROM v_c.recurring_value OR v_b.amount IS DISTINCT FROM v_c.recurring_value OR v_s.current_period_start IS NULL OR v_s.current_period_end IS NULL OR (v_c.ended_at IS NOT NULL AND v_b.due_date>=v_c.ended_at) THEN RAISE EXCEPTION 'Contract or billing not eligible' USING ERRCODE='22023'; END IF;
 IF v_b.gateway_payment_id IS NOT NULL OR v_b.gateway_event_id IS NOT NULL OR (p_mode='TEST' AND v_b.gateway_provider IS NOT NULL) OR (p_mode='PRODUCTION' AND v_b.gateway_provider IS DISTINCT FROM CASE WHEN v_i.id IS NULL THEN NULL ELSE 'MERCADO_PAGO' END) THEN RAISE EXCEPTION 'Gateway ownership conflict' USING ERRCODE='22023'; END IF;
 SELECT id INTO v_first FROM public.neroxa_billing_records WHERE subscription_id=v_sub AND status IN ('PENDING','OVERDUE') ORDER BY due_date,created_at,id LIMIT 1;
 IF v_first IS DISTINCT FROM v_bill OR v_b.reference_month IS DISTINCT FROM date_trunc('month',v_b.due_date::timestamp)::date OR (v_s.status='TRIAL' AND (v_b.due_date IS DISTINCT FROM v_s.current_period_start OR v_s.current_period_end<=v_today)) OR (v_s.status IN ('ACTIVE','PAST_DUE') AND (v_b.due_date IS DISTINCT FROM v_s.current_period_end OR v_b.due_date>v_today OR NOT EXISTS(SELECT 1 FROM public.neroxa_billing_records WHERE subscription_id=v_sub AND organization_id=v_s.organization_id AND due_date=v_s.current_period_start AND amount=v_c.recurring_value AND status='PAID'))) THEN RAISE EXCEPTION 'Wrong billing period' USING ERRCODE='22023'; END IF;
 IF v_s.status IN ('TRIAL','PAST_DUE') AND EXISTS(SELECT 1 FROM public.neroxa_system_instances WHERE subscription_id=v_sub AND status<>'ACTIVE') THEN RAISE EXCEPTION 'Instance lifecycle review required' USING ERRCODE='22023'; END IF;

 IF p_operation='reserve' THEN
   IF v_i.id IS NULL THEN
     INSERT INTO private.neroxa_gateway_intents_v1(billing_id,subscription_id,contract_id,organization_id,mode,collector_id,amount_cents,currency,due_date)
       VALUES(v_bill,v_sub,v_c.id,v_s.organization_id,p_mode,v_collector,(v_b.amount*100)::bigint,'BRL',v_b.due_date) RETURNING * INTO v_i;
     IF p_mode='PRODUCTION' THEN
       UPDATE public.neroxa_billing_records SET gateway_provider='MERCADO_PAGO',gateway_status='RESERVED' WHERE id=v_bill;
       INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
         VALUES(NULL,v_s.organization_id,'GATEWAY_INTENT_RESERVED','BILLING_RECORD',v_bill,jsonb_build_object('source','GATEWAY_SERVICE','intent_id',v_i.id));
     END IF;
   ELSIF v_i.collector_id IS DISTINCT FROM v_collector THEN RAISE EXCEPTION 'Collector conflict' USING ERRCODE='22023';
   END IF;
 ELSIF p_operation='claim' THEN
   IF v_i.state<>'RESERVED' THEN RAISE EXCEPTION 'Preference creation already claimed; reconcile before retry' USING ERRCODE='22023'; END IF;
   UPDATE private.neroxa_gateway_intents_v1 SET state='CREATING' WHERE id=v_i.id RETURNING * INTO v_i;
 ELSIF p_operation='attach' THEN
   v_preference:=p_input->>'preference_id';
   IF v_preference !~ '^[A-Za-z0-9_-]{1,150}$' OR NOT (v_i.state='CREATING' OR (v_i.state='READY' AND v_i.preference_id=v_preference)) THEN RAISE EXCEPTION 'Preference conflict' USING ERRCODE='22023'; END IF;
   UPDATE private.neroxa_gateway_intents_v1 SET state='READY',preference_id=v_preference WHERE id=v_i.id RETURNING * INTO v_i;
 ELSIF p_operation='confirm' THEN
   IF v_i.state<>'READY' THEN RAISE EXCEPTION 'Preference not attached' USING ERRCODE='22023'; END IF;
   IF p_mode='PRODUCTION' THEN
     -- Refuse legacy duplicates as well as the private ledger's unique payment key.
     PERFORM pg_advisory_xact_lock(hashtextextended('NEROXA_MP_PAYMENT:'||v_payment,0));
     IF EXISTS(SELECT 1 FROM public.neroxa_billing_records WHERE gateway_provider='MERCADO_PAGO' AND gateway_payment_id=v_payment) THEN RAISE EXCEPTION 'Payment already allocated' USING ERRCODE='22023'; END IF;
     UPDATE public.neroxa_billing_records SET status='PAID',paid_at=v_approved,payment_method='MERCADO_PAGO',gateway_payment_id=v_payment,gateway_status='APPROVED' WHERE id=v_bill;
     IF v_s.status='TRIAL' THEN
       UPDATE public.neroxa_subscriptions SET status='ACTIVE' WHERE id=v_sub;
     ELSE
       v_next:=CASE WHEN v_c.billing_period='YEARLY' THEN (v_s.current_period_end+interval '1 year')::date ELSE (v_s.current_period_end+interval '1 month')::date END;
       UPDATE public.neroxa_subscriptions SET status=CASE WHEN v_next<=v_today THEN 'PAST_DUE'::public.neroxa_subscription_status ELSE 'ACTIVE'::public.neroxa_subscription_status END,current_period_start=v_s.current_period_end,current_period_end=v_next WHERE id=v_sub;
     END IF;
     INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
       VALUES(NULL,v_s.organization_id,'GATEWAY_PAYMENT_CONFIRMED','BILLING_RECORD',v_bill,jsonb_build_object('source','GATEWAY_SERVICE','intent_id',v_i.id,'status','PAID')) RETURNING id INTO v_audit;
     IF v_audit IS NULL THEN RAISE EXCEPTION 'Missing payment audit'; END IF;
   END IF;
   UPDATE private.neroxa_gateway_intents_v1 SET state='CONFIRMED',payment_id=v_payment,approved_at=v_approved,audit_id=v_audit WHERE id=v_i.id RETURNING * INTO v_i;
   RETURN jsonb_build_object('id',v_i.id,'billing_id',v_bill,'state',v_i.state,'mode',p_mode,'changed',true,'audit_id',v_audit);
 END IF;
 RETURN jsonb_build_object('id',v_i.id,'billingId',v_i.billing_id,'amountCents',v_i.amount_cents,'currency',v_i.currency,'mode',v_i.mode,'state',v_i.state);
END
$core$;
REVOKE ALL ON FUNCTION private.neroxa_gateway_core_v1(text,text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;

-- No role is created here. The four future dedicated login identities are not interchangeable.
CREATE FUNCTION private.neroxa_gateway_service_v1(p_operation text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $service$
DECLARE v_mode text; v_role text:=session_user::text;
BEGIN
 IF current_database()<>'postgres' OR NOT coalesce((SELECT ssl FROM pg_catalog.pg_stat_ssl WHERE pid=pg_backend_pid()),false) THEN RAISE EXCEPTION 'Gateway TLS required' USING ERRCODE='42501'; END IF;
 IF v_role IN ('neroxa_mp_test_checkout','neroxa_mp_test_webhook') THEN v_mode:='TEST';
 ELSIF v_role IN ('neroxa_mp_live_checkout','neroxa_mp_live_webhook') THEN v_mode:='PRODUCTION';
 ELSE RAISE EXCEPTION 'Dedicated gateway identity required' USING ERRCODE='42501'; END IF;
 IF (v_role IN ('neroxa_mp_test_checkout','neroxa_mp_live_checkout') AND p_operation NOT IN ('reserve','claim','attach','read')) OR (v_role IN ('neroxa_mp_test_webhook','neroxa_mp_live_webhook') AND p_operation NOT IN ('read','confirm')) THEN RAISE EXCEPTION 'Gateway operation denied' USING ERRCODE='42501'; END IF;
 RETURN private.neroxa_gateway_core_v1(v_mode,p_operation,p_input);
END
$service$;
REVOKE ALL ON FUNCTION private.neroxa_gateway_service_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
COMMIT;
