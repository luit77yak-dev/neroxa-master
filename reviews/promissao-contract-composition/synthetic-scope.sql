-- Fixture only. Run on the disposable PG17.11 after exact base/R2 and closed delta.
-- Existing synthetic fixture settings and identity must be present.
\set ON_ERROR_STOP on
BEGIN;
DO $guard$
BEGIN
 IF inet_server_addr() IS NOT NULL OR current_setting('port') <> '55438'
 OR NOT EXISTS (SELECT FROM pg_roles WHERE rolname='fixture_checkout_writer')
 OR position('fixture.actor' in pg_get_functiondef('auth.uid()'::regprocedure))=0
 OR EXISTS (SELECT FROM neroxa_promissao_transport.lease)
 OR EXISTS (SELECT FROM neroxa_promissao_contract_review.lease)
 THEN RAISE EXCEPTION 'SYNTHETIC_FIXTURE_REQUIRED'; END IF;
END $guard$;
-- Adapt the synthetic Auth stub to the verified claims forwarded by R2.
CREATE OR REPLACE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS
$$SELECT nullif(current_setting('request.jwt.claims',true),'')::jsonb$$;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
$$SELECT (auth.jwt()->>'sub')::uuid$$;
CREATE TEMP TABLE lab_scope AS
SELECT :'synthetic_proposal_id'::uuid AS pid,
 :'synthetic_org_id'::uuid AS org,
 :'synthetic_owner_id'::uuid AS owner_id,
 '10000000-0000-4000-8000-000000000001'::uuid AS operator_id,
 '20000000-0000-4000-8000-000000000001'::uuid AS sid,
 '20000000-0000-4000-8000-000000000099'::uuid AS owner_sid;
INSERT INTO auth.sessions SELECT owner_sid,owner_id,NULL FROM lab_scope;
UPDATE public.neroxa_organization_members m SET active=true FROM lab_scope l
 WHERE m.organization_id=l.org AND m.user_id=l.owner_id;
INSERT INTO neroxa_preacceptance.negotiated_draft_authorizations
SELECT pid,org,(SELECT id FROM public.neroxa_plans WHERE slug='food-personalizado'),
 owner_id,operator_id,'synthetic-test-only',current_date+1,clock_timestamp()+interval '1 hour',NULL
FROM lab_scope;
INSERT INTO neroxa_promissao_transport.lease
SELECT 'staff',pid,org,operator_id,sid,clock_timestamp(),clock_timestamp()+interval '30 min',NULL::timestamptz FROM lab_scope
UNION ALL
SELECT 'owner',pid,org,owner_id,owner_sid,clock_timestamp(),clock_timestamp()+interval '30 min',NULL::timestamptz FROM lab_scope;
SELECT pid AS pid,org AS org,
 jsonb_build_object('sub',operator_id,'session_id',sid,'aal','aal2','role','authenticated','aud','authenticated',
  'iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1','exp',floor(extract(epoch FROM now()))+1800) AS staff_claims,
 jsonb_build_object('sub',owner_id,'session_id',owner_sid,'aal','aal1','role','authenticated','aud','authenticated',
  'iss','https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1','exp',floor(extract(epoch FROM now()))+1800) AS owner_claims
FROM lab_scope \gset
SET SESSION AUTHORIZATION neroxa_promissao_runtime;
SELECT neroxa_promissao_transport.create_draft(:'staff_claims',:'pid',:'org')->>'status' AS draft \gset
SELECT neroxa_promissao_transport.send_proposal(:'staff_claims',:'pid',:'org')->>'status' AS sent \gset
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION neroxa_promissao_owner_runtime;
SELECT neroxa_promissao_transport.review_proposal(:'owner_claims',:'pid',:'org') AS owner_document \gset
SELECT neroxa_promissao_transport.decide_proposal(:'owner_claims',:'pid',:'org',
 jsonb_build_object('expected',:'owner_document'::jsonb,'decision','ACCEPTED','confirmed',true))->>'ok' AS decided \gset
RESET SESSION AUTHORIZATION;
UPDATE neroxa_promissao_transport.lease SET revoked_at=clock_timestamp();
INSERT INTO neroxa_promissao_contract_review.lease
SELECT true,pid,org,owner_id,operator_id,sid,clock_timestamp(),clock_timestamp()+interval '30 min',
 NULL,'synthetic-test-only' FROM lab_scope;
GRANT USAGE ON SCHEMA neroxa_promissao_contract_review TO neroxa_promissao_runtime;
GRANT EXECUTE ON FUNCTION neroxa_promissao_contract_review.prepare(jsonb,uuid,uuid) TO neroxa_promissao_runtime;
COMMIT;
\echo SYNTHETIC_PROPOSAL_ACCEPTED
