-- ACL proof only, against the disposable fixture. Not a production migration.
\set ON_ERROR_STOP on
DO $$
BEGIN
  IF current_database() <> 'neroxa_first_payment_fixture' THEN
    RAISE EXCEPTION 'Not the isolated fixture database';
  END IF;
END;
$$;

BEGIN;
CREATE ROLE fixture_browser NOLOGIN NOINHERIT;
CREATE ROLE fixture_checkout_worker NOLOGIN NOINHERIT;
CREATE ROLE fixture_webhook_worker NOLOGIN NOINHERIT;

REVOKE ALL ON SCHEMA fixture_reconciliation FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA fixture_reconciliation FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA fixture_reconciliation FROM PUBLIC;
GRANT USAGE ON SCHEMA fixture_reconciliation TO fixture_checkout_worker,fixture_webhook_worker;

-- Function entrypoint ACL only. Workers are not yet enabled to execute the
-- invoker bodies: their table/column grants and session verification require
-- a separately reviewed production design. No SECURITY DEFINER is introduced.
GRANT EXECUTE ON FUNCTION fixture_reconciliation.reserve_preference(uuid,uuid,timestamptz),
  fixture_reconciliation.save_preference(text,text,text),
  fixture_reconciliation.mark_preference_uncertain(text)
TO fixture_checkout_worker;
GRANT EXECUTE ON FUNCTION fixture_reconciliation.reconcile_initial(
  uuid,text,text,numeric,text,text,text,text,timestamptz
) TO fixture_webhook_worker;

DO $$
DECLARE
  fn record;
  rel record;
  role_name text;
  expected boolean;
BEGIN
  FOR fn IN SELECT p.oid,p.proname,p.prosecdef FROM pg_proc p
    JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='fixture_reconciliation'
  LOOP
    IF fn.prosecdef THEN RAISE EXCEPTION 'unexpected definer: %',fn.proname; END IF;
    FOREACH role_name IN ARRAY ARRAY['fixture_browser','fixture_checkout_worker','fixture_webhook_worker']
    LOOP
      expected := (role_name='fixture_checkout_worker' AND fn.proname IN
        ('reserve_preference','save_preference','mark_preference_uncertain'))
        OR (role_name='fixture_webhook_worker' AND fn.proname='reconcile_initial');
      IF has_function_privilege(role_name,fn.oid,'EXECUTE') IS DISTINCT FROM expected THEN
        RAISE EXCEPTION 'unexpected execute ACL: % %',role_name,fn.proname;
      END IF;
    END LOOP;
  END LOOP;
  FOR rel IN SELECT c.oid,c.relname FROM pg_class c
    JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='fixture_reconciliation'
    AND c.relkind='r'
  LOOP
    FOREACH role_name IN ARRAY ARRAY['fixture_browser','fixture_checkout_worker','fixture_webhook_worker']
    LOOP
      IF has_table_privilege(role_name,rel.oid,'SELECT,INSERT,UPDATE,DELETE') THEN
        RAISE EXCEPTION 'unexpected direct table ACL: % %',role_name,rel.relname;
      END IF;
    END LOOP;
  END LOOP;
  IF has_schema_privilege('fixture_browser','fixture_reconciliation','USAGE')
    OR pg_has_role('fixture_browser','fixture_checkout_worker','MEMBER')
    OR pg_has_role('fixture_browser','fixture_webhook_worker','MEMBER')
    OR pg_has_role('fixture_checkout_worker','fixture_webhook_worker','MEMBER')
    OR pg_has_role('fixture_webhook_worker','fixture_checkout_worker','MEMBER') THEN
    RAISE EXCEPTION 'unexpected privilege inheritance';
  END IF;
END;
$$;

-- Actual SET ROLE denial, even if a caller can set the fixture-only GUC.
SET LOCAL ROLE fixture_browser;
SELECT set_config('neroxa.fixture.role','SUPER_ADMIN',true);
DO $$
BEGIN
  BEGIN
    PERFORM fixture_reconciliation.reserve_preference(gen_random_uuid(),gen_random_uuid(),now());
    RAISE EXCEPTION 'browser executed reservation';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN
    PERFORM fixture_reconciliation.reconcile_initial(gen_random_uuid(),'fake','fake',1,
      'BRL','TEST','987','APPROVED',now());
    RAISE EXCEPTION 'browser executed settlement';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN
    PERFORM count(*) FROM fixture_reconciliation.receipts;
    RAISE EXCEPTION 'browser read receipts';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END;
$$;
RESET ROLE;

SET LOCAL ROLE fixture_checkout_worker;
DO $$
BEGIN
  BEGIN
    PERFORM fixture_reconciliation.reconcile_initial(gen_random_uuid(),'fake','fake',1,
      'BRL','TEST','987','APPROVED',now());
    RAISE EXCEPTION 'checkout worker executed settlement';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END;
$$;
RESET ROLE;

SET LOCAL ROLE fixture_webhook_worker;
DO $$
BEGIN
  BEGIN
    PERFORM fixture_reconciliation.reserve_preference(gen_random_uuid(),gen_random_uuid(),now());
    RAISE EXCEPTION 'webhook worker executed reservation';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END;
$$;
RESET ROLE;

-- No roles/grants from this proof survive even within the fixture.
ROLLBACK;
SELECT 'PASS: isolated function ACL, browser denial and worker separation' AS result;
