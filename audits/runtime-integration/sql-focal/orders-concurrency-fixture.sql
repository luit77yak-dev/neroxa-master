-- Synthetic committed fixture for independent sessions in the disposable CI database.
BEGIN;
INSERT INTO auth.sessions VALUES('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002');
INSERT INTO public.neroxa_platform_members(user_id,role) VALUES('00000000-0000-4000-8000-000000000002','ADMIN');
INSERT INTO public.neroxa_systems(id,name,slug,system_type) VALUES('00000000-0000-4000-8000-000000000003','Synthetic Food','synthetic-food','FOOD');
INSERT INTO public.neroxa_plans(id,name,slug,system_id,price_monthly) VALUES('00000000-0000-4000-8000-000000000004','Synthetic plan','synthetic-plan','00000000-0000-4000-8000-000000000003',99);
INSERT INTO public.neroxa_platform_settings(key,value) VALUES('legal_profile','{"legal_name":"Synthetic Provider","tax_id":"00000000000","signer_name":"Synthetic Operator","signer_role":"Admin"}');
SELECT set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-4000-8000-000000000002','session_id','00000000-0000-4000-8000-000000000001','role','authenticated','aal','aal2','exp',extract(epoch from now())::bigint+600)::text,true);
DO $$
DECLARE org uuid; prop uuid; contract uuid; sub uuid; receipt jsonb; cap text;
BEGIN
 receipt:=private.neroxa_master_onboarding_v1('create-client','{"legal_name":"Synthetic Shop","trade_name":null,"tax_id":null,"notes":null}');
 org:=(receipt->>'id')::uuid;
 receipt:=private.neroxa_master_sales_v1('create-proposal',jsonb_build_object('client_id',org,'plan_id','00000000-0000-4000-8000-000000000004','title','Synthetic offer','notes',NULL,'valid_until',NULL));
 prop:=(receipt->>'id')::uuid;
 cap:=private.neroxa_issue_customer_link_v1('proposal',jsonb_build_object('id',prop))->>'token';
 PERFORM private.neroxa_customer_link_v1('respond',jsonb_build_object('token',cap,'action','ACCEPTED'));
 receipt:=private.neroxa_master_sales_v1('create-contract',jsonb_build_object('proposal_id',prop));
 contract:=(receipt->>'id')::uuid;
 cap:=private.neroxa_issue_customer_link_v1('contract',jsonb_build_object('id',contract))->>'token';
 PERFORM private.neroxa_customer_link_v1('sign',jsonb_build_object('token',cap,'name','Synthetic Customer','document',NULL,'confirmed',true));
 PERFORM private.neroxa_master_sales_v1('sign-contract-neroxa',jsonb_build_object('id',contract,'name','Synthetic Operator','role','Admin'));
 receipt:=private.neroxa_master_sales_v1('activate-contract',jsonb_build_object('id',contract));
 sub:=(receipt->>'subscription_id')::uuid;
 IF sub IS NULL OR (SELECT count(*) FROM public.neroxa_billing_records WHERE subscription_id=sub AND amount=99 AND status='PENDING')<>1 THEN RAISE EXCEPTION 'Concurrent fixture unavailable'; END IF;
END $$;
COMMIT;
