#!/usr/bin/env bash
# Tells the Oracle standby that instabox is alive. Written to tmpfs there, so
# no data ever lands on Oracle's disk.
# Only claim to be alive when at least one local API worker can serve.
alive=0
for port in 8080 8081; do
  if curl -fsS -m 3 "http://127.0.0.1:${port}/readyz" >/dev/null 2>&1; then
    alive=1
    break
  fi
done
[ "$alive" = "1" ] || exit 0
ssh -o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=no \
  -i /data/home/.ssh/veil_oracle_ed25519 opc@79.76.99.240 \
  'touch /dev/shm/veil-heartbeat' >/dev/null 2>&1
