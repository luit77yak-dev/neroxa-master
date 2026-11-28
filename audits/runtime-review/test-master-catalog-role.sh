#!/usr/bin/env bash
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" = true ]]
[[ "${1:-}" =~ ^[a-f0-9]{64}$ ]]
container="$1"
[[ "$(docker inspect -f '{{.Config.Image}}' "$container")" = postgres:17 ]]
root() { docker exec -i "$container" psql -X -v ON_ERROR_STOP=1 -U fixture_root -d postgres "$@"; }
db() { docker exec -i "$container" psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres "$@"; }
root <<'SQL'
CREATE ROLE postgres LOGIN CREATEROLE NOSUPERUSER;
ALTER DATABASE postgres OWNER TO postgres;
ALTER SCHEMA private OWNER TO postgres;
ALTER SCHEMA neroxa_private OWNER TO postgres;
ALTER FUNCTION private.neroxa_master_catalog_v1(text,jsonb) OWNER TO postgres;
ALTER FUNCTION public.record_neroxa_audit(text,text,uuid,uuid,jsonb) OWNER TO postgres;
ALTER FUNCTION neroxa_private.has_delivery_instance_role(uuid,public.neroxa_organization_role[]) OWNER TO postgres;
CREATE FUNCTION public.neroxa_claim_cloudflare_grant(text,timestamptz,text) RETURNS boolean
LANGUAGE sql SECURITY DEFINER AS 'SELECT false';
ALTER FUNCTION public.neroxa_claim_cloudflare_grant(text,timestamptz,text) OWNER TO postgres;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA public,private,neroxa_private FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.neroxa_claim_cloudflare_grant(text,timestamptz,text)
TO neroxa_commercial_runtime,neroxa_commercial_admin_runtime;
SQL
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
candidate=audits/runtime-review/master-catalog-role-admission.sql
absent() {
  [[ "$(db -Atc "SELECT count(*) FROM pg_roles WHERE rolname='neroxa_commercial_master_runtime'")" = 0 ]]
}
expect_denial() {
  if db < "$1" > "$tmp/error" 2>&1; then echo UNEXPECTED_SUCCESS; exit 1; fi
  if ! grep -F "$2" "$tmp/error" >/dev/null; then cat "$tmp/error" >&2; exit 1; fi
  absent
}
expect_denial "$candidate" 'Catalog dependency preimage mismatch'
echo PRODUCTION_CATALOG_DEPENDENCY_PINS_REJECT_SYNTHETIC=PASS
db -Atc "SELECT md5(pg_get_functiondef(x::regprocedure)) FROM unnest(ARRAY['public.neroxa_claim_cloudflare_grant(text,timestamptz,text)','public.record_neroxa_audit(text,text,uuid,uuid,jsonb)','neroxa_private.has_delivery_instance_role(uuid,public.neroxa_organization_role[])']) x" > "$tmp/pins"
python3 - "$candidate" "$tmp/pins" "$tmp/fixture.sql" <<'PY'
import pathlib,re,sys
src=pathlib.Path(sys.argv[1]).read_text()
pins=pathlib.Path(sys.argv[2]).read_text().splitlines()
assert len(pins)==3 and all(re.fullmatch('[a-f0-9]{32}',p) for p in pins)
for old,new in zip(['ae94dbf915668783c67ecdf42ae540a3','529d3e09505f2780ebb62c02ccb969f3','0cbfea7f1cf1e7d9bc867c1a11008b38'],pins):
    assert src.count(old)==1
    src=src.replace(old,new)
pathlib.Path(sys.argv[3]).write_text(src)
PY
db -c "CREATE FUNCTION public.fixture_extra_catalog() RETURNS int LANGUAGE sql AS 'SELECT 1'"
expect_denial "$tmp/fixture.sql" 'Unexpected catalog function privilege'
db -c 'DROP FUNCTION public.fixture_extra_catalog()'
echo CATALOG_EXTRA_EXECUTE_ROLLBACK=PASS
root -c 'GRANT SELECT ON public.neroxa_storefront_products TO PUBLIC'
expect_denial "$tmp/fixture.sql" 'Unexpected catalog table privilege'
root -c 'REVOKE SELECT ON public.neroxa_storefront_products FROM PUBLIC'
echo CATALOG_TABLE_ACL_ROLLBACK=PASS
db < "$tmp/fixture.sql"
[[ "$(db -Atc "SELECT count(*) FROM pg_roles WHERE rolname='neroxa_commercial_master_runtime' AND NOT rolcanlogin AND NOT rolinherit AND NOT rolsuper AND NOT rolbypassrls AND rolconnlimit=5")" = 1 ]]
[[ "$(db -Atc "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('public','private','neroxa_private') AND has_schema_privilege('neroxa_commercial_master_runtime',n.oid,'USAGE') AND has_function_privilege('neroxa_commercial_master_runtime',p.oid,'EXECUTE')")" = 2 ]]
[[ "$(db -Atc "SELECT has_function_privilege('neroxa_commercial_runtime','private.neroxa_master_catalog_v1(text,jsonb)','EXECUTE') OR has_function_privilege('neroxa_commercial_admin_runtime','private.neroxa_master_catalog_v1(text,jsonb)','EXECUTE')")" = f ]]
echo MASTER_CATALOG_NOLOGIN_ACL_SYNTHETIC_PG17=PASS
echo COMMERCIAL_SQL_EXECUTED=NO
