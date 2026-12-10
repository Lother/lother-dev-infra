#!/usr/bin/env bash
# Restart fail2ban when its journal reader has silently stalled:
# sshd keeps logging attack attempts but fail2ban has not reported a single
# "Found" for the sshd jail over the same window.

set -euo pipefail

WINDOW=${WINDOW:-15min}         # look-back window
MIN_ATTEMPTS=${MIN_ATTEMPTS:-5} # attempts in the journal before we expect a "Found"
F2B_LOG=${F2B_LOG:-/var/log/fail2ban.log}
MAIL_TO=${MAIL_TO:-}            # set in /etc/conf.d/fail2ban-alerts

systemctl is-active --quiet fail2ban || exit 0

attempts=$(journalctl -q --since "-${WINDOW}" -o cat \
    _COMM=sshd-session + _COMM=sshd 2>/dev/null \
    | grep -cE 'Failed password|Invalid user|\[preauth\]' || true)

# fail2ban.log lines start with "YYYY-MM-DD HH:MM:SS,mmm", so a string compare works
cutoff=$(date -d "-${WINDOW}" '+%F %T')
found=$(awk -v t="$cutoff" 'substr($0,1,19) >= t && /\[sshd\] Found /' "$F2B_LOG" | wc -l)

if (( attempts >= MIN_ATTEMPTS && found == 0 )); then
    msg="sshd logged ${attempts} attempts in ${WINDOW} but fail2ban found none; restarting fail2ban"
    logger -t fail2ban-watchdog -p daemon.warning "$msg"
    systemctl restart fail2ban

    if [[ -n $MAIL_TO ]] && command -v sendmail >/dev/null; then
        {
            printf 'To: %s\nSubject: [%s] fail2ban restarted by watchdog\n\n' "$MAIL_TO" "$(hostname)"
            printf '%s\n\nLast fail2ban.log lines before the restart:\n\n' "$msg"
            tail -n 20 "$F2B_LOG"
        } | sendmail -t || logger -t fail2ban-watchdog -p daemon.err "failed to send alert mail"
    fi
fi
