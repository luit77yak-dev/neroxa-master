-- Review-only candidate. NOLOGIN remains mandatory. No credentials, no application writes.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
DO $commercial$
BEGIN
 IF current_database()<>'postgres' OR current_setting('server_version_num')::int/10000<>17 OR current_user<>'postgres' OR session_user<>'postgres' OR NOT coalesce((SELECT ssl FROM pg_stat_ssl WHERE pid=pg_backend_pid()),false) THEN RAISE EXCEPTION 'Wrong commercial identity or TLS'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE oid=10 AND rolname='supabase_admin' AND rolsuper) OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND NOT rolsuper AND rolcreaterole) THEN RAISE EXCEPTION 'Commercial administrator mismatch'; END IF;
 IF md5(pg_get_functiondef('private.neroxa_master_finance_v1(text,jsonb)'::regprocedure)) IS DISTINCT FROM 'b7f80c745238191584dd0bd6d39f9f1f' OR NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid='private.neroxa_master_finance_v1(text,jsonb)'::regprocedure AND proacl::text='{postgres=X/postgres,neroxa_commercial_master_runtime=X/postgres}') THEN RAISE EXCEPTION 'Installed finance baseline mismatch'; END IF;
 IF md5(pg_get_functiondef('private.neroxa_orders_live_checkout_v1(text,jsonb)'::regprocedure)) IS DISTINCT FROM '44fc4f3f5da550b6a0f0d0fbb222363d' OR md5(pg_get_functiondef('private.neroxa_orders_live_webhook_v1(text,jsonb)'::regprocedure)) IS DISTINCT FROM 'b184e5762c88a3438b1d19e8cdff3e06' THEN RAISE EXCEPTION 'Installed service definition mismatch'; END IF;
 IF (SELECT count(*) FROM pg_proc WHERE oid IN ('private.neroxa_orders_live_checkout_v1(text,jsonb)'::regprocedure,'private.neroxa_orders_live_webhook_v1(text,jsonb)'::regprocedure) AND proowner='postgres'::regrole AND prosecdef AND proacl::text='{postgres=X/postgres}')<>2 THEN RAISE EXCEPTION 'Installed service ACL mismatch'; END IF;
END
$commercial$;
-- BEGIN SHARED POLICY
DO $before$
DECLARE r record; target oid;
BEGIN
 IF (SELECT count(*) FROM pg_roles WHERE rolname IN ('neroxa_commercial_orders_checkout','neroxa_commercial_orders_webhook'))<>2 THEN RAISE EXCEPTION 'Missing Orders identity'; END IF;
 FOR r IN SELECT * FROM pg_roles WHERE rolname IN ('neroxa_commercial_orders_checkout','neroxa_commercial_orders_webhook') LOOP
  target := CASE WHEN r.rolname='neroxa_commercial_orders_checkout' THEN 'private.neroxa_orders_live_checkout_v1(text,jsonb)'::regprocedure ELSE 'private.neroxa_orders_live_webhook_v1(text,jsonb)'::regprocedure END;
  IF r.rolcanlogin OR r.rolinherit OR r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls OR r.rolconnlimit<>2 THEN RAISE EXCEPTION 'Unsafe Orders identity'; END IF;
  IF EXISTS(SELECT 1 FROM pg_auth_members WHERE member=r.oid) OR EXISTS(SELECT 1 FROM pg_auth_members a WHERE a.roleid=r.oid AND NOT (a.member=current_user::regrole AND a.grantor=10 AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)) OR (SELECT count(*) FROM pg_auth_members WHERE roleid=r.oid) <> (SELECT CASE WHEN rolsuper THEN 0 ELSE 1 END FROM pg_roles WHERE rolname=current_user) THEN RAISE EXCEPTION 'Unexpected Orders memberships'; END IF;
  IF has_database_privilege(r.oid,current_database(),'CREATE') OR EXISTS(SELECT 1 FROM pg_namespace n WHERE has_schema_privilege(r.oid,n.oid,'CREATE')) THEN RAISE EXCEPTION 'Unexpected create privileges'; END IF;
  IF NOT has_database_privilege(r.oid,current_database(),'CONNECT') THEN RAISE EXCEPTION 'CONNECT required'; END IF;
  IF has_schema_privilege(r.oid,'private','USAGE') IS DISTINCT FROM false OR has_function_privilege(r.oid,target,'EXECUTE') IS DISTINCT FROM false THEN RAISE EXCEPTION 'Unexpected service permission state'; END IF;
  IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='private' AND has_function_privilege(r.oid,p.oid,'EXECUTE')) THEN RAISE EXCEPTION 'Unexpected private function privilege'; END IF;
  IF EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND c.relkind IN ('r','p','v','m','f','S') AND has_schema_privilege(r.oid,n.oid,'USAGE') AND CASE WHEN c.relkind='S' THEN has_sequence_privilege(r.oid,c.oid,'USAGE,SELECT,UPDATE') ELSE has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,REFERENCES') END) THEN RAISE EXCEPTION 'Unexpected direct relation privilege'; END IF;
  IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND has_schema_privilege(r.oid,n.oid,'USAGE') AND has_function_privilege(r.oid,p.oid,'EXECUTE') AND p.prorettype<>'trigger'::regtype AND true) THEN RAISE EXCEPTION 'Unexpected callable application function'; END IF;
 END LOOP;
 RAISE NOTICE 'ORDERS_GRANTS_BEFORE=PASS';
END
$before$;
GRANT USAGE ON SCHEMA private TO neroxa_commercial_orders_checkout,neroxa_commercial_orders_webhook;
GRANT EXECUTE ON FUNCTION private.neroxa_orders_live_checkout_v1(text,jsonb) TO neroxa_commercial_orders_checkout;
GRANT EXECUTE ON FUNCTION private.neroxa_orders_live_webhook_v1(text,jsonb) TO neroxa_commercial_orders_webhook;
DO $after$
DECLARE r record; target oid;
BEGIN
 IF (SELECT count(*) FROM pg_roles WHERE rolname IN ('neroxa_commercial_orders_checkout','neroxa_commercial_orders_webhook'))<>2 THEN RAISE EXCEPTION 'Missing Orders identity'; END IF;
 FOR r IN SELECT * FROM pg_roles WHERE rolname IN ('neroxa_commercial_orders_checkout','neroxa_commercial_orders_webhook') LOOP
  target := CASE WHEN r.rolname='neroxa_commercial_orders_checkout' THEN 'private.neroxa_orders_live_checkout_v1(text,jsonb)'::regprocedure ELSE 'private.neroxa_orders_live_webhook_v1(text,jsonb)'::regprocedure END;
  IF r.rolcanlogin OR r.rolinherit OR r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls OR r.rolconnlimit<>2 THEN RAISE EXCEPTION 'Unsafe Orders identity'; END IF;
  IF EXISTS(SELECT 1 FROM pg_auth_members WHERE member=r.oid) OR EXISTS(SELECT 1 FROM pg_auth_members a WHERE a.roleid=r.oid AND NOT (a.member=current_user::regrole AND a.grantor=10 AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)) OR (SELECT count(*) FROM pg_auth_members WHERE roleid=r.oid) <> (SELECT CASE WHEN rolsuper THEN 0 ELSE 1 END FROM pg_roles WHERE rolname=current_user) THEN RAISE EXCEPTION 'Unexpected Orders memberships'; END IF;
  IF has_database_privilege(r.oid,current_database(),'CREATE') OR EXISTS(SELECT 1 FROM pg_namespace n WHERE has_schema_privilege(r.oid,n.oid,'CREATE')) THEN RAISE EXCEPTION 'Unexpected create privileges'; END IF;
  IF NOT has_database_privilege(r.oid,current_database(),'CONNECT') THEN RAISE EXCEPTION 'CONNECT required'; END IF;
  IF has_schema_privilege(r.oid,'private','USAGE') IS DISTINCT FROM true OR has_function_privilege(r.oid,target,'EXECUTE') IS DISTINCT FROM true THEN RAISE EXCEPTION 'Unexpected service permission state'; END IF;
  IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='private' AND p.oid<>target AND has_function_privilege(r.oid,p.oid,'EXECUTE')) THEN RAISE EXCEPTION 'Unexpected private function privilege'; END IF;
  IF EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND c.relkind IN ('r','p','v','m','f','S') AND has_schema_privilege(r.oid,n.oid,'USAGE') AND CASE WHEN c.relkind='S' THEN has_sequence_privilege(r.oid,c.oid,'USAGE,SELECT,UPDATE') ELSE has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,REFERENCES') END) THEN RAISE EXCEPTION 'Unexpected direct relation privilege'; END IF;
  IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_%' AND has_schema_privilege(r.oid,n.oid,'USAGE') AND has_function_privilege(r.oid,p.oid,'EXECUTE') AND p.prorettype<>'trigger'::regtype AND p.oid<>target AND true) THEN RAISE EXCEPTION 'Unexpected callable application function'; END IF;
 END LOOP;
 RAISE NOTICE 'ORDERS_GRANTS_AFTER=PASS';
END
$after$;
-- END SHARED POLICY
COMMIT;
