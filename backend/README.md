# Rerun guest registration (inactive)

The MVP saves onboarding data and scripts on the device. The iOS app makes no registration requests. Script analysis uses the separate [analysis Worker](analysis/README.md). The standalone Worker is retained for reference with its public route and preview URLs disabled.

The Worker accepts an empty `POST /v1/users` with a random UUID v4 in the `Idempotency-Key` header. It inserts the ID and a UTC creation time into D1 and returns HTTP 204 for both new and repeated registrations.

The ID represents one local installation. Anyone can create a guest, and reinstalling can create a second record. Never treat this ID as proof of identity or use it to authorize access to scripts or purchases. There is no profile lookup endpoint.

## Development

Run these commands from this directory with Node 22.19 or newer.

```sh
npm ci
npm test
npx wrangler d1 migrations apply rerun --local
npm run dev
```

## Cloudflare

The Worker and D1 database are both named `rerun`. The Worker uses its DB binding. The app needs no Cloudflare credentials. On the development Mac, use the named Wrangler profile for remote commands.

```sh
npx wrangler deploy --dry-run --profile rerun
npx wrangler d1 migrations apply rerun --remote --profile rerun
npm run deploy -- --profile rerun
npx wrangler d1 execute rerun --remote --profile rerun --command 'SELECT count(*) FROM users'
```
