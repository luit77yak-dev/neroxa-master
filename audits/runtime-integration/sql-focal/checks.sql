-- Exact candidates installed closed; then synthetic owner executes focal operations.
DO $$
DECLARE f text; role_name text;
BEGIN
 FOR f IN SELECT unnest(ARRAY['private.neroxa_master_onboarding_v1(text,jsonb)','private.neroxa_master_sales_v1(text,jsonb)','private.neroxa_master_finance_v1(text,jsonb)','private.neroxa_issue_customer_link_v1(text,jsonb)','private.neroxa_customer_link_v1(text,jsonb)']) LOOP
  FOR role_name IN SELECT unnest(ARRAY['anon','authenticated','service_role','neroxa_commercial_runtime','neroxa_commercial_admin_runtime','neroxa_commercial_master_runtime']) LOOP
   IF has_function_privilege(role_name,f,'EXECUTE') THEN RAISE EXCEPTION 'Unexpected grant % %',role_name,f; END IF;
  END LOOP;
 END LOOP;
END $$;
CREATE FUNCTION public.expect_denied(stmt text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE denied boolean:=false;
BEGIN
 BEGIN EXECUTE stmt; EXCEPTION WHEN OTHERS THEN denied:=true; END;
 IF NOT denied THEN RAISE EXCEPTION 'Expected denial: %',stmt; END IF;
END $$;
BEGIN;
INSERT INTO auth.sessions VALUES('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002');
INSERT INTO public.neroxa_platform_members(user_id,role) VALUES('00000000-0000-4000-8000-000000000002','ADMIN');
INSERT INTO public.neroxa_systems(id,name,slug,system_type) VALUES('00000000-0000-4000-8000-000000000003','Synthetic Food','synthetic-food','FOOD');
INSERT INTO public.neroxa_plans(id,name,slug,system_id,price_monthly) VALUES('00000000-0000-4000-8000-000000000004','Synthetic plan','synthetic-plan','00000000-0000-4000-8000-000000000003',99);
INSERT INTO public.neroxa_platform_settings(key,value) VALUES('legal_profile','{"legal_name":"Synthetic Provider","tax_id":"00000000000","signer_name":"Synthetic Operator","signer_role":"Admin"}');
SELECT public.expect_denied($q$SELECT private.neroxa_master_onboarding_v1('list-clients','{}')$q$);
SELECT set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-4000-8000-000000000002','session_id','00000000-0000-4000-8000-000000000001','role','authenticated','aal','aal1','exp',extract(epoch from now())::bigint+600)::text,true);
SELECT public.expect_denied($q$SELECT private.neroxa_master_sales_v1('overview','{}')$q$);
SELECT set_config('request.jwt.claims',jsonb_set(current_setting('request.jwt.claims')::jsonb,'{aal}','"aal2"')::text,true);
SELECT public.expect_denied($q$SELECT private.neroxa_master_sales_v1('overview','{"extra":true}')$q$);
DO $$
DECLARE org uuid; prop uuid; contract uuid; sub uuid; inst uuid; receipt jsonb; token uuid; cap text; old_cap text;
BEGIN
 receipt:=private.neroxa_master_onboarding_v1('create-client','{"legal_name":"Synthetic Shop","trade_name":null,"tax_id":null,"notes":null}');
 org:=(receipt->>'id')::uuid;
 IF org IS NULL OR NOT EXISTS(SELECT 1 FROM public.neroxa_audit_logs WHERE id=(receipt->>'audit_id')::uuid AND organization_id=org) THEN RAISE EXCEPTION 'Client audit missing'; END IF;
 receipt:=private.neroxa_master_onboarding_v1('create-contact',jsonb_build_object('client_id',org,'name','Synthetic Contact','role_title',NULL,'email',NULL,'phone',NULL,'whatsapp',NULL,'is_primary',true,'notes',NULL));
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_client_contacts WHERE client_id=org AND id=(receipt->>'id')::uuid AND is_primary) THEN RAISE EXCEPTION 'Contact missing'; END IF;
 receipt:=private.neroxa_master_sales_v1('create-proposal',jsonb_build_object('client_id',org,'plan_id','00000000-0000-4000-8000-000000000004','title','Synthetic offer','notes',NULL,'valid_until',NULL));
 prop:=(receipt->>'id')::uuid;
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_proposals WHERE id=prop AND recurring_value=99 AND client_id=org) THEN RAISE EXCEPTION 'Server price mismatch'; END IF;
 PERFORM public.expect_denied(format('SELECT private.neroxa_master_sales_v1(%L,%L::jsonb)','create-contract',jsonb_build_object('proposal_id',prop)));
 old_cap:=private.neroxa_issue_customer_link_v1('proposal',jsonb_build_object('id',prop))->>'token';
 cap:=private.neroxa_issue_customer_link_v1('proposal',jsonb_build_object('id',prop))->>'token';
 IF cap=old_cap OR length(cap)<>64 THEN RAISE EXCEPTION 'Capability rotation failed'; END IF;
 PERFORM public.expect_denied(format('SELECT private.neroxa_customer_link_v1(%L,%L::jsonb)','proposal',jsonb_build_object('token',old_cap)));
 PERFORM public.expect_denied(format('SELECT private.neroxa_customer_link_v1(%L,%L::jsonb)','contract',jsonb_build_object('token',cap)));
 UPDATE private.neroxa_customer_links_v1 SET issued_at=now()-interval '2 days',expires_at=now()-interval '1 day' WHERE resource_id=prop;
 PERFORM public.expect_denied(format('SELECT private.neroxa_customer_link_v1(%L,%L::jsonb)','proposal',jsonb_build_object('token',cap)));
 cap:=private.neroxa_issue_customer_link_v1('proposal',jsonb_build_object('id',prop))->>'token';
 receipt:=private.neroxa_customer_link_v1('proposal',jsonb_build_object('token',cap));
 IF receipt->>'id' IS DISTINCT FROM prop::text OR receipt ? 'public_token' THEN RAISE EXCEPTION 'Capability scope mismatch'; END IF;
 PERFORM private.neroxa_customer_link_v1('respond',jsonb_build_object('token',cap,'action','ACCEPTED'));
 PERFORM public.expect_denied(format('SELECT private.neroxa_customer_link_v1(%L,%L::jsonb)','respond',jsonb_build_object('token',cap,'action','REJECTED')));
 receipt:=private.neroxa_master_sales_v1('create-contract',jsonb_build_object('proposal_id',prop)); contract:=(receipt->>'id')::uuid;
 IF (private.neroxa_master_sales_v1('create-contract',jsonb_build_object('proposal_id',prop))->>'id')::uuid IS DISTINCT FROM contract THEN RAISE EXCEPTION 'Contract duplicate'; END IF;
 PERFORM public.expect_denied(format('SELECT private.neroxa_master_sales_v1(%L,%L::jsonb)','activate-contract',jsonb_build_object('id',contract)));
 cap:=private.neroxa_issue_customer_link_v1('contract',jsonb_build_object('id',contract))->>'token';
 PERFORM public.expect_denied(format('SELECT private.neroxa_master_sales_v1(%L,%L::jsonb)','update-contract-draft',jsonb_build_object('id',contract,'title','Changed','contract_number',NULL)));
 PERFORM public.expect_denied(format('SELECT private.neroxa_customer_link_v1(%L,%L::jsonb)','sign',jsonb_build_object('token',cap,'name','Synthetic Customer','document',NULL,'confirmed',false)));
 receipt:=private.neroxa_customer_link_v1('contract',jsonb_build_object('token',cap));
 IF receipt->>'id' IS DISTINCT FROM contract::text OR receipt ? 'public_signature_token' THEN RAISE EXCEPTION 'Contract scope mismatch'; END IF;
 receipt:=private.neroxa_customer_link_v1('sign',jsonb_build_object('token',cap,'name','Synthetic Customer','document',NULL,'confirmed',true));
 IF receipt->>'confirmed' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Customer signature absent'; END IF;
 PERFORM public.expect_denied(format('SELECT private.neroxa_customer_link_v1(%L,%L::jsonb)','sign',jsonb_build_object('token',cap,'name','Other Customer','document',NULL,'confirmed',true)));
 IF has_function_privilege('anon','public.sign_neroxa_contract_as_customer(uuid,text,text,boolean)','EXECUTE') OR has_function_privilege('authenticated','public.respond_neroxa_public_proposal(uuid,text)','EXECUTE') THEN RAISE EXCEPTION 'Legacy link still executable'; END IF;
 RAISE NOTICE 'CUSTOMER_CAPABILITY=PASS; ROTATION=PASS; EXPIRY=PASS; WRONG_KIND_DENIED=PASS; REPLAY_DENIED=PASS; LEGACY_ACL=PASS';
 PERFORM private.neroxa_master_sales_v1('sign-contract-neroxa',jsonb_build_object('id',contract,'name','Synthetic Operator','role','Admin'));
 receipt:=private.neroxa_master_sales_v1('activate-contract',jsonb_build_object('id',contract)); sub:=(receipt->>'subscription_id')::uuid;
 IF sub IS NULL OR NOT EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE id=sub AND organization_id=org AND status='TRIAL') OR (SELECT count(*) FROM public.neroxa_billing_records WHERE subscription_id=sub AND amount=99 AND status='PENDING')<>1 THEN RAISE EXCEPTION 'Subscription or first billing missing'; END IF;
 IF (SELECT count(*) FROM public.neroxa_contract_signatures WHERE contract_id=contract)<>2 THEN RAISE EXCEPTION 'Missing signatures'; END IF;
 PERFORM public.expect_denied(format('SELECT private.neroxa_master_onboarding_v1(%L,%L::jsonb)','prepare-implementation',jsonb_build_object('subscription_id',sub,'name','Synthetic Shop','slug','synthetic-shop')));
 -- Synthetic manual reconciliation through the new exact SQL, never a real payment.
 SELECT id INTO token FROM public.neroxa_billing_records WHERE subscription_id=sub;
 PERFORM public.expect_denied(format('SELECT private.neroxa_master_finance_v1(%L,%L::jsonb)','register-payment',jsonb_build_object('id',token,'method','PIX','reference','SYNTHETIC')));
 UPDATE public.neroxa_platform_members SET role='FINANCE' WHERE user_id=auth.uid();
 PERFORM public.expect_denied(format('SELECT private.neroxa_master_finance_v1(%L,%L::jsonb)','register-payment',jsonb_build_object('id',token,'method','PIX','reference','')));
 receipt:=private.neroxa_master_finance_v1('register-payment',jsonb_build_object('id',token,'method','PIX','reference','SYNTHETIC-RECEIPT'));
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_billing_records WHERE id=token AND status='PAID' AND external_id='SYNTHETIC-RECEIPT' AND gateway_status='PENDING') OR NOT EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE id=sub AND status='ACTIVE') OR NOT EXISTS(SELECT 1 FROM public.neroxa_audit_logs WHERE id=(receipt->>'audit_id')::uuid AND organization_id=org) THEN RAISE EXCEPTION 'Atomic manual reconciliation failed'; END IF;
 PERFORM public.expect_denied(format('SELECT private.neroxa_master_finance_v1(%L,%L::jsonb)','register-payment',jsonb_build_object('id',token,'method','PIX','reference','DUPLICATE')));
 receipt:=private.neroxa_master_finance_v1('finance-overview','{}');
 IF jsonb_array_length(receipt->'billing')<>1 THEN RAISE EXCEPTION 'Finance overview mismatch'; END IF;
 UPDATE public.neroxa_platform_members SET role='ADMIN' WHERE user_id=auth.uid();
 receipt:=private.neroxa_master_finance_v1('subscription-overview','{}');
 IF jsonb_array_length(receipt->'subscriptions')<>1 THEN RAISE EXCEPTION 'Subscription overview mismatch'; END IF;
 RAISE NOTICE 'MANUAL_FINANCE_ATOMIC=PASS; FINANCE_ROLE=PASS; DUPLICATE_DENIED=PASS; NO_GATEWAY_CONFIRMATION=PASS';
 receipt:=private.neroxa_master_onboarding_v1('prepare-implementation',jsonb_build_object('subscription_id',sub,'name','Synthetic Shop','slug','synthetic-shop')); inst:=(receipt->>'id')::uuid;
 IF inst IS NULL OR NOT EXISTS(SELECT 1 FROM public.neroxa_system_instances WHERE id=inst AND organization_id=org AND subscription_id=sub) OR (SELECT count(*) FROM public.neroxa_provisioning_jobs WHERE system_instance_id=inst)<>1 THEN RAISE EXCEPTION 'Provisioning missing'; END IF;
 IF (private.neroxa_master_onboarding_v1('prepare-implementation',jsonb_build_object('subscription_id',sub,'name','Synthetic Shop','slug','synthetic-shop'))->>'id')::uuid IS DISTINCT FROM inst THEN RAISE EXCEPTION 'Implementation duplicate'; END IF;
 receipt:=private.neroxa_master_sales_v1('overview','{}');
 IF receipt::text LIKE '%public_signature_token%' OR receipt::text LIKE '%public_token%' OR receipt::text LIKE '%customer_signer_document%' THEN RAISE EXCEPTION 'Capability leaked'; END IF;
 UPDATE public.neroxa_platform_members SET active=false;
 PERFORM public.expect_denied($q$SELECT private.neroxa_master_sales_v1('overview','{}')$q$);
 RAISE NOTICE 'FOCAL_CHAIN=PASS; AUTH_NEGATIVES=PASS; RECEIPTS=PASS; PRICING=PASS; SIGNATURES=PASS; BILLING_CREATION=PASS; PROVISIONING=PASS; PUBLIC_CAPABILITIES_EXCLUDED=PASS';
END $$;
ROLLBACK;
SELECT CASE WHEN count(*)=0 THEN 'SYNTHETIC_ROLLBACK=PASS' ELSE 'FAIL' END FROM public.neroxa_organizations;
