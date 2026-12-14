-- REVIEW HOLD. Keep all runtime gates closed. Separate authorization is required.
BEGIN;
SET LOCAL search_path=pg_catalog;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
SELECT pg_advisory_xact_lock(17324004,111);
DO $preflight$
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres'
 OR current_setting('role',true)<>'none' OR current_setting('server_version_num')<>'170011'
 OR to_regprocedure('neroxa_promissao_contract_review.prepare(jsonb,uuid,uuid)') IS NULL
 THEN RAISE EXCEPTION 'DELIVERY_INSTALL_PRECONDITION'; END IF;
END $preflight$;
LOCK TABLE public.neroxa_contracts,public.neroxa_subscriptions,public.neroxa_system_instances,
 public.neroxa_proposals,public.neroxa_plans,neroxa_promissao_contract_review.lease,
 neroxa_promissao_transport.lease IN SHARE ROW EXCLUSIVE MODE;
DO $boundaries$
BEGIN
 IF EXISTS(SELECT FROM neroxa_promissao_contract_review.lease WHERE revoked_at IS NULL AND expires_at>clock_timestamp())
 OR EXISTS(SELECT FROM neroxa_promissao_transport.lease WHERE revoked_at IS NULL AND expires_at>clock_timestamp())
 OR (SELECT count(*) FROM pg_trigger t WHERE
  (t.tgrelid,t.tgname::text) IN (
    ('public.neroxa_contracts'::regclass,'a_proposal_stage_contract_fence'),
    ('public.neroxa_subscriptions'::regclass,'a_proposal_stage_subscription_fence'),
    ('public.neroxa_system_instances'::regclass,'a_proposal_stage_instance_fence'))
    AND t.tgtype=31 AND t.tgenabled='O'
    AND t.tgfoid='neroxa_preacceptance.proposal_stage_later_fence()'::regprocedure)<>3
 OR (SELECT count(*) FROM public.neroxa_plans WHERE slug='food-personalizado' AND NOT active)<>1
 OR EXISTS(SELECT FROM pg_auth_members WHERE roleid IN ('neroxa_promissao_runtime'::regrole,'neroxa_promissao_owner_runtime'::regrole)
       OR member IN ('neroxa_promissao_runtime'::regrole,'neroxa_promissao_owner_runtime'::regrole))
 OR EXISTS(SELECT FROM pg_roles WHERE rolname IN ('neroxa_promissao_runtime','neroxa_promissao_owner_runtime')
       AND (rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls))
 OR EXISTS(SELECT FROM pg_roles r CROSS JOIN pg_class t
    JOIN pg_namespace ns ON ns.oid=t.relnamespace
    WHERE r.rolname IN ('neroxa_promissao_runtime','neroxa_promissao_owner_runtime')
      AND ns.nspname IN ('public','private','neroxa_preacceptance','neroxa_promissao_transport','neroxa_promissao_contract_review')
      AND t.relkind IN ('r','p','v','m','f') AND has_schema_privilege(r.oid,ns.oid,'USAGE')
      AND (has_table_privilege(r.oid,t.oid,'INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
        OR has_any_column_privilege(r.oid,t.oid,'INSERT,UPDATE')))
 THEN RAISE EXCEPTION 'DELIVERY_PREDECESSOR_BOUNDARY_DRIFT'; END IF;
END $boundaries$;
