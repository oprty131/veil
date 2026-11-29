#!/usr/bin/env bash
# Tells the Oracle standby that instabox is alive. Written to tmpfs there, so
# no data ever lands on Oracle's disk.
# Only claim to be alive when the local API can actually serve requests.
if ! curl -fsS -m 4 http://127.0.0.1:8080/readyz >/dev/null 2>&1; then
  exit 0
fi
ssh -o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=no \
  -i /data/home/.ssh/veil_oracle_ed25519 opc@79.76.99.240 \
  'touch /dev/shm/veil-heartbeat' >/dev/null 2>&1
