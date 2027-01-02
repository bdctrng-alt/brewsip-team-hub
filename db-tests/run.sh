#!/usr/bin/env bash
# Database tests: starts a throwaway Postgres on this machine, never connects to Staging or Production.
#   bash db-tests/run.sh        (all of it; CLOCK and TESTS are for shifts.sh; needs PostgreSQL 16+ and faketime; made-up people only)
# schema.sql = structure, functions, rules of who sees what, as on Staging after SQL 58. Newer drafts are run on top.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
bin="$(ls -d /usr/lib/postgresql/*/bin | sort -V | tail -1)"
dir="$(mktemp -d)"
run=()
# Postgres refuses to run as root.
if [ "$(id -u)" = 0 ]; then chown postgres "$dir"; run=(setpriv --reuid=postgres --regid=postgres --clear-groups); fi
trap '"${run[@]}" "$bin/pg_ctl" -D "$dir/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$dir"' EXIT
"${run[@]}" "$bin/initdb" -D "$dir/data" -U postgres -A trust -E UTF8 --locale=C >/dev/null
# The clock starts at 23/12/2026 10:00 in Vietnam (CLOCK is in UTC), so "today" gives the same results every day.
"${run[@]}" env TZ=UTC FAKETIME="@2026-12-23 ${CLOCK:-03:00:00}" LD_PRELOAD="$(ls /usr/lib/*/faketime/libfaketime.so.1)" "$bin/pg_ctl" -D "$dir/data" -l "$dir/log" -w \
  -o "-k $dir -c listen_addresses='' -c fsync=off -c jit=off -c timezone=UTC" start </dev/null >/dev/null 2>&1
export PGHOST="$dir" PGUSER=postgres PGDATABASE=postgres PGOPTIONS='-c client_min_messages=warning'
sql() { "$bin/psql" -qAt -v ON_ERROR_STOP=1 "$@"; }
sql -c 'CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role;'
sql -f "$here/schema.sql" >/dev/null
d="$here/../.lovable/reviews/v1"
# Two digits first, so 100 comes after 99.
for f in "$d"/[0-9][0-9][!0-9]*.draft.sql "$d"/[0-9][0-9][0-9]*.draft.sql; do
  n="$(basename "$f" | grep -oE '^[0-9]+')"
  case "$f" in *rollback*) continue ;; esac
  if [ "$((10#$n))" -gt 58 ]; then echo "+ $(basename "$f")"; sql -f "$f" >/dev/null; fi
done
sql -f "$here/seed.sql" >/dev/null
out="$dir/out"
tests="${TESTS:-pay.test trial.test holiday.test holiday-days.test bonus.test access.test meals.test checklist.test checklist-cases.test checklist-out.test checklist-reports.test checklist-points.test checklist-not-early.test checklist-schedule.test delete-template.test kpi.test stock.test stock-keeper.test stock-in.test morning-cups.test days-off.test staffing.test no-show.test late-levels.test manager-hours.test customer-mistakes.test raise-levels.test coefficients.test split-fund.test shift-hours.test shift-revenue-parts.test staff-revenue.test push.test cancel-punch.test birthdays.test training-quiz.test ship-fees.test training-stores.test forgot-out.test shared-list.test}"
for t in $tests; do sql -f "$here/$t.sql"; done 2>&1 | tee "$out" | grep -E '^(ok|FAIL)|(^|: )ERROR:' || true
ok="$(grep -c '^ok' "$out" || true)"
bad="$(grep -cE '^FAIL|(^|: )ERROR:' "$out" || true)"
echo "$ok passed, $bad failed"
# A script that stops half way must not look like a success.
[ "$bad" = 0 ] && [ "$(grep -c '^done ' "$out")" = "$(wc -w <<<"$tests")" ]
