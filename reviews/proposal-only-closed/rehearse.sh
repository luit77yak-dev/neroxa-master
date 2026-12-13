#!/usr/bin/env bash
set -euo pipefail

review=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
cd "$review/../.."
archive=$(realpath "${1:?audited ZIP path required}")
evidence=$(realpath -m "${2:?evidence directory required}")
mkdir -p "$evidence"
python3 "$review/package.py" "$archive" "$evidence"
python3 reviews/promissao-commercial-package/baseline.py > "$evidence/baseline.fixture.sql"
git show b096951dab0658129fd77ab9c65f29cb82eebee7:reviews/promissao-proposal-only/legacy-token.fixture.sql > "$evidence/legacy.fixture.sql"
container=$(docker run --rm -d --network none -e POSTGRES_PASSWORD=fixture-local-only postgres:17.11-bookworm)
trap 'docker stop "$container" >/dev/null' EXIT
for attempt in $(seq 1 30); do
  if docker exec "$container" pg_isready -q -U postgres; then
    [[ $(docker exec "$container" psql -XAt -U postgres -c 'SHOW server_version_num' 2>/dev/null || true) == 170011 ]] && break
  fi
  sleep 1
done
psql() { docker exec -i "$container" psql -X -U postgres -v ON_ERROR_STOP=1 "$@"; }
[[ $(psql -Atc 'SHOW server_version_num') == 170011 ]]

{
  cat "$evidence/baseline.fixture.sql" "$evidence/legacy.fixture.sql"
  sed '/^REVOKE EXECUTE/,$d' "$review/fixture.sql"
  cat "$review/issue.preimage.sql" "$review/consume.preimage.sql"
  sed -n '/^REVOKE EXECUTE/,$p' "$review/fixture.sql"
} | psql > "$evidence/fixture.log"

psql -v phase=baseline < "$review/legacy-differential.test.sql" > "$evidence/legacy-before.log"
# Hold the advisory key in a second session. The candidate must wait and
# time out before inspecting or changing objects. Readiness comes from pg_locks.
psql -c 'BEGIN; SELECT pg_advisory_xact_lock(17324004,111); SELECT pg_sleep(8); COMMIT' > "$evidence/lock-holder.log" &
holder=$!
for attempt in $(seq 1 30); do
  [[ $(psql -Atc "SELECT count(*) FROM pg_locks WHERE locktype='advisory' AND classid=17324004 AND objid=111 AND granted") == 1 ]] && break
  sleep 0.1
done
[[ $(psql -Atc "SELECT count(*) FROM pg_locks WHERE locktype='advisory' AND classid=17324004 AND objid=111 AND granted") == 1 ]]
if psql < "$evidence/install.closed.sql" > "$evidence/lock-refused.log" 2>&1; then
  echo 'Install ran while another session held the serialisation lock' >&2
  exit 1
fi
grep -Fq 'lock timeout' "$evidence/lock-refused.log"
wait "$holder"

# Force a late failure after the full DDL sequence but before its commit.
if sed "s/^COMMIT;$/SELECT CAST('FIXTURE_FORCED_FAILURE' AS integer);/" "$evidence/install.closed.sql" |
  psql > "$evidence/atomic-failure.log" 2>&1; then
  echo 'Forced late failure unexpectedly succeeded' >&2
  exit 1
fi
grep -Fq 'FIXTURE_FORCED_FAILURE' "$evidence/atomic-failure.log"
[[ $(psql -Atc "SELECT to_regnamespace('neroxa_preacceptance') IS NULL AND NOT EXISTS(SELECT 1 FROM public.neroxa_plans WHERE slug='food-personalizado')") == t ]]

psql < "$evidence/install.closed.sql" > "$evidence/install.log"
if psql < "$evidence/install.closed.sql" > "$evidence/reinstall-refused.log" 2>&1; then
  echo 'Reinstall unexpectedly succeeded' >&2
  exit 1
fi
grep -Fq 'COMMERCIAL_PREIMAGE_ALREADY_CHANGED' "$evidence/reinstall-refused.log"
psql -v phase=installed < "$review/legacy-differential.test.sql" > "$evidence/legacy-after.log"
psql < "$review/proposal-boundary.test.sql" > "$evidence/proposal-boundary.log"

# Persist one otherwise unused authorization, then verify refusal and its
# transactional rollback. This changes only the disposable database.
psql <<'SQL' > "$evidence/history-seed.log"
INSERT INTO neroxa_preacceptance.negotiated_draft_authorizations
SELECT '61000000-0000-4000-8000-000000000099', '30000000-0000-4000-8000-000000000001',
 id,'10000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001',
 'FIXTURE HISTORY',current_date+1,now()+interval '1 hour',NULL FROM public.neroxa_plans WHERE slug='food-personalizado';
SQL
if psql < "$evidence/reverse.closed.sql" > "$evidence/history-refused.log" 2>&1; then
  echo 'Reversal accepted history' >&2
  exit 1
fi
grep -Fq 'PROPOSAL_ONLY_HISTORY_OR_RUNTIME_PRESENT' "$evidence/history-refused.log"
[[ $(psql -Atc 'SELECT count(*) FROM neroxa_preacceptance.negotiated_draft_authorizations') == 1 ]]
psql -c 'DELETE FROM neroxa_preacceptance.negotiated_draft_authorizations' >> "$evidence/history-seed.log"

# Drift in an installed function's configuration must prevent reversal.
psql -c 'ALTER FUNCTION private.neroxa_customer_link_v1(text,jsonb) SET search_path TO public' > "$evidence/drift-seed.log"
if psql < "$evidence/reverse.closed.sql" > "$evidence/drift-refused.log" 2>&1; then
  echo 'Reversal accepted function drift' >&2
  exit 1
fi
grep -Fq 'PROPOSAL_ONLY_INSTALLED_CATALOG_DRIFT' "$evidence/drift-refused.log"
psql -c "ALTER FUNCTION private.neroxa_customer_link_v1(text,jsonb) SET search_path TO ''" >> "$evidence/drift-seed.log"
psql < "$evidence/reverse.closed.sql" > "$evidence/reverse.log"
psql -v phase=restored < "$review/legacy-differential.test.sql" > "$evidence/legacy-restored.log"
printf '%s\n' PG_17_11_PASS LEGACY_BEFORE_AFTER_RESTORED_PASS CLOSED_INSTALL_PASS SERIALISATION_PASS ATOMIC_FAILURE_PASS REINSTALL_REFUSAL_PASS \
 CUSTOM_LEGACY_CAPABILITIES_DENIED_PASS HISTORY_REFUSAL_PASS CATALOG_DRIFT_REFUSAL_PASS CLOSED_REVERSAL_PASS |
 tee "$evidence/results.txt"
