#!/usr/bin/env bash
set -euo pipefail

date +"%Y-%m-%d %H:%M:%S"
cd /opt/letsencrypt.sh
# nginx is reloaded by the hook's deploy_cert only when a certificate actually changes
./dehydrated --accept-terms -c -k hooks/lexicon/hook.sh
./dehydrated -gc
