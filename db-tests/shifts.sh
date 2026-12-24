#!/usr/bin/env bash
# Who is asked at Ra ca, what moves and who helped, for every shift of both stores at the time it ends (see shifts.clock.sql).
#   bash db-tests/shifts.sh
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pids=(); bad=0
# Shift ends 12:00, 14:30, 15:00, 16:00, 17:00, 18:00, 19:00, 22:00, 23:00 in Vietnam, one minute later, in UTC.
for c in 05:01 07:31 08:01 09:01 10:01 11:01 12:01 15:01 16:01; do
  CLOCK="$c:00" TESTS=shifts.clock bash "$here/run.sh" >"$tmp/$c" 2>&1 & pids+=($!)
  [ "$((${#pids[@]} % 3))" = 0 ] && { for p in "${pids[@]: -3}"; do wait "$p" || bad=1; done; }
done
grep -hE '^(ok|FAIL)|ERROR:' "$tmp"/*
exit "$bad"
