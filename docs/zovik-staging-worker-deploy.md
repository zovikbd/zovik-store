# ZOVIK Staging Worker

Confirmed Worker URL: https://muddy-haze-5ca6zovik-staging.zovikbd.workers.dev/

Worker name: `muddy-haze-5ca6zovik-staging`

## Deploy

In Cloudflare Dashboard, open the dedicated staging Worker, choose **Edit code**, replace the Hello World source with `cloudflare/zovik-staging-worker.js`, then Save and Deploy.

This Worker serves the `staging/zovik-checkout` branch from the public GitHub raw-content host. It is staging-only, permits only GET/HEAD, adds no-index headers, and rewrites the production canonical URL to the staging origin. It does not write to Supabase.

## Safe checks

1. Open the staging URL. The ZOVIK page should load from the staging branch.
2. Confirm browser network requests use `https://wrzkiszshrvitrmpruwj.supabase.co`.
3. Checkout and review API calls should target the staging project's `/functions/v1/zovik-checkout`.
4. Do not submit a valid checkout or review payload. Only test OPTIONS and invalid/malformed requests that fail validation before any RPC is called.
5. Confirm no orders, order_items, reviews, stock, or rate-limit rows were created.

## Current limitations

- Cloudflare Worker code deployment must be completed in the Dashboard; no Cloudflare deployment connector is available in this session.
- Browser end-to-end testing remains pending until this Worker source is deployed.
- Product image URLs in the staging frontend still reference the existing public production Storage images (read-only).
- Never merge this branch to `main` or change the Production Worker as part of staging validation.
