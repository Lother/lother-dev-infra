#!/usr/bin/env bash
# Check each fail2ban filter against sample access-log lines:
# the 203.0.113.x lines must all match, the 198.51.100.x lines must not.
set -euo pipefail
cd "$(dirname "$0")/.."

fail=0
for filter in nginx-scan nginx-4xx; do
    log=tests/${filter}.log
    expected=$(grep -c '203\.0\.113\.' "$log")
    out=$(fail2ban-regex --print-all-missed "$log" "fail2ban/filter.d/${filter}.conf")
    matched=$(sed -n 's/^Lines: .*, \([0-9]*\) matched.*/\1/p' <<<"$out")
    if [[ $matched != "$expected" ]] || grep -A50 '^|- Missed line' <<<"$out" | grep -q '203\.0\.113\.'; then
        echo "FAIL ${filter}: matched ${matched:-?}, expected ${expected}"
        echo "$out"
        fail=1
    else
        echo "ok   ${filter}: ${matched}/${expected} probe lines matched, normal traffic ignored"
    fi
done
exit $fail
