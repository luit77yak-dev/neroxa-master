-- PG17 role rehearsal; no explicit membership, login or service grant.
BEGIN;
SET LOCAL createrole_self_grant = '';
CREATE ROLE neroxa_commercial_orders_checkout NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 2;
CREATE ROLE neroxa_commercial_orders_webhook NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 2;
DO $$
DECLARE r record; f record; t record; expected_memberships integer;
BEGIN
 SELECT CASE WHEN rolsuper THEN 0 ELSE 1 END INTO STRICT expected_memberships FROM pg_roles WHERE rolname=current_user;
 FOR r IN SELECT * FROM pg_roles WHERE rolname IN ('neroxa_commercial_orders_checkout','neroxa_commercial_orders_webhook') LOOP
  IF r.rolcanlogin OR r.rolinherit OR r.rolsuper OR r.rolcreatedb OR r.rolcreaterole OR r.rolreplication OR r.rolbypassrls OR r.rolconnlimit<>2 THEN RAISE EXCEPTION 'Unsafe role attributes'; END IF;
  -- PG17 automatically grants the creator ADMIN-only membership when it is not a superuser.
  -- No incoming memberships, no optional SET/INHERIT grant, and no other grantor.
  IF EXISTS(SELECT 1 FROM pg_auth_members WHERE member=r.oid)
  OR EXISTS(SELECT 1 FROM pg_auth_members a WHERE a.roleid=r.oid AND NOT (
     NOT (SELECT rolsuper FROM pg_roles WHERE rolname=current_user)
     AND a.member=(SELECT oid FROM pg_roles WHERE rolname=current_user)
     AND a.grantor=10 AND EXISTS(SELECT 1 FROM pg_roles WHERE oid=10 AND rolsuper)
     AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option
  ))
  OR (SELECT count(*) FROM pg_auth_members WHERE roleid=r.oid) <>
     expected_memberships
  THEN RAISE EXCEPTION 'Unexpected Orders membership'; END IF;
  IF has_schema_privilege(r.oid,'private','USAGE') THEN RAISE EXCEPTION 'Unexpected Orders schema access'; END IF;
  FOR f IN SELECT p.oid FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='private' AND p.proname LIKE 'neroxa_orders_%' LOOP
   IF has_function_privilege(r.oid,f.oid,'EXECUTE') THEN RAISE EXCEPTION 'Unexpected Orders execution'; END IF;
  END LOOP;
  FOR t IN SELECT c.oid FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('private','public') AND c.relkind IN ('r','p','v') LOOP
   IF has_table_privilege(r.oid,t.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN RAISE EXCEPTION 'Unexpected direct access'; END IF;
  END LOOP;
 END LOOP;
 IF (SELECT count(*) FROM pg_roles WHERE rolname IN ('neroxa_commercial_orders_checkout','neroxa_commercial_orders_webhook'))<>2 THEN RAISE EXCEPTION 'Missing roles'; END IF;
END $$;
ROLLBACK;
DO $$
BEGIN
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('neroxa_commercial_orders_checkout','neroxa_commercial_orders_webhook')) THEN RAISE EXCEPTION 'Role rollback failed'; END IF;
 RAISE NOTICE 'ORDERS_CLOSED_ROLES=PASS; NOLOGIN=PASS; NO_SERVICE_GRANTS=PASS; ROLE_MEMBERSHIP_POLICY=PASS; ROLE_ROLLBACK=PASS';
END $$;
