# ZOVIK checkout security rollout

## Current safety state
- This branch is not the production Worker.
- No production migration or Edge Function deployment is performed by this document.
- Do not apply the final RPC lockdown before the Edge Function and Worker frontend are both live.

## Required rollout order
1. Apply the single first-stage migration in `supabase/migrations/20261215193000_zovik_checkout_rate_limits.sql`.
   - It creates the private rate-limit table and service-role-only rate-limit RPC.
   - It deliberately does NOT revoke public access to the existing checkout/review RPCs.
2. Deploy `supabase/functions/zovik-checkout/index.ts` as function `zovik-checkout` with JWT verification disabled, as configured in `supabase/config.toml`.
   - Confirm the project runtime has `SUPABASE_SERVICE_ROLE_KEY`; never paste it into source control or chat.
3. Deploy the branch's `index.html` to the existing Cloudflare Worker.
4. Smoke-test from the Worker origin:
   - OPTIONS preflight returns 204 and the exact allowed origin.
   - Invalid JSON and invalid action are rejected.
   - A checkout with invalid product/size/stock is rejected by the database RPC.
   - Review is rejected unless the order is delivered and phone matches.
   - A valid test order/review must be performed only in a separate staging project with disposable test data.
5. Only after all checks pass, run `supabase/manual/lockdown-public-checkout-rpcs.sql`.
6. Re-run the Supabase Security Advisor and confirm the two public SECURITY DEFINER RPC warnings disappear.

## Rollback
- If the Edge Function or Worker frontend fails before step 5, restore the previous Worker version; the original public RPC permissions remain available.
- If failure occurs after step 5, restore the old Worker only after re-granting the original RPC permissions under supervised maintenance. Do not leave the old frontend calling RPCs that have been revoked.

## Known operational limits
- CORS origin checks are not authentication and do not stop non-browser clients.
- Rate limits are coarse abuse controls, not bot-proofing. Add a managed challenge (for example, Turnstile) before broad promotion if abuse appears.
- Rate-limit rows need periodic cleanup/retention monitoring.
- The current IP fallback uses a phone-derived value if the trusted Cloudflare connecting-IP header is absent; in that case the IP and phone buckets are not independent.
