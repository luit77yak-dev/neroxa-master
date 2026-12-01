-- REVIEW ONLY. No execution without independent approval.
-- Must be composed in the same transaction as the exact reviewed catalog function.
DO $admit$
DECLARE
  target text := 'neroxa_commercial_master_runtime';
  allowed oid[] := ARRAY[
    to_regprocedure('private.neroxa_master_catalog_v1(text,jsonb)')::oid,
    to_regprocedure('public.neroxa_claim_cloudflare_grant(text,timestamptz,text)')::oid
  ];
  deps oid[] := ARRAY[
    to_regprocedure('public.neroxa_claim_cloudflare_grant(text,timestamptz,text)')::oid,
    to_regprocedure('public.record_neroxa_audit(text,text,uuid,uuid,jsonb)')::oid,
    to_regprocedure('neroxa_private.has_delivery_instance_role(uuid,public.neroxa_organization_role[])')::oid
  ];
  pins text[] := ARRAY[
    'ae94dbf915668783c67ecdf42ae540a3',
    '529d3e09505f2780ebb62c02ccb969f3',
    '0cbfea7f1cf1e7d9bc867c1a11008b38'
  ];
  role_oid oid;
  operator_oid oid;
  i integer;
BEGIN
  IF current_database()<>'postgres' OR current_user<>'postgres' OR session_user<>'postgres'
    OR current_setting('server_version_num')::int NOT BETWEEN 170000 AND 179999
    OR current_setting('createrole_self_grant')<>'' THEN
    RAISE EXCEPTION 'Unexpected catalog provisioning context';
  END IF;
  SELECT oid INTO STRICT operator_oid FROM pg_roles WHERE rolname=current_user AND rolcreaterole AND NOT rolsuper;
  IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=target) THEN RAISE EXCEPTION 'Catalog runtime already exists'; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=allowed[1] AND p.prosecdef
    AND pg_get_userbyid(p.proowner)='postgres' AND md5(p.prosrc)='35a01caa891e1a2659175d289a67d846'
    AND p.proconfig=ARRAY['search_path=""']::text[]
    AND p.prorettype='jsonb'::regtype AND p.provolatile='v') THEN
    RAISE EXCEPTION 'Catalog candidate preimage mismatch';
  END IF;
  FOR i IN 1..3 LOOP
    IF deps[i] IS NULL OR NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=deps[i]
      AND pg_get_userbyid(p.proowner)='postgres' AND md5(pg_get_functiondef(p.oid))=pins[i]) THEN
      RAISE EXCEPTION 'Catalog dependency preimage mismatch: %',i;
    END IF;
  END LOOP;
  IF EXISTS(SELECT 1 FROM unnest(ARRAY['anon','authenticated','service_role','neroxa_commercial_runtime','neroxa_commercial_admin_runtime']) x(name)
    WHERE has_function_privilege(x.name,allowed[1],'EXECUTE')) THEN RAISE EXCEPTION 'Unexpected existing catalog execute'; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=allowed[2] AND p.prosecdef
    AND NOT EXISTS(SELECT 1 FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
      WHERE a.grantee=0 AND a.privilege_type='EXECUTE')) THEN RAISE EXCEPTION 'Unexpected nonce privilege'; END IF;
  CREATE ROLE neroxa_commercial_master_runtime NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 5;
  GRANT CONNECT ON DATABASE postgres TO neroxa_commercial_master_runtime;
  GRANT USAGE ON SCHEMA public,private TO neroxa_commercial_master_runtime;
  GRANT EXECUTE ON FUNCTION private.neroxa_master_catalog_v1(text,jsonb),public.neroxa_claim_cloudflare_grant(text,timestamptz,text) TO neroxa_commercial_master_runtime;
  SELECT oid INTO STRICT role_oid FROM pg_roles WHERE rolname=target AND NOT rolcanlogin AND NOT rolinherit
    AND NOT rolsuper AND NOT rolcreatedb AND NOT rolcreaterole AND NOT rolreplication AND NOT rolbypassrls AND rolconnlimit=5;
  IF EXISTS(SELECT 1 FROM pg_auth_members WHERE member=role_oid)
    OR (SELECT count(*) FROM pg_auth_members WHERE roleid=role_oid)<>1
    OR NOT EXISTS(SELECT 1 FROM pg_auth_members WHERE roleid=role_oid AND member=operator_oid
      AND grantor=10 AND admin_option AND NOT inherit_option AND NOT set_option) THEN
    RAISE EXCEPTION 'Unexpected catalog membership';
  END IF;
  IF has_database_privilege(target,current_database(),'CREATE') OR EXISTS(SELECT 1 FROM pg_namespace n
    WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema' AND has_schema_privilege(target,n.oid,'CREATE')) THEN
    RAISE EXCEPTION 'Unexpected catalog create privilege';
  END IF;
  IF EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema' AND has_schema_privilege(target,n.oid,'USAGE')
    AND CASE WHEN c.relkind IN ('r','p','v','m','f') THEN
      (has_table_privilege(target,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
      OR has_any_column_privilege(target,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')) ELSE false END) THEN
    RAISE EXCEPTION 'Unexpected catalog table privilege';
  END IF;
  IF EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname NOT LIKE 'pg_%' AND has_schema_privilege(target,n.oid,'USAGE')
    AND CASE WHEN c.relkind='S' THEN has_sequence_privilege(target,c.oid,'USAGE,SELECT,UPDATE') ELSE false END) THEN
    RAISE EXCEPTION 'Unexpected catalog sequence privilege';
  END IF;
  IF EXISTS(SELECT 1 FROM unnest(allowed) f(oid) WHERE NOT has_function_privilege(target,f.oid,'EXECUTE'))
    OR EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
      WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema'
      AND p.prorettype NOT IN ('pg_catalog.trigger'::regtype,'pg_catalog.event_trigger'::regtype)
      AND has_schema_privilege(target,n.oid,'USAGE') AND has_function_privilege(target,p.oid,'EXECUTE')
      AND NOT p.oid=ANY(allowed)) THEN RAISE EXCEPTION 'Unexpected catalog function privilege'; END IF;
END
$admit$;
-- No LOGIN, password, or changes to the existing runtime roles.
