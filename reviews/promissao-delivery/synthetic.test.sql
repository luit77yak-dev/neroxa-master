-- Disposable PostgreSQL. Requires Proposal Only, exact R2, c418960 fixture with an accepted R2 proposal,
-- and a freshly installed delivery unit. The complete scenario rolls back.
\set ON_ERROR_STOP on
BEGIN;
DO $fixture$
BEGIN
 IF inet_server_addr() IS NOT NULL OR current_database() NOT IN ('neroxa_delivery_candidate','neroxa_delivery_legacy')
 OR current_setting('port')<>'55438' OR NOT EXISTS(SELECT FROM pg_roles WHERE rolname='fixture_checkout_writer')
 OR (SELECT count(*) FROM neroxa_preacceptance.proposal_decisions WHERE decision='ACCEPTED')<>1
 THEN RAISE EXCEPTION 'SYNTHETIC_DELIVERY_FIXTURE_REQUIRED'; END IF;
END $fixture$;
SELECT '90000000-0000-4000-8000-000000000001' AS contract_id,
 '90000000-0000-4000-8000-000000000002' AS reviewer,
 '90000000-0000-4000-8000-000000000003' AS reviewer_session,
 'Instrumento sintético de homologação NEROXA. Implantação R$ 149,90 na entrega documentada. Mensalidade R$ 99,90 somente após aceite operacional expresso.' AS body
\gset
INSERT INTO auth.users(id,email_confirmed_at) VALUES(:'reviewer',now());
INSERT INTO auth.sessions(id,user_id) VALUES(:'reviewer_session',:'reviewer');
INSERT INTO public.neroxa_platform_members VALUES(:'reviewer',true,'ADMIN');
SELECT a.proposal_id,a.client_id,a.owner_id,a.actor_id,
 staff.session_id AS staff_session, own.session_id AS owner_session,
 encode(sha256(convert_to(d.document::text,'UTF8')),'hex') AS accepted_hash,
 encode(sha256(convert_to(:'body','UTF8')),'hex') AS instrument_hash,
 (clock_timestamp()+interval '30 minutes')::text AS until
FROM neroxa_preacceptance.proposal_decisions d
JOIN neroxa_preacceptance.negotiated_draft_authorizations a USING(proposal_id)
JOIN neroxa_promissao_transport.lease staff ON staff.channel='staff'
JOIN neroxa_promissao_transport.lease own ON own.channel='owner'
WHERE d.decision='ACCEPTED' \gset
SELECT value->>'signer_name' AS provider_name,value->>'signer_role' AS provider_role
FROM public.neroxa_platform_settings WHERE key='legal_profile' \gset
SELECT jsonb_build_object('sub',:'actor_id','session_id',:'staff_session','aal','aal2','role','authenticated','aud','authenticated',
 'iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1','exp',floor(extract(epoch FROM now()))+1800) AS staff_claims,
 jsonb_build_object('sub',:'owner_id','session_id',:'owner_session','aal','aal2','role','authenticated','aud','authenticated',
 'iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1','exp',floor(extract(epoch FROM now()))+1800) AS owner_claims,
 jsonb_build_object('sub',:'reviewer','session_id',:'reviewer_session','aal','aal2','role','authenticated','aud','authenticated',
 'iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1','exp',floor(extract(epoch FROM now()))+1800) AS reviewer_claims \gset
INSERT INTO neroxa_promissao_delivery.cases VALUES(
 :'contract_id',:'proposal_id',:'client_id',:'owner_id',:'actor_id',:'accepted_hash',:'instrument_hash',
 'synthetic-delivery',:'until','Titular sintético',:'provider_name',:'provider_role');
INSERT INTO neroxa_promissao_delivery.leases
SELECT :'contract_id',a,
 CASE WHEN a IN ('review_contract','customer_sign','review_operational','accept_operational','training') THEN :'owner_id'::uuid
      WHEN a IN ('record_qualification','mark_ready') THEN :'reviewer'::uuid ELSE :'actor_id'::uuid END,
 CASE WHEN a IN ('review_contract','customer_sign','review_operational','accept_operational','training') THEN :'owner_session'::uuid
      WHEN a IN ('record_qualification','mark_ready') THEN :'reviewer_session'::uuid ELSE :'staff_session'::uuid END,
 clock_timestamp(),:'until',NULL
FROM unnest(ARRAY['issue_contract','review_contract','review_provider_contract','customer_sign','provider_sign',
 'prepare_instance','stage_setup','open_training','close_training','record_qualification','mark_ready',
 'review_operational','accept_operational','training','convert','inspect_admission']) a;
GRANT USAGE ON SCHEMA neroxa_promissao_delivery TO neroxa_promissao_runtime,neroxa_promissao_owner_runtime;
GRANT EXECUTE ON FUNCTION neroxa_promissao_delivery.staff(text,jsonb,uuid,jsonb) TO neroxa_promissao_runtime;
GRANT EXECUTE ON FUNCTION neroxa_promissao_delivery.owner(text,jsonb,uuid,jsonb) TO neroxa_promissao_owner_runtime;
SELECT set_config('lab.cid',:'contract_id',true),set_config('lab.staff',:'staff_claims',true),
 set_config('lab.owner',:'owner_claims',true),set_config('lab.body',:'body',true),set_config('lab.proposal',:'proposal_id',true) \gset

SET SESSION AUTHORIZATION neroxa_promissao_runtime;
DO $negative$ BEGIN
 BEGIN
  PERFORM neroxa_promissao_delivery.dispatch('issue_contract',current_setting('lab.staff')::jsonb,
   current_setting('lab.cid')::uuid,jsonb_build_object('proposal_id',current_setting('lab.proposal'),'body',current_setting('lab.body')));
  RAISE EXCEPTION 'INTERNAL_DISPATCHER_EXECUTABLE';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  UPDATE public.neroxa_contracts SET status='ACTIVE' WHERE id=current_setting('lab.cid')::uuid;
  RAISE EXCEPTION 'DIRECT_CONTRACT_WRITE_ALLOWED';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM neroxa_promissao_delivery.staff('issue_contract',current_setting('lab.staff')::jsonb,
   current_setting('lab.cid')::uuid,jsonb_build_object('proposal_id',current_setting('lab.proposal'),'body',current_setting('lab.body')||' drift'));
  RAISE EXCEPTION 'UNAPPROVED_INSTRUMENT_ALLOWED';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM<>'DELIVERY_INSTRUMENT_MISMATCH' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM neroxa_promissao_delivery.staff('review_contract',current_setting('lab.owner')::jsonb,
   current_setting('lab.cid')::uuid,'{}');
  RAISE EXCEPTION 'CROSS_CHANNEL_ALLOWED';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM neroxa_promissao_delivery.staff('issue_contract',current_setting('lab.staff')::jsonb||'{"aal":"aal1"}'::jsonb,
   current_setting('lab.cid')::uuid,jsonb_build_object('proposal_id',current_setting('lab.proposal'),'body',current_setting('lab.body')));
  RAISE EXCEPTION 'AAL1_ALLOWED';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $negative$;
SELECT neroxa_promissao_delivery.staff('issue_contract',:'staff_claims',:'contract_id',jsonb_build_object('proposal_id',:'proposal_id','body',:'body')) AS issue \gset
SELECT neroxa_promissao_delivery.staff('issue_contract',:'staff_claims',:'contract_id',jsonb_build_object('proposal_id',:'proposal_id','body',:'body'))=:'issue'::jsonb AS same_issue \gset
\if :same_issue
\else
 SELECT 1/0;
\endif
DO $early$ BEGIN
 BEGIN
  PERFORM neroxa_promissao_delivery.staff('prepare_instance',current_setting('lab.staff')::jsonb,
    current_setting('lab.cid')::uuid,jsonb_build_object('until',clock_timestamp()+interval '10 min'));
  RAISE EXCEPTION 'UNSIGNED_PREPARATION_ALLOWED';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM<>'SIGNED_CUSTOM_TERMS_REQUIRED' THEN RAISE; END IF;
 END;
END $early$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION neroxa_promissao_owner_runtime;
SELECT neroxa_promissao_delivery.owner('review_contract',:'owner_claims',:'contract_id','{}')->'document' AS packet \gset
SELECT set_config('lab.packet',:'packet',true) AS packet_config \gset
DO $negative$ BEGIN
 BEGIN
  PERFORM neroxa_promissao_delivery.owner('customer_sign',current_setting('lab.owner')::jsonb,current_setting('lab.cid')::uuid,
    jsonb_build_object('expected',current_setting('lab.packet')::jsonb||'{"version":2}',
    'name','Titular sintético','confirmed',true));
  RAISE EXCEPTION 'MODIFIED_PACKET_SIGNED';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $negative$;
SELECT neroxa_promissao_delivery.owner('customer_sign',:'owner_claims',:'contract_id',
 jsonb_build_object('expected',:'packet'::jsonb,'name','Titular sintético','confirmed',true)) AS first_signature \gset
SELECT neroxa_promissao_delivery.owner('customer_sign',:'owner_claims',:'contract_id',
 jsonb_build_object('expected',:'packet'::jsonb,'name','Titular sintético','confirmed',true)) AS first_retry \gset
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION neroxa_promissao_runtime;
SELECT neroxa_promissao_delivery.staff('review_provider_contract',:'staff_claims',:'contract_id','{}')->'document'=:'packet'::jsonb AS identical \gset
\if :identical
\else
 SELECT 1/0;
\endif
SELECT neroxa_promissao_delivery.staff('provider_sign',:'staff_claims',:'contract_id',jsonb_build_object(
 'expected',:'packet'::jsonb,'name',:'provider_name','signerRole',:'provider_role','confirmed',true)) AS second_signature \gset
SELECT neroxa_promissao_delivery.staff('provider_sign',:'staff_claims',:'contract_id',jsonb_build_object(
 'expected',:'packet'::jsonb,'name',:'provider_name','signerRole',:'provider_role','confirmed',true)) AS second_retry \gset
SELECT neroxa_promissao_delivery.staff('prepare_instance',:'staff_claims',:'contract_id',jsonb_build_object('until',:'until'))->>'instance_id' AS instance_id \gset
SELECT neroxa_promissao_delivery.staff('stage_setup',:'staff_claims',:'contract_id',
 jsonb_build_object('instance_id',:'instance_id','revision',0,'setup',
  '{"timezone":"America/Sao_Paulo","street":"Rua sintética","number":"1","neighborhood":"Centro","city":"Promissão","state":"SP","zip":"00000000","pickup_instructions":"Retirada de teste","weekly_hours":[{"weekday":1,"opens_at":"18:00","closes_at":"22:00"}]}'::jsonb))->>'payload_sha256' AS setup_hash \gset
SELECT neroxa_promissao_delivery.staff('open_training',:'staff_claims',:'contract_id',jsonb_build_object('instance_id',:'instance_id','until',:'until')) AS opened \gset
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION neroxa_promissao_owner_runtime;
SELECT neroxa_promissao_delivery.owner('training_snapshot',:'owner_claims',:'contract_id','{}')->>'mode'='TRAINING_ONLY' AS training_pass \gset
\if :training_pass
\else
 SELECT 1/0;
\endif
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION neroxa_promissao_runtime;
SELECT neroxa_promissao_delivery.staff('close_training',:'staff_claims',:'contract_id','{}') AS closed \gset
RESET SESSION AUTHORIZATION;
INSERT INTO neroxa_preacceptance.qualification_reviewers(contract_id,instance_id,reviewer_id,manifest_sha256,expires_at)
SELECT :'contract_id',:'instance_id',:'reviewer',encode(sha256(convert_to(manifest::text,'UTF8')),'hex'),:'until'
FROM neroxa_preacceptance.closed_preparations WHERE contract_id=:'contract_id';
SELECT jsonb_build_object('environment','CONTROLLED_HOMOLOGATION','reference','synthetic-report',
 'summary','Relatório sintético exclusivamente para validação.',
 'checks',jsonb_object_agg(x,jsonb_build_object('result','PASS','evidence','synthetic fixture proof')))
 AS report FROM unnest(ARRAY['isolation','sessions','scope','persistence','devices','payment_boundary','training']) x \gset

SET SESSION AUTHORIZATION neroxa_promissao_runtime;
SELECT neroxa_promissao_delivery.staff('record_qualification',:'reviewer_claims',:'contract_id',
 jsonb_build_object('instance_id',:'instance_id','report',:'report'::jsonb))->>'sha256' AS evidence_hash \gset
SELECT neroxa_promissao_delivery.staff('mark_ready',:'reviewer_claims',:'contract_id',jsonb_build_object('sha256',:'evidence_hash')) AS ready \gset
RESET SESSION AUTHORIZATION;
SELECT NOT EXISTS(SELECT FROM public.neroxa_subscriptions WHERE contract_id=:'contract_id')
 AND (SELECT count(*) FROM public.neroxa_contract_signatures WHERE contract_id=:'contract_id')=2
 AND (SELECT count(*) FROM public.neroxa_audit_logs WHERE resource_id=:'contract_id' AND action IN
  ('CUSTOM_CONTRACT_ISSUED','CUSTOM_INSTRUMENT_REGISTERED','CUSTOM_CONTRACT_CUSTOMER_SIGNED','CUSTOM_CONTRACT_PROVIDER_SIGNED'))=4
 AS signed_without_billing \gset
\if :signed_without_billing
\else
 SELECT 1/0;
\endif
INSERT INTO neroxa_promissao_delivery.provisioning_approvals VALUES(
 :'contract_id',:'instance_id',:'instrument_hash',:'setup_hash',:'evidence_hash','synthetic-delivery-proof',
 clock_timestamp()-interval '1 min',:'until',NULL);
SELECT set_config('lab.instance',:'instance_id',true) AS cfg \gset
SET SESSION AUTHORIZATION neroxa_promissao_runtime;
DO $negative$ BEGIN
 BEGIN
  PERFORM neroxa_promissao_delivery.staff('convert',current_setting('lab.staff')::jsonb,current_setting('lab.cid')::uuid,
   jsonb_build_object('instance_id',current_setting('lab.instance'),'confirmed',true));
  RAISE EXCEPTION 'PREMATURE_CONVERSION_ALLOWED';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $negative$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION neroxa_promissao_owner_runtime;
SELECT neroxa_promissao_delivery.owner('review_operational',:'owner_claims',:'contract_id','{}') AS operational \gset
SELECT neroxa_promissao_delivery.owner('accept_operational',:'owner_claims',:'contract_id',
 jsonb_build_object('expected',:'operational'::jsonb,'confirmed',true))->>'accepted'='true' AS accepted \gset
\if :accepted
\else
 SELECT 1/0;
\endif
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION neroxa_promissao_runtime;
SELECT neroxa_promissao_delivery.staff('convert',:'staff_claims',:'contract_id',
 jsonb_build_object('instance_id',:'instance_id','confirmed',true)) AS converted \gset
SELECT neroxa_promissao_delivery.staff('convert',:'staff_claims',:'contract_id',
 jsonb_build_object('instance_id',:'instance_id','confirmed',true))=:'converted'::jsonb AS retry_conversion \gset
\if :retry_conversion
\else
 SELECT 1/0;
\endif
SELECT (neroxa_promissao_delivery.staff('inspect_admission',:'staff_claims',:'contract_id',
 jsonb_build_object('instance_id',:'instance_id'))->>'admission_authorized')='false' AS admission_closed \gset
\if :admission_closed
\else
 SELECT 1/0;
\endif
RESET SESSION AUTHORIZATION;
SELECT (SELECT count(*) FROM public.neroxa_subscriptions WHERE contract_id=:'contract_id')=1
 AND (SELECT count(*) FROM public.neroxa_billing_records b JOIN public.neroxa_subscriptions s ON s.id=b.subscription_id
   WHERE s.contract_id=:'contract_id' AND b.status='PENDING' AND b.paid_at IS NULL AND b.amount=99.90)=1
 AND (SELECT count(*) FROM public.neroxa_system_instances WHERE id=:'instance_id' AND status='PROVISIONING')=1
 AND NOT EXISTS(SELECT FROM public.neroxa_instance_members WHERE instance_id=:'instance_id')
 AND NOT EXISTS(SELECT FROM public.neroxa_system_domains WHERE system_instance_id=:'instance_id')
 AND NOT EXISTS(SELECT FROM public.neroxa_provisioning_jobs WHERE system_instance_id=:'instance_id') AS final_readback \gset
\if :final_readback
\else
 SELECT 1/0;
\endif
ROLLBACK;
\echo DELIVERY_INTEGRATED_SYNTHETIC_PASS
