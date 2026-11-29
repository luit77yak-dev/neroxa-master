-- Install exclusively on the isolated Orders sandbox. Never on commercial or LAB.
DO $guard$
BEGIN
 IF current_database()<>'postgres' OR NOT EXISTS(SELECT 1 FROM public.neroxa_billing_records WHERE id='4bc7c033-9d09-4627-aff7-f7feed2dcc61' AND status='PENDING' AND amount=99) OR (SELECT count(*) FROM public.neroxa_billing_records)<>1 OR EXISTS(SELECT 1 FROM auth.users) OR EXISTS(SELECT 1 FROM private.neroxa_orders_test_intents_v1) THEN RAISE EXCEPTION 'Wrong sandbox'; END IF;
END $guard$;
CREATE FUNCTION private.neroxa_orders_test_identity_v1()
RETURNS text LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT 'ectpwklbhgxysccjhbhe'::text $$;
REVOKE ALL ON FUNCTION private.neroxa_orders_test_identity_v1() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.neroxa_orders_test_identity_v1() TO neroxa_orders_test_checkout,neroxa_orders_test_webhook;
