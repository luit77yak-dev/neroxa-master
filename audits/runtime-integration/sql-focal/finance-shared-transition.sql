BEGIN;
-- REVIEW ONLY. Shared paid-period transition, owner-only, no new login/grant.
CREATE FUNCTION private.neroxa_advance_paid_period_v1(p_sub uuid,p_bill uuid)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $core$
DECLARE
 s public.neroxa_subscriptions%ROWTYPE; b public.neroxa_billing_records%ROWTYPE;
 c public.neroxa_contracts%ROWTYPE; next_date date;
 today date:=(clock_timestamp() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
 SELECT * INTO s FROM public.neroxa_subscriptions WHERE id=p_sub FOR UPDATE;
 IF NOT FOUND OR s.status NOT IN ('TRIAL','ACTIVE','PAST_DUE') THEN RAISE EXCEPTION 'Subscription not eligible' USING ERRCODE='22023'; END IF;
 SELECT * INTO b FROM public.neroxa_billing_records WHERE id=p_bill AND subscription_id=s.id AND organization_id=s.organization_id FOR UPDATE;
 IF NOT FOUND OR b.status<>'PAID' OR b.paid_at IS NULL THEN RAISE EXCEPTION 'Paid billing required' USING ERRCODE='22023'; END IF;
 SELECT * INTO c FROM public.neroxa_contracts WHERE id=s.contract_id AND client_id=s.organization_id AND plan_id=s.plan_id AND status='ACTIVE' AND signature_status='SIGNED' AND commercial_model='SUBSCRIPTION' FOR SHARE;
 IF NOT FOUND OR c.billing_period IS NULL OR c.billing_period NOT IN ('MONTHLY','YEARLY') OR c.recurring_value IS NULL OR c.recurring_value<=0 OR s.price IS DISTINCT FROM c.recurring_value OR b.amount IS DISTINCT FROM c.recurring_value OR s.current_period_start IS NULL OR s.current_period_end IS NULL OR (c.ended_at IS NOT NULL AND b.due_date>=c.ended_at) THEN RAISE EXCEPTION 'Frozen contract mismatch' USING ERRCODE='22023'; END IF;
 IF s.status IN ('TRIAL','PAST_DUE') AND EXISTS(SELECT 1 FROM public.neroxa_system_instances WHERE subscription_id=s.id AND status<>'ACTIVE') THEN RAISE EXCEPTION 'Instance lifecycle review required' USING ERRCODE='22023'; END IF;
 IF s.status='TRIAL' THEN
   IF b.due_date IS DISTINCT FROM s.current_period_start OR s.current_period_end<=today THEN RAISE EXCEPTION 'Wrong first period' USING ERRCODE='22023'; END IF;
   UPDATE public.neroxa_subscriptions SET status='ACTIVE' WHERE id=s.id;
 ELSE
   IF b.due_date IS DISTINCT FROM s.current_period_end OR b.due_date>today OR NOT EXISTS(SELECT 1 FROM public.neroxa_billing_records WHERE subscription_id=s.id AND organization_id=s.organization_id AND due_date=s.current_period_start AND amount=c.recurring_value AND status='PAID') THEN RAISE EXCEPTION 'Wrong renewal period' USING ERRCODE='22023'; END IF;
   next_date:=CASE WHEN c.billing_period='YEARLY' THEN (s.current_period_end+interval '1 year')::date ELSE (s.current_period_end+interval '1 month')::date END;
   UPDATE public.neroxa_subscriptions SET status=CASE WHEN next_date<=today THEN 'PAST_DUE'::public.neroxa_subscription_status ELSE 'ACTIVE'::public.neroxa_subscription_status END,current_period_start=s.current_period_end,current_period_end=next_date WHERE id=s.id;
 END IF;
END
$core$;
REVOKE ALL ON FUNCTION private.neroxa_advance_paid_period_v1(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
-- Preserve source archive. This is the reviewed replacement of the existing finance entry.
CREATE OR REPLACE FUNCTION private.neroxa_master_finance_v1(p_operation text,p_input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE
 v_user uuid:=auth.uid(); v_session uuid; v_role public.neroxa_platform_role;
 v_keys text[]; v_id uuid; v_org uuid; v_sub_id uuid; v_audit uuid;
 v_b public.neroxa_billing_records%ROWTYPE; v_s public.neroxa_subscriptions%ROWTYPE;
 v_c public.neroxa_contracts%ROWTYPE; v_p public.neroxa_plans%ROWTYPE;
 v_method text; v_reference text; v_action text; v_resource text; v_next date;
 v_result jsonb; v_next_status text; v_first uuid;
 v_today date:=(clock_timestamp() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
 IF jsonb_typeof(p_input) IS DISTINCT FROM 'object' OR octet_length(p_input::text)>65536 THEN RAISE EXCEPTION 'Invalid payload' USING ERRCODE='22023'; END IF;
 IF v_user IS NULL OR auth.jwt()->>'role' IS DISTINCT FROM 'authenticated' OR auth.jwt()->>'aal' IS DISTINCT FROM 'aal2' OR coalesce(auth.jwt()->>'session_id','') !~ '^[0-9a-fA-F-]{36}$' OR coalesce(auth.jwt()->>'exp','') !~ '^[0-9]{1,12}$' THEN RAISE EXCEPTION 'Session denied' USING ERRCODE='42501'; END IF;
 v_session:=(auth.jwt()->>'session_id')::uuid;
 IF (auth.jwt()->>'exp')::bigint<=extract(epoch from clock_timestamp()) OR NOT EXISTS(SELECT 1 FROM auth.sessions WHERE id=v_session AND user_id=v_user) THEN RAISE EXCEPTION 'Session denied' USING ERRCODE='42501'; END IF;
 SELECT role INTO v_role FROM public.neroxa_platform_members WHERE user_id=v_user AND active;
 IF v_role IS NULL OR v_role NOT IN ('SUPER_ADMIN','ADMIN','FINANCE') THEN RAISE EXCEPTION 'Platform denied' USING ERRCODE='42501'; END IF;
 IF p_operation IN ('finance-overview','register-payment','cancel-billing','process-renewal','issue-orders-payment-link') AND v_role NOT IN ('SUPER_ADMIN','FINANCE') THEN RAISE EXCEPTION 'Finance denied' USING ERRCODE='42501'; END IF;
 IF p_operation='activate-subscription' AND v_role NOT IN ('SUPER_ADMIN','ADMIN') THEN RAISE EXCEPTION 'Activation denied' USING ERRCODE='42501'; END IF;
 IF p_operation='issue-orders-payment-link' THEN RETURN private.neroxa_issue_orders_payment_link_v1(p_input); END IF;
 v_keys:=CASE p_operation WHEN 'finance-overview' THEN ARRAY[]::text[] WHEN 'subscription-overview' THEN ARRAY[]::text[] WHEN 'activatable-contracts' THEN ARRAY[]::text[] WHEN 'activate-subscription' THEN ARRAY['id'] WHEN 'register-payment' THEN ARRAY['id','method','reference'] WHEN 'cancel-billing' THEN ARRAY['id'] WHEN 'subscription-status' THEN ARRAY['id','status'] WHEN 'process-renewal' THEN ARRAY['id'] ELSE NULL END;
 IF v_keys IS NULL OR p_input-v_keys<>'{}'::jsonb OR NOT p_input ?& v_keys OR EXISTS(SELECT 1 FROM jsonb_each(p_input) e WHERE jsonb_typeof(e.value) IS DISTINCT FROM 'string') THEN RAISE EXCEPTION 'Invalid fields' USING ERRCODE='22023'; END IF;
 IF p_operation='subscription-overview' THEN
   SELECT jsonb_build_object(
    'plans',(SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT id,name,slug,description,active,system_id,billing_period,price_monthly,setup_price,commercial_model,maintenance_price,gateway_provider,gateway_plan_id,gateway_status,gateway_synced_at FROM public.neroxa_plans ORDER BY active DESC,name,id LIMIT 1001)x),
    'subscriptions',(SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT id,organization_id,contract_id,plan_id,status,price,started_at,current_period_end,updated_at,gateway_provider,gateway_subscription_id,gateway_status,NULL::text AS checkout_url,gateway_synced_at FROM public.neroxa_subscriptions ORDER BY updated_at DESC,id LIMIT 1001)x),
    'clients',(SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT id,legal_name,trade_name,status FROM public.neroxa_clients ORDER BY updated_at DESC,id LIMIT 1001)x),
    'billing',(SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT id,subscription_id,organization_id,reference_month,amount,due_date,status,paid_at,payment_method,gateway_status,gateway_payment_id,created_at FROM public.neroxa_billing_records ORDER BY due_date DESC,id LIMIT 1001)x)) INTO v_result;
 ELSIF p_operation='activatable-contracts' THEN
   SELECT jsonb_build_object('contracts',coalesce(jsonb_agg(to_jsonb(x)),'[]')) INTO v_result FROM (SELECT id,client_id,title,contract_number,plan_id,commercial_model,billing_period,recurring_value,status FROM public.neroxa_contracts WHERE status='DRAFT' AND signature_status='SIGNED' AND commercial_model='SUBSCRIPTION' ORDER BY updated_at DESC,id LIMIT 1001)x;
 ELSIF p_operation='finance-overview' THEN
   SELECT jsonb_build_object(
    'billing',(SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT id,organization_id,subscription_id,reference_month,amount,due_date,paid_at,status,payment_method,external_id,created_at,updated_at,gateway_provider,gateway_payment_id,gateway_status,gateway_event_id FROM public.neroxa_billing_records ORDER BY due_date,id LIMIT 1001)x),
    'clients',(SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT id,legal_name,trade_name FROM public.neroxa_clients ORDER BY updated_at DESC,id LIMIT 1001)x),
    'subscriptions',(SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT id,plan_id,contract_id FROM public.neroxa_subscriptions ORDER BY id LIMIT 1001)x),
    'plans',(SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT id,name,description,billing_period,commercial_model FROM public.neroxa_plans ORDER BY id LIMIT 1001)x),
    'contracts',(SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT id,contract_number,title,status,plan_id FROM public.neroxa_contracts ORDER BY id LIMIT 1001)x),
    'audits',(SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT id,action,resource_type,resource_id,jsonb_build_object('source',details->>'source','status',details->>'status') AS details,created_at FROM public.neroxa_audit_logs WHERE resource_type='BILLING_RECORD' ORDER BY created_at DESC,id LIMIT 200)x)) INTO v_result;
 END IF;
 IF v_result IS NOT NULL THEN
   IF EXISTS(SELECT 1 FROM jsonb_each(v_result) e WHERE jsonb_array_length(e.value)>1000) THEN RAISE EXCEPTION 'Pagination required' USING ERRCODE='54000'; END IF;
   RETURN v_result;
 END IF;
 v_id:=(p_input->>'id')::uuid;
 IF p_operation='activate-subscription' THEN
   SELECT * INTO v_c FROM public.neroxa_contracts WHERE id=v_id FOR UPDATE;
   IF NOT FOUND OR v_c.commercial_model<>'SUBSCRIPTION' THEN RAISE EXCEPTION 'Recurring contract required' USING ERRCODE='22023'; END IF;
   v_org:=v_c.client_id;
   v_sub_id:=public.activate_neroxa_contract_and_subscription(v_id);
   IF v_sub_id IS NULL OR NOT EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE id=v_sub_id AND organization_id=v_org AND contract_id=v_id) THEN RAISE EXCEPTION 'Activation not confirmed'; END IF;
   v_action:='CONTRACT_STATUS_CHANGED'; v_resource:='CONTRACT';
 ELSIF p_operation='process-renewal' THEN
   RETURN private.neroxa_process_renewal_core_v1(v_id,v_user);
 ELSIF p_operation='subscription-status' THEN
   SELECT * INTO v_s FROM public.neroxa_subscriptions WHERE id=v_id FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Subscription missing' USING ERRCODE='22023'; END IF;
   v_org:=v_s.organization_id; v_sub_id:=v_s.id; v_next_status:=p_input->>'status';
   IF NOT ((v_s.status='TRIAL' AND v_next_status='CANCELLED') OR (v_s.status='ACTIVE' AND v_next_status IN ('PAUSED','CANCELLED')) OR (v_s.status='PAUSED' AND v_next_status IN ('ACTIVE','CANCELLED')) OR (v_s.status='PAST_DUE' AND v_next_status='CANCELLED')) THEN RAISE EXCEPTION 'Invalid transition; payment required for activation' USING ERRCODE='22023'; END IF;
   IF v_next_status='ACTIVE' AND (v_s.current_period_end IS NULL OR v_s.current_period_end<=v_today OR NOT EXISTS(SELECT 1 FROM public.neroxa_contracts WHERE id=v_s.contract_id AND client_id=v_org AND status='ACTIVE' AND signature_status='SIGNED' AND commercial_model='SUBSCRIPTION') OR NOT EXISTS(SELECT 1 FROM public.neroxa_billing_records WHERE subscription_id=v_sub_id AND organization_id=v_org AND due_date=v_s.current_period_start AND status='PAID') OR EXISTS(SELECT 1 FROM public.neroxa_system_instances WHERE subscription_id=v_sub_id AND status<>'ACTIVE')) THEN RAISE EXCEPTION 'Resume requires paid current period and verified instance lifecycle' USING ERRCODE='22023'; END IF;
   UPDATE public.neroxa_subscriptions SET status=v_next_status::public.neroxa_subscription_status,cancelled_at=CASE WHEN v_next_status='CANCELLED' THEN now() ELSE NULL END WHERE id=v_id;
   v_action:='SUBSCRIPTION_STATUS_CHANGED'; v_resource:='SUBSCRIPTION';
 ELSE
   -- Serialize finance changes on the subscription before locking its billing row.
   SELECT subscription_id INTO v_sub_id FROM public.neroxa_billing_records WHERE id=v_id;
   SELECT * INTO v_s FROM public.neroxa_subscriptions WHERE id=v_sub_id FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Subscription missing' USING ERRCODE='22023'; END IF;
   SELECT * INTO v_b FROM public.neroxa_billing_records WHERE id=v_id AND subscription_id=v_s.id AND organization_id=v_s.organization_id FOR UPDATE;
   IF NOT FOUND OR v_b.status NOT IN ('PENDING','OVERDUE') OR v_b.gateway_provider IS NOT NULL OR v_b.gateway_payment_id IS NOT NULL OR v_b.gateway_event_id IS NOT NULL THEN RAISE EXCEPTION 'Billing not eligible for manual action' USING ERRCODE='22023'; END IF;
   v_org:=v_s.organization_id; v_resource:='BILLING_RECORD';
   IF p_operation='cancel-billing' THEN
     UPDATE public.neroxa_billing_records SET status='CANCELLED',paid_at=NULL WHERE id=v_id;
     v_action:='BILLING_STATUS_CHANGED';
   ELSIF p_operation='register-payment' THEN
     v_method:=btrim(p_input->>'method'); v_reference:=btrim(p_input->>'reference');
     IF length(v_method) NOT BETWEEN 1 AND 80 OR length(v_reference) NOT BETWEEN 1 AND 200 OR v_s.status NOT IN ('TRIAL','ACTIVE','PAST_DUE') OR v_s.gateway_provider IS NOT NULL OR v_s.gateway_subscription_id IS NOT NULL OR v_s.checkout_url IS NOT NULL THEN RAISE EXCEPTION 'Manual reconciliation requires reference and open non-gateway subscription' USING ERRCODE='22023'; END IF;
     SELECT * INTO v_c FROM public.neroxa_contracts WHERE id=v_s.contract_id AND client_id=v_org AND plan_id=v_s.plan_id AND status='ACTIVE' AND signature_status='SIGNED' AND commercial_model='SUBSCRIPTION' FOR SHARE;
     IF NOT FOUND OR v_c.billing_period IS NULL OR v_c.billing_period NOT IN ('MONTHLY','YEARLY') OR v_c.recurring_value IS NULL OR v_c.recurring_value<=0 OR v_s.price IS DISTINCT FROM v_c.recurring_value OR v_b.amount IS DISTINCT FROM v_c.recurring_value OR (v_c.ended_at IS NOT NULL AND v_b.due_date>=v_c.ended_at) THEN RAISE EXCEPTION 'Frozen contract mismatch' USING ERRCODE='22023'; END IF;
     SELECT id INTO v_first FROM public.neroxa_billing_records WHERE subscription_id=v_sub_id AND status IN ('PENDING','OVERDUE') ORDER BY due_date,created_at,id LIMIT 1;
     IF v_first IS DISTINCT FROM v_id OR v_b.reference_month IS DISTINCT FROM date_trunc('month',v_b.due_date::timestamp)::date OR (v_s.status='TRIAL' AND v_b.due_date IS DISTINCT FROM v_s.current_period_start) OR (v_s.status IN ('ACTIVE','PAST_DUE') AND (v_b.due_date IS DISTINCT FROM v_s.current_period_end OR v_b.due_date>v_today OR NOT EXISTS(SELECT 1 FROM public.neroxa_billing_records WHERE subscription_id=v_sub_id AND organization_id=v_org AND due_date=v_s.current_period_start AND amount=v_c.recurring_value AND status='PAID'))) THEN RAISE EXCEPTION 'Wrong billing period' USING ERRCODE='22023'; END IF;
     IF v_s.status='TRIAL' AND v_s.current_period_end<=v_today THEN RAISE EXCEPTION 'Expired first period; manual review required' USING ERRCODE='22023'; END IF;
     IF v_s.status IN ('TRIAL','PAST_DUE') AND EXISTS(SELECT 1 FROM public.neroxa_system_instances WHERE subscription_id=v_sub_id AND status<>'ACTIVE') THEN RAISE EXCEPTION 'Instance lifecycle review required before payment activation' USING ERRCODE='22023'; END IF;
     UPDATE public.neroxa_billing_records SET status='PAID',paid_at=now(),payment_method=v_method,external_id=v_reference WHERE id=v_id;
     PERFORM private.neroxa_advance_paid_period_v1(v_sub_id,v_id);
     v_action:='BILLING_PAYMENT_REGISTERED';
   ELSE RAISE EXCEPTION 'Operation denied' USING ERRCODE='22023'; END IF;
 END IF;
 v_audit:=public.record_neroxa_audit(v_action,v_resource,v_id,v_org,jsonb_build_object('source','FINANCE_ADMIN','operation',p_operation,'subscription_id',v_sub_id,'status',CASE p_operation WHEN 'register-payment' THEN 'PAID' WHEN 'cancel-billing' THEN 'CANCELLED' ELSE v_next_status END,'payment_method',v_method,'external_id',v_reference));
 IF v_audit IS NULL THEN RAISE EXCEPTION 'Missing audit'; END IF;
 RETURN jsonb_build_object('id',v_id,'organization_id',v_org,'subscription_id',v_sub_id,'audit_id',v_audit,'committed',true);
END
$function$;
REVOKE ALL ON FUNCTION private.neroxa_master_finance_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;
COMMIT;
