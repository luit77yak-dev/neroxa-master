"""Generate a review-only atomic SQL candidate; never connects to a database."""
import hashlib
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent
AUDIT = ROOT.parent
PINS = {
    "finance-shared-transition.sql": "658c76bf41ff8ab2e34051763593b9731ad5ba84",
    "orders-live-boundary.sql": "5b71d333e5d9a9ee15fe2c341b5a447491019d82",
    "orders-reversal-boundary.sql": "ae12fb720cd2a0d3ff679fc7bb61e276b9976600",
    "orders-roles-review.sql": "7613cc4401285e3ee753173af4947fde7dcd0e39",
}
ARCHIVE_PIN = "309b08010d0fb266ca5d8e18e5c50d6d28f8b08f60493203462fb8a5710545f6"


def require(condition, label):
    if not condition:
        raise RuntimeError(label)


def pinned(name):
    data = (ROOT / name).read_bytes()
    digest = hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()
    require(digest == PINS[name], "SOURCE_PIN_MISMATCH")
    return data.decode()


def transaction_body(name):
    source = pinned(name).strip()
    require(source.startswith("BEGIN;\n") and source.endswith("\nCOMMIT;"), "TRANSACTION_BOUNDARY")
    return source[len("BEGIN;\n"):-len("\nCOMMIT;")]


records = [
    json.loads(line)
    for line in (AUDIT / "sources.ndjson").read_text().splitlines()
    if line
]
matches = [r for r in records if r["path"] == "review-only/master-finance-boundary.sql"]
require(len(matches) == 1, "ARCHIVE_RECORD")
record = matches[0]
require(record["sha256"] == ARCHIVE_PIN == hashlib.sha256(record["content"].encode()).hexdigest(), "ARCHIVE_PIN")
source = record["content"]
start = "CREATE FUNCTION private.neroxa_process_renewal_core_v1("
end = "REVOKE ALL ON FUNCTION private.neroxa_process_renewal_core_v1(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,neroxa_commercial_runtime,neroxa_commercial_admin_runtime,neroxa_commercial_master_runtime;"
require(source.count(start) == 1 and source.count(end) == 1, "RENEWAL_EXTRACTION")
renewal = source[source.index(start):source.index(end) + len(end)]
roles = pinned("orders-roles-review.sql")
require(roles.count("ROLLBACK;") == 1 and roles.count("BEGIN;") == 1, "ROLE_BOUNDARY")
role_body = roles.split("BEGIN;", 1)[1].split("ROLLBACK;", 1)[0]

preflight = """
-- REVIEW ONLY. Requires an independently approved exact digest, private direct
-- verify-full connection to db.iefaoaqzltvpfabyeelj.supabase.co and maintenance
-- window. SQL alone cannot prove the Supabase project or operator admission.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';
DO $preflight$
BEGIN
 IF current_database()<>'postgres' OR current_setting('server_version_num')::int/10000<>17
 OR current_user<>'postgres' OR session_user<>'postgres'
 OR NOT coalesce((SELECT ssl FROM pg_stat_ssl WHERE pid=pg_backend_pid()),false)
 THEN RAISE EXCEPTION 'Wrong installation identity or TLS'; END IF;
 IF md5(pg_get_functiondef(to_regprocedure('private.neroxa_master_finance_v1(text,jsonb)'))) IS DISTINCT FROM 'ac83133c9dd4bf8e7d5d5e9a624ffeb2'
 OR md5(pg_get_functiondef(to_regprocedure('public.record_neroxa_audit(text,text,uuid,uuid,jsonb)'))) IS DISTINCT FROM '529d3e09505f2780ebb62c02ccb969f3'
 OR md5(pg_get_functiondef(to_regprocedure('public.activate_neroxa_contract_and_subscription(uuid)'))) IS DISTINCT FROM '2b4e90e95c4619b17f8f672401a99ace'
 THEN RAISE EXCEPTION 'Commercial baseline changed'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=to_regprocedure('private.neroxa_master_finance_v1(text,jsonb)') AND proowner='postgres'::regrole AND prosecdef AND proacl::text='{postgres=X/postgres,neroxa_commercial_master_runtime=X/postgres}')
 THEN RAISE EXCEPTION 'Existing Master finance ACL changed'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE oid=10 AND rolname='supabase_admin' AND rolsuper) OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND NOT rolsuper AND rolcreaterole) THEN RAISE EXCEPTION 'Commercial role creator changed'; END IF;
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('neroxa_commercial_orders_checkout','neroxa_commercial_orders_webhook'))
 OR to_regprocedure('private.neroxa_process_renewal_core_v1(uuid,uuid)') IS NOT NULL
 OR to_regprocedure('private.neroxa_advance_paid_period_v1(uuid,uuid)') IS NOT NULL
 OR EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='private' AND (p.proname LIKE 'neroxa_orders_%' OR p.proname IN ('neroxa_issue_orders_payment_link_v1','neroxa_resolve_orders_payment_link_v1')))
 OR EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='private' AND c.relname LIKE 'neroxa_orders_%')
 THEN RAISE EXCEPTION 'Unexpected existing Orders state; inspect, do not retry'; END IF;
END $preflight$;
"""

postflight = """
-- Restore exactly the already observed Master finance EXECUTE permission.
GRANT EXECUTE ON FUNCTION private.neroxa_master_finance_v1(text,jsonb) TO neroxa_commercial_master_runtime;
DO $postflight$
DECLARE r record; f record;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=to_regprocedure('private.neroxa_master_finance_v1(text,jsonb)') AND proowner='postgres'::regrole AND prosecdef AND proacl::text='{postgres=X/postgres,neroxa_commercial_master_runtime=X/postgres}')
 THEN RAISE EXCEPTION 'Master finance ACL restoration failed'; END IF;
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='private' AND c.relname IN ('neroxa_orders_live_intents_v1','neroxa_orders_finance_holds_v1','neroxa_orders_payment_links_v1') AND c.relrowsecurity AND c.relowner='postgres'::regrole)<>3
 THEN RAISE EXCEPTION 'Orders table security mismatch'; END IF;
 FOR f IN SELECT p.oid,p.proowner,p.proacl FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='private' AND (p.proname LIKE 'neroxa_orders_%' OR p.proname IN ('neroxa_issue_orders_payment_link_v1','neroxa_resolve_orders_payment_link_v1','neroxa_process_renewal_core_v1','neroxa_advance_paid_period_v1')) LOOP
  IF f.proowner<>'postgres'::regrole OR EXISTS(SELECT 1 FROM aclexplode(coalesce(f.proacl,acldefault('f',f.proowner))) a WHERE a.grantee<>f.proowner AND a.privilege_type='EXECUTE') THEN RAISE EXCEPTION 'Unexpected finance execution ACL'; END IF;
 END LOOP;
 FOR r IN SELECT oid FROM pg_roles WHERE rolname IN ('neroxa_commercial_orders_checkout','neroxa_commercial_orders_webhook') LOOP
  IF has_schema_privilege(r.oid,'private','USAGE') THEN RAISE EXCEPTION 'Orders role not closed'; END IF;
 END LOOP;
 IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.neroxa_subscriptions'::regclass AND tgname='trg_neroxa_orders_hold_guard_v1' AND tgenabled='O' AND NOT tgisinternal) THEN RAISE EXCEPTION 'Reversal guard missing'; END IF;
 RAISE NOTICE 'ORDERS_INSTALL_STRUCTURAL_CHECK=PASS; ORDERS_ROLES_NOLOGIN=PASS; MASTER_FINANCE_ACL_PRESERVED=PASS';
END $postflight$;
COMMIT;
"""

sql = "\n".join([preflight, renewal, *(transaction_body(n) for n in PINS if n != "orders-roles-review.sql"), role_body, postflight])
require(sql.count("\nBEGIN;") == 1 and sql.count("\nCOMMIT;") == 1, "ATOMIC_BOUNDARY")
require(sql.count("\nGRANT ") == 1, "UNEXPECTED_GRANT")
require("CREATE ROLE neroxa_commercial_orders_checkout NOLOGIN" in sql and "CREATE ROLE neroxa_commercial_orders_webhook NOLOGIN" in sql, "ROLES_NOT_CLOSED")
require("CREATE FUNCTION private.neroxa_billing_cron_tick_v1" not in sql, "CRON_OUT_OF_SCOPE")
require(len(sys.argv) == 2, "EXPLICIT_OUTPUT_REQUIRED")
with Path(sys.argv[1]).open("x") as f:
    f.write(sql)
print("ORDERS_INSTALL_CANDIDATE_SHA256=" + hashlib.sha256(sql.encode()).hexdigest())
print("PINNED_SOURCES=PASS; ATOMIC_ASSEMBLY=PASS; EXECUTION=NO; ADMISSION=CLOSED")
