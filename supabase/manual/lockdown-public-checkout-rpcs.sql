-- FINAL CUTOVER STEP ONLY.
-- Run this only after:
-- 1) zovik-checkout Edge Function is deployed and smoke-tested,
-- 2) the Worker frontend that calls db.functions.invoke("zovik-checkout") is live,
-- 3) checkout and review tests pass.
-- This immediately disables direct public RPC access. The Edge Function's service role retains access.

begin;

revoke all on function public.place_cart_order(text,text,text,jsonb,text) from public, anon, authenticated;
revoke all on function public.submit_customer_review(uuid,text,integer,text) from public, anon, authenticated;

grant execute on function public.place_cart_order(text,text,text,jsonb,text) to service_role;
grant execute on function public.submit_customer_review(uuid,text,integer,text) to service_role;

commit;
