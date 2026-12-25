# ZOVIK Staging Worker: current safe test plan

## Confirmed Staging environment

- Git branch: `staging/zovik-checkout`
- Cloudflare Worker: `muddy-haze-5ca6zovik-staging`
- Staging URL: `https://muddy-haze-5ca6zovik-staging.zovikbd.workers.dev/`
- Staging Supabase project: `wrzkiszshrvitrmpruwj`
- Staging Edge Function: `zovik-checkout` (observed active, version 6)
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
- All 5 active products have `image_url` values, but those URLs currently point to the Production public `products` bucket (read-only dependency). The dedicated Staging bucket `zovik-staging-products` is public and currently contains 0 objects. Do not claim Staging-hosted product images are ready until the five image objects are uploaded there and the product URLs are switched to the Staging bucket.
- All inspected public tables have RLS enabled.
- Checkout, review, and rate-limit RPC functions are executable by `service_role` only; they are `SECURITY DEFINER` with an empty `search_path` and schema-qualified table/function references.
- Pending checkout orders reserve stock transactionally. Admin confirmation converts the reservation into a stock deduction; cancellation releases an unconfirmed reservation or restores stock for a previously confirmed order. This logic was added in migration `20261225000200_reserve_stock_for_pending_orders`.
- The Staging Storage bucket has admin-only INSERT, SELECT, UPDATE and DELETE object policies. The SELECT policy supports authenticated admin object listing and safe upsert flows; public image delivery is still controlled by the bucket's public setting.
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

- Live browser interaction and mobile verification have not been independently confirmed in this run. Do not mark desktop/mobile QA as PASS from static inspection.
- Safe HTTP/API smoke tests have not been executed yet. Browser automation is currently blocked because the TinyFish wallet balance is negative; no top-up or paid action is authorized.
- The five actual WebP image objects are not present in the Staging bucket; the current database image URLs still depend on the Production public bucket. Upload/copy them to Staging only when the source image bytes are available and update the product URLs after verifying each object.
- Staging Auth Leaked Password Protection remains disabled according to the Security Advisor. This feature is not available on the current Free plan; do not upgrade or incur a charge without explicit approval. Do not change Production.
- Checkout fraud resistance beyond input validation and rate limiting needs a separate review. Do not assume an Origin header is authentication.
- Pathao Pay and courier integration remain pending and must not be represented as active until credentials, merchant approval, and end-to-end tests are complete.

## Test data safety

Do not create a valid checkout, submit a review, alter product stock, confirm/cancel orders, or add expenses/shipments as part of smoke testing. If a controlled end-to-end test is later required, first agree on a dedicated Staging-only test procedure and verify its cleanup/rollback behavior.


## Latest staging-only changes (2026-12-25)

- Stock reservation migration applied to the Staging database; current read-only snapshot: 5 active products, 0 orders, 0 reserved orders, 0 reserved units.
- Admin stock status text now distinguishes stock deducted from stock reserved for a pending order.
- Added migration `20261225085422_staging_admin_read_product_images`; the admin-only Storage SELECT policy is present in the Staging database and recorded in migration history.
- No valid checkout, review submission, real payment, production data write, or stock adjustment was performed during this work.


## Latest Staging-only manual payment verification changes (2026-12-25)

- Added orders.payment_reference, orders.payment_verified_at, and orders.payment_verified_by to record manual payment references and the admin who verified payment.
- Updated admin_set_order_payment to allow COD, bKash, Nagad, bank, and legacy mobile-finance methods; it requires a transaction reference before a digital payment can be marked paid.
- Updated the Admin order panel to select the payment method and record the transaction/reference ID. The reference is shown in the order record after saving.
- Checkout remains COD-only. No bKash/Nagad merchant number, gateway, automatic collection, or payment provider has been configured; do not represent online payment as enabled.
- Staging migration history records 20261225090828_manual_payment_reference_verification. The migration file in this branch uses the matching version prefix.
- Deployment run #52 for commit 33b8137a0baa9bc4166cd7b40adff3a6f307c681 completed successfully on the dedicated Staging Worker.
- The Staging database still has zero orders. No test order or payment was created. The new Admin UI and authenticated manual-verification flow still require browser verification.


## Latest Staging-only return/exchange workflow changes (2026-12-25)

- Added the return_requests table with admin-only read access; public users cannot read or directly write request records.
- Added a public request form that requires an order UUID and matching order phone number. Requests are accepted only after the order status is delivered; the customer policy asks them to contact ZOVIK within 3 days of receipt.
- Added rate-limited return-request submission through Staging Edge Function version 7 and admin-only status review with an explicit transition flow.
- Admin statuses: pending, approved, rejected, received, refunded, closed. A request marked refunded does not itself issue a payment; any payment refund must be separately verified and recorded by an admin.
- No valid order, return request, refund, or test payment was created. The Staging database currently has zero orders and zero return requests.
- Browser verification of the customer form and authenticated Admin review remains pending.


## Return-window enforcement update (2026-12-25)

- Added orders.delivered_at. The existing order-status trigger sets this timestamp automatically when an admin moves an order from shipped to delivered and rejects direct client edits to that timestamp.
- Customer return/exchange requests are now server-checked against delivered_at and rejected once more than 3 days have elapsed. The check is based on delivery status time, not order creation time.
- Staging migration history records 20261225091249_enforce_three_day_return_window. No order or return-request rows were created while applying this migration.


## Latest Staging-only work (2026-12-25, continued)

- Product image frame CSS was normalized with a final authoritative rule: all catalog image frames use a 4:5 ratio; images use `object-fit: contain`, centered positioning, and no transform/zoom. Earlier duplicate CSS declarations remain in the stylesheet but are overridden by this final rule. The original WebP assets were not edited; internal black padding in those source images may still be visible.
- Added conservative Bengali display descriptions for the five known product names. These are frontend fallbacks only when a database description is blank; they describe style, not unverified fabric, fit measurements, construction, or quality. No product rows, prices, stock, or cost prices were changed.
- Added and verified indexes for all four previously unindexed foreign keys: `coupon_redemptions.coupon_id`, `coupons.created_by`, `orders.payment_verified_by`, and `return_requests.reviewed_by`. A read-only catalog query now confirms every public-schema foreign key has a covering index.
- Split public review visibility from authenticated admin review visibility. Anonymous visitors can read approved reviews only; authenticated users can read approved reviews, and admin RLS still allows admins to read all reviews. Anonymous EXECUTE on the admin helper was revoked.
- Moved the three SECURITY DEFINER admin functions into the non-public `private` schema with empty search paths. Public coupon-save and return-update RPC names now use SECURITY INVOKER wrappers that delegate to the private functions. The internal admin allowlist checks remain in place. Supabase Security Advisor no longer reports the prior three authenticated SECURITY DEFINER warnings.
- Three matching migration files were added to this branch: `20261225154641_add_missing_fk_indexes.sql`, `20261225154714_restrict_admin_helper_anon_access.sql`, and `20261225154758_move_admin_definer_functions_private.sql`.
- Security Advisor still reports Leaked Password Protection disabled. The current Free plan does not include this setting; do not upgrade or incur a charge without explicit approval. The two RLS-enabled/no-policy INFO findings are for service-role-only internal tables (`coupon_redemptions` and `zovik_request_limits`); anon/authenticated have no table grants, so these tables intentionally remain inaccessible to client roles.
- Current read-only product snapshot: five products; all five database descriptions and cost prices remain NULL. Frontend fallback descriptions do not replace the need for verified product specifications or actual cost prices.
- No real orders, reviews, return requests, stock changes, coupon records, or payments were created. Production remains untouched.
- Live browser/mobile interaction and the safe HTTP/API smoke checks remain unverified. Browser automation was not run because the connected browser service balance is negative; no top-up or paid action is authorized. The public Staging page and Edge Function could not be opened through the read-only web viewer either. Do not mark visual QA or API smoke tests PASS until an actual test is completed.


## Latest Edge Function review (2026-12-25)

- Staging Edge Function `zovik-checkout` is ACTIVE at version 9. The service-role key is read only from Edge Function environment variables; the frontend source scan found no service-role key or secret token.
- Static review confirms the function restricts methods, validates JSON size and customer input, validates product UUID/size/quantity, and applies IP/phone/action rate limits before calling server-side RPCs. The allowed Origin list contains only the dedicated Staging Worker.
- Origin/CORS validation is not authentication; the function intentionally has `verify_jwt=false` because public customers are not signed in. Database RPCs still enforce order/review/return ownership and state checks. Do not treat the Origin allowlist as a substitute for those checks.
- The browser Safe Test Mode order handler validates the cart and returns before invoking the Edge Function, so it does not create a real order or change stock. No valid checkout or review payload was submitted during this review.
- Live HTTP requests (including OPTIONS/invalid POST cases) and visual browser tests remain pending; source inspection is not a substitute for those tests.


## Safe Test Mode catalogue copy correction (2026-12-25)

- Cleared the four hard-coded English mock descriptions in `SAFE_TEST_PRODUCTS` so the existing Bengali display-fallback descriptions are used in Staging Safe Test Mode as well as the normal catalogue.
- This is a frontend-only Staging branch change. It does not alter database product descriptions, names, prices, images, stock, or Production.
- Commit: `6360e85a7bcdf3ce95c9e9b9985abb21344d0ee3`.
- Browser confirmation of the rendered result remains pending.


## Independent Staging recheck (2026-12-25, latest)

- Staging Supabase project is `ACTIVE_HEALTHY`; Edge Function `zovik-checkout` is ACTIVE at version 9.
- Read-only database snapshot: products 5; orders, order items, coupons, coupon redemptions, reviews, return requests, business expenses, and delivery shipments are all 0. Each product still has stock 5 and reserved stock 0; cost_price remains NULL.
- The dedicated `zovik-staging-products` Storage bucket still contains 0 objects. All five product `image_url` values still point to the Production public `products` bucket. These are read-only image dependencies; no Production objects or rows were changed. Do not claim the image migration is complete.
- Both internal tables `coupon_redemptions` and `zovik_request_limits` have RLS enabled and no table privileges for anon or authenticated roles; the corresponding no-policy advisor INFO findings are expected for these service-role-only tables.
- A catalog query confirms all 14 public-schema foreign keys have covering indexes (0 unindexed).
- Static frontend audit: 0 duplicate HTML IDs; 13 in-page links and no missing anchor targets; 4 image elements and all have alt attributes; 2 external target-blank links both use noopener; no service-role/secret key in frontend source; Staging noindex metadata is present.
- Safe Test Mode source-path audit: checkout returns before Edge Function invocation; coupon validation, review submission, order tracking, and return requests stop before invoking the function; stock, expense, shipment, and product-write handlers return or remain disabled; Admin coupon writes are blocked; review moderation and sample order status changes are local-only simulations. Payment controls on the sample order are disabled.
- This is source/database verification only. No live browser interaction, mobile layout test, HTTP/API smoke request, valid checkout, review, or return request was executed. Keep those tests PENDING until a real non-destructive test is possible.
- Current Security Advisor: Leaked Password Protection warning remains (plan limitation); the two internal-table RLS INFO findings above remain. Performance Advisor reports unused indexes while the Staging dataset has no operational workload; do not remove indexes solely on that basis.


## Delivery copy clarification (2026-12-25)

- Updated the Staging delivery section to label delivery times as estimates without claiming they are courier-published figures.
- Clarified that a tracking update will be shared only when tracking information is available after courier handoff.
- No Pathao API credentials, booking, tracking records, or production settings were changed.
- Staging index commit: `e3ed22f7636e17f2ba1c3aec759222971661aa58`.
