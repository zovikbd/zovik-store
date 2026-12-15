-- ZOVIK checkout/review request throttling. Apply only after reviewing in a non-production project.
create table if not exists public.zovik_request_limits (
  rate_limit_key text primary key,
  window_started_at timestamptz not null,
  request_count integer not null check (request_count >= 0)
);
alter table public.zovik_request_limits enable row level security;
revoke all on table public.zovik_request_limits from public, anon, authenticated;
grant all on table public.zovik_request_limits to service_role;

create or replace function public.consume_zovik_rate_limit(
  p_ip_hash text,
  p_phone_hash text,
  p_action text
) returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ip_count integer;
  v_phone_count integer;
begin
  if p_action not in ('checkout','review')
     or p_ip_hash is null or length(p_ip_hash) <> 64
     or p_phone_hash is null or length(p_phone_hash) <> 64 then
    raise exception 'Invalid rate limit key';
  end if;

  insert into public.zovik_request_limits(rate_limit_key,window_started_at,request_count)
  values (p_action || ':ip:' || p_ip_hash, clock_timestamp(), 1)
  on conflict (rate_limit_key) do update
    set window_started_at = case
          when public.zovik_request_limits.window_started_at <= clock_timestamp() - interval '10 minutes'
          then clock_timestamp() else public.zovik_request_limits.window_started_at end,
        request_count = case
          when public.zovik_request_limits.window_started_at <= clock_timestamp() - interval '10 minutes'
          then 1 else public.zovik_request_limits.request_count + 1 end
  returning request_count into v_ip_count;

  insert into public.zovik_request_limits(rate_limit_key,window_started_at,request_count)
  values (p_action || ':phone:' || p_phone_hash, clock_timestamp(), 1)
  on conflict (rate_limit_key) do update
    set window_started_at = case
          when public.zovik_request_limits.window_started_at <= clock_timestamp() - interval '10 minutes'
          then clock_timestamp() else public.zovik_request_limits.window_started_at end,
        request_count = case
          when public.zovik_request_limits.window_started_at <= clock_timestamp() - interval '10 minutes'
          then 1 else public.zovik_request_limits.request_count + 1 end
  returning request_count into v_phone_count;

  return v_ip_count <= 20 and v_phone_count <= 3;
end;
$$;

revoke all on function public.consume_zovik_rate_limit(text,text,text) from public, anon, authenticated;
grant execute on function public.consume_zovik_rate_limit(text,text,text) to service_role;

-- These SECURITY DEFINER RPCs must not remain directly callable by public clients.
-- Checkout and review requests now enter through the rate-limited Edge Function only.
revoke all on function public.place_cart_order(text,text,text,jsonb,text) from public, anon, authenticated;
revoke all on function public.submit_customer_review(uuid,text,integer,text) from public, anon, authenticated;

-- The Edge Function uses the service role for server-side RPC calls.
grant execute on function public.place_cart_order(text,text,text,jsonb,text) to service_role;
grant execute on function public.submit_customer_review(uuid,text,integer,text) to service_role;
