#!/usr/bin/env bash
# Daily fail2ban summary mail: bans per jail, busiest IPs, watchdog restarts.

set -euo pipefail

F2B_LOG=${F2B_LOG:-/var/log/fail2ban.log}
MAIL_TO=${MAIL_TO:-}            # set in /etc/conf.d/fail2ban-alerts
[[ -n $MAIL_TO ]] || exit 0

cutoff=$(date -d '-1 day' '+%F %T')
bans=$(awk -v t="$cutoff" 'substr($0,1,19) >= t && / Ban /' "$F2B_LOG")

{
    printf 'To: %s\nSubject: [%s] fail2ban daily report\n\n' "$MAIL_TO" "$(hostname)"
    printf 'Bans in the last 24 hours (since %s)\n\n' "$cutoff"
    if [[ -z $bans ]]; then
        printf '  none\n'
    else
        grep -oE '\[[^]]+\] Ban' <<<"$bans" | tr -d '[]' | awk '{print $1}' \
            | sort | uniq -c | sort -rn | awk '{printf "  %-14s %5d\n", $2, $1}'
        printf '\nMost banned addresses\n\n'
        awk '{print $NF}' <<<"$bans" | sort | uniq -c | sort -rn | head -10 \
            | awk '{printf "  %-16s %3d\n", $2, $1}'
    fi

    printf '\nCurrently banned\n\n'
    for jail in $(fail2ban-client status | sed -n 's/.*Jail list:\s*//p' | tr ',' ' '); do
        printf '  %-14s %5s\n' "$jail" \
            "$(fail2ban-client status "$jail" | sed -n 's/.*Currently banned:\s*//p')"
    done

    restarts=$(journalctl -q -t fail2ban-watchdog --since '-1 day' -o short-iso 2>/dev/null || true)
    printf '\nWatchdog restarts\n\n%s\n' "${restarts:-  none}"
} | sendmail -t
