-- Read-only catalog inventory. Never execute the listed functions.
-- Compatible only with the observed pre-draft state; any mismatch requires review.
BEGIN READ ONLY;
WITH expected(signature, hash) AS (VALUES
 ('neroxa_preacceptance.proposal_stage_later_fence()', 'f6b33b037c271625689eb3e58a2f2e32'),
 ('neroxa_preacceptance.guard_commercial_scope()', 'a5d30c17cde2540fbe20b822e655993c'),
 ('neroxa_preacceptance.guard_custom_decision()', '26e94cda2c8f4e050e411b86da36973b'),
 ('neroxa_preacceptance.issue_contract(uuid)', '1d17a639f9f9be091a104723a15b8874'),
 ('neroxa_preacceptance.review_contract(uuid)', '9244ca50b25598ad2c599a2353b74253'),
 ('neroxa_preacceptance.customer_sign(uuid,jsonb,text,boolean)', '6973ed446e4bdea16db29d0624cd13ad'),
 ('neroxa_preacceptance.provider_sign(uuid,jsonb,text,text,boolean)', '35d756bc71081faf58267b6e2785e236'),
 ('neroxa_preacceptance.signature_authorized(uuid,jsonb,text,text,text,boolean)', '63582049cd60a36d7e62ada75ddcf9d1'),
 ('public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)', '8108879554e520375a3b3f0e7f523a0f'),
 ('public.send_neroxa_contract_for_signature(uuid)', '8d9c78810afe8f08d435db66c33a8edd'),
 ('public.sign_neroxa_contract(uuid,text,text)', 'd31c2bba9c8290622b58cda48a9dbb10'),
 ('public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)', '6acaf21a65741187e52842b6aae0f161')
)
SELECT e.signature, e.hash AS expected_md5,
 md5(pg_get_functiondef(p.oid)) AS observed_md5,
 coalesce(md5(pg_get_functiondef(p.oid))=e.hash,false) AS matches,
 pg_get_userbyid(p.proowner) AS owner, p.proacl::text AS acl
FROM expected e LEFT JOIN pg_proc p ON p.oid=to_regprocedure(e.signature)
ORDER BY e.signature;
SELECT to_regprocedure('neroxa_preacceptance.create_contract_draft_v1(jsonb,uuid,uuid)') IS NOT NULL AS draft_installed,
 has_function_privilege('authenticated','public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)','EXECUTE') AS native_registration_open,
 has_function_privilege('service_role','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE') AS broad_dispatch_open;
SELECT c.relname, t.tgname, t.tgenabled
FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid
JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND NOT t.tgisinternal AND
 t.tgname IN ('a_proposal_stage_contract_fence','a_proposal_stage_subscription_fence',
 'a_proposal_stage_instance_fence','promissao_custom_contract_signature_guard',
 'promissao_preacceptance_billing_guard')
ORDER BY c.relname,t.tgname;
ROLLBACK;
