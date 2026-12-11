#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  COSIGN_TEST_DATABASE_URL=postgresql://.../empty_cosign_test \
    bash supabase/fixtures/workflows.sh migrate

  COSIGN_TEST_DATABASE_URL=postgresql://.../empty_cosign_test \
    COSIGN_FIXTURE_PASSWORD='local-only password (12+ chars)' \
    bash supabase/fixtures/workflows.sh seed

  COSIGN_TEST_DATABASE_URL=postgresql://.../empty_cosign_test \
    bash supabase/fixtures/workflows.sh reset

  bash supabase/fixtures/workflows.sh guard-check

Only explicit loopback PostgreSQL URLs with test/fixture/disposable database
names are accepted. Never points to hosted Supabase or Production.
USAGE
}

fail() {
  printf 'workflow fixtures: %s\n' "$1" >&2
  exit 1
}

validate_url() {
  local candidate="$1"
  COSIGN_TEST_DATABASE_URL="$candidate" python3 - <<'PY'
import os
import sys
from urllib.parse import parse_qsl, unquote, urlsplit

raw = os.environ.get("COSIGN_TEST_DATABASE_URL", "")
if not raw:
    print("COSIGN_TEST_DATABASE_URL is required", file=sys.stderr)
    sys.exit(1)

decoded = unquote(raw).lower()
if "hecmarjdbxnconcipnxp" in decoded:
    print("Production Supabase project ref is forbidden", file=sys.stderr)
    sys.exit(1)
if "uezrfdruqotvwzlzglqi" in decoded:
    print("Hosted Staging Supabase URLs are forbidden; use disposable PostgreSQL", file=sys.stderr)
    sys.exit(1)

try:
    parsed = urlsplit(raw)
except ValueError:
    print("database URL could not be parsed", file=sys.stderr)
    sys.exit(1)

if parsed.scheme not in ("postgres", "postgresql"):
    print("database URL must use postgres:// or postgresql://", file=sys.stderr)
    sys.exit(1)

host = (parsed.hostname or "").lower().rstrip(".")
if host not in ("localhost", "127.0.0.1", "::1"):
    print("database host must be localhost, 127.0.0.1, or ::1", file=sys.stderr)
    sys.exit(1)

if not parsed.netloc or not parsed.path or parsed.path == "/":
    print("database URL must identify a database by name", file=sys.stderr)
    sys.exit(1)

query = {key.lower() for key, _ in parse_qsl(parsed.query, keep_blank_values=True)}
if query.intersection({"host", "hostaddr", "service", "servicefile", "dbname"}):
    print("host/service/database override query parameters are forbidden", file=sys.stderr)
    sys.exit(1)

dbname = unquote(parsed.path[1:])
if "/" in dbname or not dbname:
    print("database URL must identify exactly one database", file=sys.stderr)
    sys.exit(1)
if not any(word in dbname.lower() for word in ("test", "fixture", "disposable")):
    print("database name must contain test, fixture, or disposable", file=sys.stderr)
    sys.exit(1)
if "prod" in dbname.lower() or "production" in dbname.lower():
    print("Production-like database names are forbidden", file=sys.stderr)
    sys.exit(1)

print(dbname)
PY
}

guard_check() {
  local accepted
  accepted="$(validate_url 'postgresql://tester:local-only@localhost:54322/empty_cosign_test')" \
    || fail 'guard self-check rejected a valid loopback disposable URL'
  [[ "$accepted" == "empty_cosign_test" ]] \
    || fail 'guard self-check returned the wrong database name'

  if validate_url 'postgresql://tester@db.hecmarjdbxnconcipnxp.supabase.co/postgres' >/dev/null 2>&1; then
    fail 'guard self-check allowed the Production project ref'
  fi
  if validate_url 'postgresql://tester@db.uezrfdruqotvwzlzglqi.supabase.co/postgres' >/dev/null 2>&1; then
    fail 'guard self-check allowed the hosted Staging project ref'
  fi
  if validate_url 'postgresql://tester@db.example.net/empty_cosign_test' >/dev/null 2>&1; then
    fail 'guard self-check allowed a non-loopback host'
  fi
  if validate_url 'postgresql://tester@localhost/production_cosign_test' >/dev/null 2>&1; then
    fail 'guard self-check allowed a Production-like database name'
  fi
  if validate_url 'postgresql://tester@localhost/empty_cosign_test?hostaddr=203.0.113.20' >/dev/null 2>&1; then
    fail 'guard self-check allowed a hostaddr override'
  fi
  if validate_url 'postgresql://tester@localhost/empty_cosign_test?application_name=hecmarjdbxnconcipnxp' >/dev/null 2>&1; then
    fail 'guard self-check allowed the Production project ref in URL metadata'
  fi
  printf 'workflow fixture URL guard checks passed (one local URL accepted; six unsafe URLs rejected)\n'
}

safe_psql() {
  local app_name="$1"
  local database_url="$2"
  shift 2
  # Do not let libpq environment overrides (especially PGHOSTADDR or
  # PGSERVICE) redirect an otherwise-local URL to another server.
  env -u PGHOST -u PGHOSTADDR -u PGPORT -u PGDATABASE -u PGUSER \
    -u PGSERVICE -u PGSERVICEFILE -u PGOPTIONS -u PGPASSWORD \
    -u PGPASSFILE "PGAPPNAME=$app_name" psql -w "$database_url" "$@"
}

action="${1:-}"
case "$action" in
  migrate|seed|reset) ;;
  guard-check) guard_check; exit 0 ;;
  -h|--help|help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

database_url="${COSIGN_TEST_DATABASE_URL:-}"
[[ -n "$database_url" ]] \
  || fail 'set COSIGN_TEST_DATABASE_URL to a disposable local PostgreSQL URL'
expected_db="$(validate_url "$database_url")" \
  || fail 'refusing unsafe database URL'

if [[ "$action" == "seed" ]]; then
  [[ -n "${COSIGN_FIXTURE_PASSWORD:-}" ]] \
    || fail 'set COSIGN_FIXTURE_PASSWORD for the synthetic local Auth accounts'
  [[ "${#COSIGN_FIXTURE_PASSWORD}" -ge 12 ]] \
    || fail 'COSIGN_FIXTURE_PASSWORD must be at least 12 characters'
fi

command -v psql >/dev/null 2>&1 || fail 'psql is required'

# Verify the connection itself resolves to the same named disposable database.
# This never prints the URL or credentials.
actual_db="$(safe_psql cosign-local-fixture-guard "$database_url" \
  -X -qAt -v ON_ERROR_STOP=1 -c 'select current_database()')" \
  || fail 'could not connect to the local disposable database'
[[ "$actual_db" == "$expected_db" ]] \
  || fail 'connected database name does not match the guarded URL database name'

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

if [[ "$action" == "migrate" ]]; then
  relation_count="$(safe_psql cosign-local-fixture-migration-guard "$database_url" \
    -X -qAt -v ON_ERROR_STOP=1 -c "
      select count(*)
      from pg_catalog.pg_class relation
      join pg_catalog.pg_namespace namespace
        on namespace.oid = relation.relnamespace
      where namespace.nspname !~ '^(pg_|information_schema$)'
        and relation.relkind in ('r', 'p', 'v', 'm', 'S', 'f')")" \
    || fail 'could not inspect the local database before migration'
  [[ "$relation_count" == "0" ]] \
    || fail 'migration setup requires an empty disposable database; create a fresh one'
  env -u PGHOST -u PGHOSTADDR -u PGPORT -u PGDATABASE -u PGUSER \
    -u PGSERVICE -u PGSERVICEFILE -u PGOPTIONS -u PGPASSWORD -u PGPASSFILE \
    "COSIGN_TEST_DATABASE_URL=$database_url" bash "$repo_root/scripts/test-campaign-migrations.sh"
  printf 'Applied the repository migration test chain to empty local database %s.\n' "$actual_db"
  exit 0
fi

cd "$repo_root/supabase/fixtures"

if [[ "$action" == "seed" ]]; then
  safe_psql cosign-local-fixture-seed "$database_url" \
    -X -q -v ON_ERROR_STOP=1 <<'SQL'
begin;
\ir workflows-reset.sql
\ir workflows-seed.sql
commit;
SQL
  printf 'Seeded local Cosign workflows in database %s. Synthetic emails use @cosign-fixture.test; credentials are in COSIGN_FIXTURE_PASSWORD.\n' "$actual_db"
else
  safe_psql cosign-local-fixture-reset "$database_url" \
    -X -q -v ON_ERROR_STOP=1 <<'SQL'
begin;
\ir workflows-reset.sql
commit;
SQL
  printf 'Removed local Cosign workflow fixtures from database %s.\n' "$actual_db"
fi
