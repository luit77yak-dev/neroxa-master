-- REVIEW HOLD. Reverses only this unused closed unit.
BEGIN;
SET LOCAL search_path = pg_catalog;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
SELECT pg_advisory_xact_lock(17324004,111);
DO $target$
BEGIN
 IF session_user <> 'postgres' OR current_user <> 'postgres'
 OR current_setting('role',true) <> 'none' OR current_setting('server_version_num') <> '170011'
 THEN RAISE EXCEPTION 'CONTRACT_REVIEW_PRECONDITION'; END IF;
END $target$;
LOCK TABLE neroxa_promissao_contract_review.lease IN ACCESS EXCLUSIVE MODE;
DO $history$
BEGIN
 IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=to_regprocedure('neroxa_promissao_contract_review.prepare(jsonb,uuid,uuid)')
   AND proowner='postgres'::regrole AND prosecdef AND proconfig=ARRAY['search_path=""','TimeZone=UTC']
   AND md5(prosrc)='e9d813730b484233b553fe16018a70e0')
 OR NOT EXISTS (SELECT FROM pg_class WHERE oid='neroxa_promissao_contract_review.lease'::regclass
   AND relrowsecurity AND relowner='postgres'::regrole)
 OR NOT EXISTS (SELECT FROM pg_namespace WHERE oid='neroxa_promissao_contract_review'::regnamespace AND nspowner='postgres'::regrole)
 OR EXISTS (SELECT FROM neroxa_promissao_contract_review.lease)
 OR EXISTS (
  SELECT FROM (
   SELECT nspowner AS owner,coalesce(nspacl,acldefault('n',nspowner)) AS acl
    FROM pg_namespace WHERE nspname='neroxa_promissao_contract_review'
   UNION ALL
   SELECT relowner,coalesce(relacl,acldefault('r',relowner)) FROM pg_class
    WHERE oid='neroxa_promissao_contract_review.lease'::regclass
   UNION ALL
   SELECT proowner,coalesce(proacl,acldefault('f',proowner)) FROM pg_proc
    WHERE oid='neroxa_promissao_contract_review.prepare(jsonb,uuid,uuid)'::regprocedure
  ) objects CROSS JOIN LATERAL aclexplode(objects.acl) a
  WHERE objects.owner<>'postgres'::regrole OR a.grantee<>objects.owner OR a.grantor<>objects.owner
 )
 OR EXISTS (SELECT FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','neroxa_promissao_runtime','neroxa_promissao_owner_runtime')
   AND (has_schema_privilege(r.oid,'neroxa_promissao_contract_review','USAGE,CREATE')
     OR has_function_privilege(r.oid,'neroxa_promissao_contract_review.prepare(jsonb,uuid,uuid)','EXECUTE')
     OR has_table_privilege(r.oid,'neroxa_promissao_contract_review.lease','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')))
 THEN RAISE EXCEPTION 'CONTRACT_REVIEW_REVERSE_USED_OR_OPEN'; END IF;
END $history$;
DROP FUNCTION neroxa_promissao_contract_review.prepare(jsonb,uuid,uuid) RESTRICT;
DROP TABLE neroxa_promissao_contract_review.lease RESTRICT;
DROP SCHEMA neroxa_promissao_contract_review RESTRICT;
COMMIT;
