-- Session-local reader. Object descriptions use names and signatures rather
-- than OIDs so a restored catalogue can be compared after transactional DDL.
CREATE OR REPLACE FUNCTION pg_temp.proposal_only_catalog(include_new boolean)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, public AS $snapshot$
 WITH routines AS (
  SELECT p.*
  FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE p.oid IN (SELECT to_regprocedure(s) FROM unnest(ARRAY[__OBJECTS__]) x(s))
   OR (include_new AND (n.nspname='neroxa_preacceptance' OR
    (n.nspname='public' AND p.proname IN ('neroxa_custom_commercial_dispatch_v1','neroxa_register_reviewed_instrument_v1'))))
 ), objects AS (
  SELECT 'pg_proc'::regclass::oid AS classid, oid AS objid FROM routines
  UNION ALL
  SELECT 'pg_trigger'::regclass::oid, t.oid FROM pg_trigger t JOIN routines p ON p.oid=t.tgfoid
  WHERE NOT t.tgisinternal
 ), inventory AS (
  SELECT to_jsonb(ARRAY(
    SELECT jsonb_build_object(
     'signature', pg_describe_object('pg_proc'::regclass,p.oid,0),
     'definition', pg_get_functiondef(p.oid),
     'owner', pg_get_userbyid(p.proowner),
     'config', to_jsonb(p.proconfig),
     'acl', to_jsonb(ARRAY(
      SELECT format('%s:%s:%s:%s', a.grantor::regrole,
       CASE WHEN a.grantee=0 THEN 'PUBLIC' ELSE a.grantee::regrole::text END,
       a.privilege_type,a.is_grantable)
      FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a ORDER BY 1
     )),
     'triggers', to_jsonb(ARRAY(
      SELECT t.tgenabled::text || ':' || pg_get_triggerdef(t.oid)
      FROM pg_trigger t WHERE t.tgfoid=p.oid AND NOT t.tgisinternal ORDER BY 1
     )))
    FROM routines p ORDER BY pg_describe_object('pg_proc'::regclass,p.oid,0)
   )) AS functions,
   to_jsonb(ARRAY(
    SELECT DISTINCT format('%s -> %s (%s)', pg_describe_object(d.classid,d.objid,d.objsubid),
     pg_describe_object(d.refclassid,d.refobjid,d.refobjsubid),d.deptype)
    FROM pg_depend d WHERE EXISTS (
     SELECT 1 FROM objects o WHERE (o.classid,o.objid) IN ((d.classid,d.objid),(d.refclassid,d.refobjid))
    ) ORDER BY 1
   )) AS dependencies,
   to_jsonb(ARRAY(
    SELECT jsonb_build_object('table',c.relname,'owner',pg_get_userbyid(c.relowner),
     'rls',c.relrowsecurity,'force',c.relforcerowsecurity,'acl',c.relacl::text,
     'policies',(SELECT jsonb_agg(to_jsonb(p) ORDER BY p.policyname)
       FROM pg_policies p WHERE p.schemaname=n.nspname AND p.tablename=c.relname))
    FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE include_new AND n.nspname='neroxa_preacceptance' AND c.relkind='r'
     AND c.relname<>'closed_install_catalog' ORDER BY c.relname
   )) AS tables
 )
 SELECT to_jsonb(inventory) FROM inventory
$snapshot$;
