# ZOVIK staging Worker: CORS and API test plan

## Proposed Worker address
- Worker name: `zovik-staging`
- Expected `workers.dev` origin: `https://zovik-staging.zovikbd.workers.dev`
- This hostname is a proposal only. It is not reserved or deployed until Cloudflare creates the separate Worker and confirms the assigned URL.
- Never attach this staging origin to the existing Production Worker.

## CORS configuration
The staging Edge Function allowlist includes the proposed staging origin and retains the two existing Production origins. The staging Edge Function must be deployed only to Supabase project `wrzkiszshrvitrmpruwj`; do not deploy this source to the Production Supabase project.

Expected behavior after deployment:
1. `OPTIONS` from the exact staging origin: HTTP 204, `Access-Control-Allow-Origin` exactly equals the staging origin.
2. Request from an unlisted origin: HTTP 403 and no permissive CORS header.
3. `POST` from the staging origin: continue to JSON/action validation.

## Safe HTTP/API checks (staging only)
Run only after the separate Worker and staging Edge Function are deployed and the staging function's server-side environment variables are verified in Supabase. Never expose or paste the service-role key.

| Check | Request | Expected result | Data effect |
|---|---|---|---|
| Preflight | OPTIONS, staging Origin | 204 and exact allow-origin | None |
| Wrong origin | OPTIONS or POST, unlisted Origin | 403 | None |
| Wrong method | GET, staging Origin | 405 | None |
| Invalid JSON | POST body `{` | 400 | None |
| Invalid action | POST valid JSON with unsupported action | 400 | None |
| Invalid phone | POST with malformed phone | 400 | None |
| Missing checkout fields | POST checkout with required fields omitted | 400 | None |
| Oversized payload | POST body above 16 KiB | 413 | None |

Do not submit a valid checkout payload in this smoke-test pass. A valid request can create an order and affect stock. No production orders, review submissions, stock changes, or production SQL changes are permitted.

## Browser checks after HTTP checks pass
- Open only the staging Worker URL.
- Confirm the staging catalog loads from the staging Supabase project.
- Confirm the cart and checkout form render.
- Validate required-field and invalid-phone messages without submitting a valid order.
- Confirm review form is visible but do not submit a review.
- Verify browser Network requests target only the staging Supabase host and the staging Edge Function.
- Confirm the Production Worker and Production Supabase project remain untouched.

## Current blockers
- The Worker hostname is not yet created/reserved by Cloudflare.
- Cloudflare deployment and browser tests are intentionally pending because metered browser automation has not been approved.
- The Edge Function must be redeployed to staging after the CORS allowlist change.
- Verify staging Edge Function secrets are configured in the Supabase dashboard before HTTP integration tests.
