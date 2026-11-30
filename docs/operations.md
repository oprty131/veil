# Veil operations

## Topology

| Piece | Where | Notes |
| --- | --- | --- |
| API (`api.peeky.cc`) | Oracle (primary) | Named Cloudflare Tunnel; two local workers behind the edge router |
| Telegram media gateway | Oracle | Port 8787 |
| Edge router | Oracle | Port 8790: `/v1/*`, `/healthz`, `/readyz`, `/downloads/*` round-robin over workers 8080/8082; everything else → gateway 8787 |
| Postgres / Valkey | remote managed | shared by both API hosts |
| Media | Telegram only | no media, cache or backups on Oracle disk |
| Downloads site / release files | Cloudflare Workers (`veil-site`, `veil-media`) | `veil.peeky.cc`, `dl.peeky.cc` (same worker, `/downloads/*` proxied to the API), `media.peeky.cc` |
| Social link resolver | Oracle (cobalt) | resolver/streamer only, no storage |

## Primary / standby

`scripts/ops/heartbeat.sh` runs on instabox every minute and touches
`/dev/shm/veil-heartbeat` on Oracle **only if the local `/readyz` is healthy**.
`scripts/ops/failover.sh` runs on Oracle every 30s and starts the standby tunnel
only when that heartbeat is older than 150s. Result: instabox serves whenever it
is healthy; Oracle takes over within ~3 minutes of a real outage.

`x-veil-node` on every response tells you which host answered:

```
curl -sD - -o /dev/null https://api.peeky.cc/healthz | grep x-veil-node
```

## Services

Oracle (systemd): `veil-api@8080`, `veil-api@8082`, `veil-telegram`,
`veil-edge-router`, `veil-edge-tunnel`. The repo lives in `/home/opc/Veil`;
the runtime copy is `/opt/veil-api` (systemd cannot read env files under
`/home` with SELinux enforcing). Port 8081 is taken by an unrelated service,
so the second worker uses 8082.

The API runs the esbuild bundle (`dist/index.js`), not `tsx`: ~110 MB RSS and
~1 s startup. `systemctl --user restart veil-api` rebuilds it first.

## Deploying

1. `npm run typecheck && npm test`
2. `npm --workspace @veil/api run build`
3. `npm --workspace @veil/api run build`
4. Deploy to `/opt/veil-api` (copy `apps/api/dist` and restart the workers):
   ```
   sudo cp apps/api/dist/index.js /opt/veil-api/apps/api/dist/index.js
   sudo rm -rf /opt/veil-api/apps/api/dist/migrations
   sudo cp -r apps/api/dist/migrations /opt/veil-api/apps/api/dist/
   sudo systemctl restart veil-api@8080 veil-api@8082
   ```
5. Apps: bump versions, run the release workflows, publish hashes.

## Storage rules

- No user data on Oracle disk: media spool is `/dev/shm/veil-media` (tmpfs).
- No backups on Oracle; user media lives in Telegram.
- Release artifacts (APK/IPA/DMG/EXE) sit in `/opt/veil-api/apps/api/data/media/downloads`
  (public files, not user data) and are served with immutable caching.
- Logs are journald-only.
