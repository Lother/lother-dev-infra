#!/usr/bin/env bash
# dehydrated hook: answer DNS-01 challenges through lexicon (Cloudflare)
# and reload nginx after a new certificate is issued.
#
# Credentials, first match wins:
#   1. lexicon.env next to this script (chmod 600) with
#      LEXICON_CLOUDFLARE_AUTH_TOKEN=<API token with Zone:Zone:Read + Zone:DNS:Edit>
#   2. CF_EMAIL / CF_KEY (Global API Key) exported by the dehydrated config

set -euo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROVIDER=cloudflare
TTL=120
WAIT_TIMEOUT=180

load_credentials() {
    if [[ -f ${HOOK_DIR}/lexicon.env ]]; then
        # A leftover username makes lexicon send the token as a Global API Key (HTTP 400)
        unset LEXICON_CLOUDFLARE_AUTH_USERNAME
        # Export everything in the file so lexicon sees e.g. LEXICON_CLOUDFLARE_ZONE_ID too
        set -a
        # shellcheck source=/dev/null
        source <(sed 's/\r$//' "${HOOK_DIR}/lexicon.env")
        set +a
    fi
    if [[ -z ${LEXICON_CLOUDFLARE_AUTH_TOKEN:-} && -n ${CF_KEY:-} ]]; then
        LEXICON_CLOUDFLARE_AUTH_USERNAME=${CF_EMAIL:?CF_EMAIL is required with CF_KEY}
        LEXICON_CLOUDFLARE_AUTH_TOKEN=$CF_KEY
    fi
    : "${LEXICON_CLOUDFLARE_AUTH_TOKEN:?no Cloudflare credentials (lexicon.env or CF_EMAIL/CF_KEY)}"
    export LEXICON_CLOUDFLARE_AUTH_TOKEN
    if [[ -n ${LEXICON_CLOUDFLARE_AUTH_USERNAME:-} ]]; then
        export LEXICON_CLOUDFLARE_AUTH_USERNAME
    fi
}

# Walk up the labels until we hit a name that has its own NS records
zone_of() {
    local d=$1
    while [[ $d == *.* ]]; do
        if [[ -n $(dig +short NS "$d") ]]; then
            echo "$d"
            return
        fi
        d=${d#*.}
    done
    echo "$1"
}

# Poll the zone's authoritative server until the TXT value is visible
wait_for_txt() {
    local name=$1 value=$2 zone=$3 ns deadline
    ns=$(dig +short NS "$zone" | head -n1)
    deadline=$((SECONDS + WAIT_TIMEOUT))
    until dig +short TXT "$name" @"$ns" | tr -d '"' | grep -qxF -- "$value"; do
        if (( SECONDS >= deadline )); then
            echo " ! timed out waiting for ${name} on ${ns}" >&2
            return 1
        fi
        sleep 5
    done
    echo " + ${name} visible on ${ns}"
}

# Arguments come in (domain, token_filename, token_value) triples;
# more than one triple when HOOK_CHAIN=yes
deploy_challenge() {
    local -a names=() values=() zones=()
    local domain token zone name i
    load_credentials
    while (( $# >= 3 )); do
        domain=$1 token=$3
        shift 3
        zone=$(zone_of "$domain")
        name="_acme-challenge.${domain}"
        echo " + lexicon: create TXT ${name}"
        lexicon "$PROVIDER" create "$zone" TXT --name "$name" --content "$token" --ttl "$TTL"
        names+=("$name") values+=("$token") zones+=("$zone")
    done
    for i in "${!names[@]}"; do
        wait_for_txt "${names[$i]}" "${values[$i]}" "${zones[$i]}"
    done
}

clean_challenge() {
    local domain token zone name
    load_credentials
    while (( $# >= 3 )); do
        domain=$1 token=$3
        shift 3
        zone=$(zone_of "$domain")
        name="_acme-challenge.${domain}"
        echo " + lexicon: delete TXT ${name}"
        lexicon "$PROVIDER" delete "$zone" TXT --name "$name" --content "$token" \
            || echo " ! failed to delete ${name}, remove it by hand" >&2
    done
}

deploy_cert() {
    echo " + reloading nginx for ${1}"
    docker exec nginx nginx -s reload
}

handler=${1:-}
(( $# > 0 )) && shift
case $handler in
    deploy_challenge | clean_challenge | deploy_cert)
        "$handler" "$@"
        ;;
    *)
        # dehydrated requires unknown hooks to exit cleanly
        exit 0
        ;;
esac
