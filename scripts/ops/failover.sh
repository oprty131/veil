#!/usr/bin/env bash
# Runs on the Oracle standby every 30s. Oracle only serves api.peeky.cc while
# instabox is silent; the heartbeat lives in tmpfs, so nothing is written to
# Oracle's disk.
set -u
HB=/dev/shm/veil-heartbeat
FRESH=150
now=$(date +%s)
age=999999
[ -f "$HB" ] && age=$(( now - $(stat -c %Y "$HB") ))
if [ "$age" -lt "$FRESH" ]; then
  if systemctl is-active --quiet veil-edge-tunnel; then
    systemctl stop veil-edge-tunnel
    logger -t veil-failover "instabox alive (age ${age}s): standby tunnel stopped"
  fi
else
  if ! systemctl is-active --quiet veil-edge-tunnel; then
    systemctl start veil-edge-tunnel
    logger -t veil-failover "instabox silent (age ${age}s): standby tunnel started"
  fi
fi
