BEGIN;
SELECT set_config('fixture.phase', :'phase', true);
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000001',true);
SELECT set_config('fixture.session','20000000-0000-4000-8000-000000000001',true);
SELECT set_config('fixture.aal','aal2',true);
SELECT set_config('fixture.plan',(SELECT id::text FROM public.neroxa_plans WHERE slug='essencial-neroxa-food'),true);
SELECT set_config('fixture.custom_plan',coalesce((SELECT id::text FROM public.neroxa_plans WHERE slug='food-personalizado'),''),true);
INSERT INTO public.neroxa_proposals(id,client_id,plan_id,system_id,status,commercial_model,
 billing_period,recurring_value,setup_value,currency,version,title,valid_until)
SELECT '60000000-0000-4000-8000-000000000003',client_id,plan_id,system_id,'DRAFT',commercial_model,
 billing_period,recurring_value,setup_value,currency,version,'Fixture link',current_date+1
FROM public.neroxa_proposals WHERE id='60000000-0000-4000-8000-000000000002';
SET LOCAL ROLE authenticated;
DO $test$
BEGIN
 UPDATE public.neroxa_proposals SET notes='preserved' WHERE id='60000000-0000-4000-8000-000000000002';
 IF NOT FOUND THEN RAISE EXCEPTION 'LEGACY_PROPOSAL_UPDATE'; END IF;
 UPDATE public.neroxa_contracts SET customer_signer_name='preserved' WHERE id='70000000-0000-4000-8000-000000000002';
 IF NOT FOUND THEN RAISE EXCEPTION 'LEGACY_CONTRACT_UPDATE'; END IF;
END $test$;
SET LOCAL ROLE neroxa_commercial_master_runtime;
DO $test$
DECLARE link jsonb; result jsonb;
BEGIN
 link:=private.neroxa_issue_customer_link_v1('proposal','{"id":"60000000-0000-4000-8000-000000000003"}');
 result:=private.neroxa_customer_link_v1('proposal',jsonb_build_object('token',link->>'token'));
 IF result->>'status' IS DISTINCT FROM 'SENT' OR (result->>'recurring_value')::numeric IS DISTINCT FROM 79.90
 THEN RAISE EXCEPTION 'LEGACY_LINK_READ'; END IF;
 result:=private.neroxa_customer_link_v1('respond',jsonb_build_object('token',link->>'token','action','ACCEPTED'));
 IF result->>'status' IS DISTINCT FROM 'ACCEPTED' THEN RAISE EXCEPTION 'LEGACY_LINK_RESPONSE'; END IF;
END $test$;
SET LOCAL ROLE fixture_checkout_writer;
INSERT INTO public.neroxa_checkout_sessions(plan_id,amount) VALUES(current_setting('fixture.plan')::uuid,229.80);
DO $test$
BEGIN
 IF current_setting('fixture.phase')='installed' THEN
  BEGIN
   INSERT INTO public.neroxa_checkout_sessions(plan_id,amount) VALUES(current_setting('fixture.custom_plan')::uuid,0);
   RAISE EXCEPTION 'CUSTOM_CHECKOUT_WAS_ALLOWED' USING ERRCODE='P0002';
  EXCEPTION WHEN check_violation THEN
   IF SQLERRM <> 'CUSTOM_CHECKOUT_REQUIRES_NEGOTIATION' THEN RAISE; END IF;
  END;
 END IF;
END $test$;
RESET ROLE;
INSERT INTO public.neroxa_contracts(id,client_id,proposal_id,plan_id,system_id,status,
 signature_status,commercial_model,billing_period,recurring_value,setup_value,currency,
 version,title,contract_number)
SELECT '70000000-0000-4000-8000-000000000003',client_id,id,plan_id,system_id,'DRAFT',
 'NOT_SENT',commercial_model,billing_period,recurring_value,setup_value,currency,
 version,'Fixture signature','FIX-SIGNATURE'
FROM public.neroxa_proposals WHERE id='60000000-0000-4000-8000-000000000003';
SET LOCAL ROLE authenticated;
DO $test$
BEGIN
 IF public.send_neroxa_contract_for_signature('70000000-0000-4000-8000-000000000003')
    IS DISTINCT FROM '70000000-0000-4000-8000-000000000003'::uuid
 THEN RAISE EXCEPTION 'LEGACY_SIGNATURE_REQUEST'; END IF;
END $test$;
-- Model the customer signature handoff. The provider signing function is the
-- captured official definition; the customer Auth transaction is outside this fixture.
UPDATE public.neroxa_contracts SET signature_status='PENDING_NEROXA',customer_signed_at=now()
 WHERE id='70000000-0000-4000-8000-000000000003';
DO $test$
BEGIN
 IF NOT public.sign_neroxa_contract('70000000-0000-4000-8000-000000000003','Fixture Provider','Fixture')
 THEN RAISE EXCEPTION 'LEGACY_SIGNATURE_PROVIDER'; END IF;
 IF (SELECT signature_status FROM public.neroxa_contracts
    WHERE id='70000000-0000-4000-8000-000000000003') IS DISTINCT FROM 'SIGNED'
 THEN RAISE EXCEPTION 'LEGACY_SIGNATURE_PROVIDER_READBACK'; END IF;
END $test$;
RESET ROLE;
SELECT set_config('neroxa.implementation_write_path','official',true);
INSERT INTO public.neroxa_system_instances(organization_id,plan_id,system_id,name,slug,system_type)
 VALUES('30000000-0000-4000-8000-000000000002',current_setting('fixture.plan')::uuid,
 '40000000-0000-4000-8000-000000000001','Fixture Food','fixture-legacy-food','FOOD');
-- The official legacy activation creates one trial subscription and one
-- pending internal bill. No payment provider is present in this lab.
SELECT public.activate_neroxa_contract_and_subscription('70000000-0000-4000-8000-000000000002');
DO $test$
BEGIN
 IF (SELECT count(*) FROM public.neroxa_subscriptions WHERE contract_id='70000000-0000-4000-8000-000000000002' AND status='TRIAL')<>1
 OR (SELECT count(*) FROM public.neroxa_billing_records b JOIN public.neroxa_subscriptions s ON s.id=b.subscription_id
     WHERE s.contract_id='70000000-0000-4000-8000-000000000002' AND b.status='PENDING' AND b.amount=79.90)<>1
 THEN RAISE EXCEPTION 'LEGACY_ACTIVATION_OR_INTERNAL_BILL'; END IF;
END $test$;
ROLLBACK;
\echo LEGACY_DIFFERENTIAL_PASS
