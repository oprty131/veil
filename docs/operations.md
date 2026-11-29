# Veil operations

## Topology

| Piece | Where | Notes |
| --- | --- | --- |
| API (`api.peeky.cc`) | instabox sandbox (primary), Oracle (standby) | Same named Cloudflare Tunnel; both connect with the same token |
| Telegram media gateway | same host as the API | Port 8787 on Oracle, 8789 on instabox |
| Edge router | same host as the API | Port 8790: `/v1/*`, `/healthz`, `/readyz`, `/downloads/*` → API; everything else → gateway |
| Postgres / Valkey | remote managed | shared by both API hosts |
| Media | Telegram only | no media, cache or backups on Oracle disk |
| Downloads site / media redirects | Cloudflare Workers | `veil.peeky.cc`, `dl.peeky.cc`, `media.peeky.cc` |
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

instabox (systemd --user): `veil-api`, `veil-telegram`, `veil-edge`,
`veil-edge-router`, `veil-heartbeat.timer`.

Oracle (systemd): `veil-api`, `veil-telegram` (existing), `veil-edge-router`,
`veil-edge-tunnel`, `veil-failover.timer`.

The API runs the esbuild bundle (`dist/index.js`), not `tsx`: ~110 MB RSS and
~1 s startup. `systemctl --user restart veil-api` rebuilds it first.

## Deploying

1. `npm run typecheck && npm test`
2. `npm --workspace @veil/api run build`
3. instabox: `systemctl --user restart veil-api` (rebuilds on start)
4. Oracle standby: copy `apps/api/dist/index.js` to
   `/opt/veil-api/apps/api/dist/index.js` and `systemctl restart veil-api`
5. Apps: bump versions, run the release workflows, publish hashes.

## Storage rules

- No user data on Oracle disk: media spool is `/dev/shm/veil-media` (tmpfs).
- No backups on Oracle; media lives in Telegram, downloads in Cloudflare assets.
- Logs are journald-only.
