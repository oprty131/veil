# Veil media Worker

Cloudflare Worker for `media.peeky.cc`. It validates a short-lived HMAC signature,
serves Telegram-gateway and Backblaze B2 objects, and caches complete images,
voice notes, documents and videos at the edge.

`MEDIA_CACHE_MAX_BYTES` controls the largest object stored in Cloudflare's cache
(default `536870912`, i.e. 512 MB). Full responses are stored after the first
view; a range request warms the full object in the background so later seeks,
replays and other viewers in the same colo never touch the VPS.

## Bindings

Set these as Worker secrets:

- `B2_KEY_ID`
- `B2_APPLICATION_KEY`
- `MEDIA_SIGNING_SECRET` (same value as the API)

Non-secret vars (`B2_ENDPOINT`, `B2_REGION`, `B2_BUCKET`, `B2_PREFIX`) are in
`wrangler.toml`.

## URL format

`/m/<attachment-uuid>?k=<storage-key>&t=<mime>&n=<filename>&e=<unix-expiry>&s=<base64url-hmac>`

The HMAC payload is `JSON.stringify([id, key, mime, filename, expiry])`.

## Deploy

```sh
npm install
npx wrangler deploy
```

The route requires a proxied DNS record for `media.peeky.cc` in the `peeky.cc` zone.
