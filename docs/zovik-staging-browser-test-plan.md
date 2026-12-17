# ZOVIK Staging Worker: current safe test plan

## Confirmed Staging environment

- Git branch: `staging/zovik-checkout`
- Cloudflare Worker: `muddy-haze-5ca6zovik-staging`
- Staging URL: `https://muddy-haze-5ca6zovik-staging.zovikbd.workers.dev/`
- Staging Supabase project: `wrzkiszshrvitrmpruwj`
- Staging Edge Function: `zovik-checkout` (observed active, version 5)
- Edge Function CORS allowlist: the exact Staging Worker origin above. Production origins are intentionally excluded.
- The Worker proxies the current Staging branch from GitHub Raw and accepts only GET/HEAD requests.

## Production safety boundary

Do not merge this branch, deploy the Production Worker, change the Production Supabase project, create real orders, submit real reviews, or alter Production stock. All tests in this plan are Staging-only. Never paste or expose a service-role key.

## Current read-only database snapshot

Last checked against Staging project `wrzkiszshrvitrmpruwj`:

- Products: 5; each has demo stock 5 and reserved stock 0.
- Orders: 0; order items: 0.
- Customer reviews: 0.
- Admin allowlist rows: 1.
- Expenses: 0; delivery shipments: 0.
- Product image_url fields are empty. The frontend has five Staging Storage URL mappings, but the image objects still need to be uploaded to the Staging bucket before real product photos can display.
- All inspected public tables have RLS enabled.
- Checkout, review, and rate-limit RPC functions are executable by service_role only; they are SECURITY DEFINER with an empty search_path and schema-qualified table/function references.
- Supabase Security Advisor currently reports Leaked Password Protection disabled. This remains a Staging Auth dashboard setting to review; Production must not be changed.

This is a snapshot, not a guarantee of current state. Recheck before any test that could affect data.

## Safe HTTP/API checks (Staging only)

Only use deliberately invalid requests that cannot create an order or review. Do not send a valid checkout or review payload.

| Check | Request | Expected result | Data effect |
|---|---|---|---|
| CORS preflight | OPTIONS with exact Staging Origin | 204; exact Staging allow-origin | None |
| Wrong origin | OPTIONS or POST with an unlisted Origin | 403; no permissive CORS header | None |
| Wrong method | GET to the Edge Function with Staging Origin | 405 | None |
| Invalid JSON | POST body `{` with Staging Origin | 400 | None |
| Invalid action | POST valid JSON with unsupported action and otherwise valid phone | 400 | None |
| Invalid phone | POST checkout with malformed phone | 400 | None |
| Missing checkout fields | POST checkout with required fields omitted | 400 | None |
| Oversized payload | POST body above 16 KiB | 413 | None |

The function's Origin check is a browser CORS control, not proof of caller identity; a non-browser client can forge an Origin header. Do not treat CORS alone as bot or fraud protection.

## Browser checks

Open only the Staging URL, preferably with `?zovik_test=1` for the visible Safe Test Mode banner.

- Confirm the catalog loads from the Staging Supabase host only.
- Confirm cart and checkout render.
- Check required-field and malformed-phone validation only; do not submit a valid order.
- Confirm review form visibility; do not submit a review.
- Confirm Admin sign-in and authorized Admin view without changing orders, stock, reviews, expenses, or shipments.
- Inspect Network requests: no Production Supabase project or Production Worker requests should be made by Staging.
- Check mobile layout, navigation labels, footer/legal links, keyboard access, and visible focus.
- Confirm the Safe Test Mode flag is effective only on the dedicated Staging hostname.

## Remaining blockers / unverified checks

- Live browser interaction and mobile verification have not been independently confirmed in this run.
- Safe HTTP/API smoke tests have not been executed yet.
- The five actual WebP image objects are not present in the Staging bucket; upload them to Staging only when the assets are available.
- Staging Auth Leaked Password Protection remains disabled according to the Security Advisor; enable it in Staging Auth settings after reviewing the setting. Do not change Production.
- Checkout fraud resistance beyond input validation and rate limiting needs a separate review. Do not assume an Origin header is authentication.
- Pathao Pay and courier integration remain pending and must not be represented as active until credentials, merchant approval, and end-to-end tests are complete.

## Test data safety

Do not create a valid checkout, submit a review, alter product stock, confirm/cancel orders, or add expenses/shipments as part of smoke testing. If a controlled end-to-end test is later required, first agree on a dedicated Staging-only test procedure and verify its cleanup/rollback behavior.
