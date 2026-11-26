# Veil media Worker

Cloudflare Worker for `media.peeky.cc`. It validates a short-lived HMAC signature,
signs a private Backblaze B2 S3 `GET`, and caches complete objects at the edge.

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
