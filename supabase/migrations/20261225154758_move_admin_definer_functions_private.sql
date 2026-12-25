create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated, service_role;

alter function public.is_zovik_admin() set schema private;
alter function public.admin_save_zovik_coupon(text,text,numeric,numeric,numeric,timestamptz,timestamptz,integer,integer,boolean) set schema private;
alter function public.admin_update_return_request(uuid,text,text) set schema private;

revoke all on function private.is_zovik_admin() from public, anon;
revoke all on function private.admin_save_zovik_coupon(text,text,numeric,numeric,numeric,timestamptz,timestamptz,integer,integer,boolean) from public, anon;
revoke all on function private.admin_update_return_request(uuid,text,text) from public, anon;

grant execute on function private.is_zovik_admin() to authenticated, service_role;
grant execute on function private.admin_save_zovik_coupon(text,text,numeric,numeric,numeric,timestamptz,timestamptz,integer,integer,boolean) to authenticated, service_role;
grant execute on function private.admin_update_return_request(uuid,text,text) to authenticated, service_role;

create function public.admin_save_zovik_coupon(
 p_code text,
 p_discount_type text,
 p_discount_value numeric,
 p_minimum_subtotal numeric,
 p_maximum_discount numeric,
 p_starts_at timestamptz,
 p_ends_at timestamptz,
 p_usage_limit integer,
 p_per_phone_limit integer,
 p_active boolean
)
returns uuid
language sql
security invoker
set search_path to ''
as $function$
 select private.admin_save_zovik_coupon($1,$2,$3,$4,$5,$6,$7,$8,$9,$10);
$function$;

create function public.admin_update_return_request(
 p_request_id uuid,
 p_status text,
 p_admin_notes text default null
)
returns boolean
language sql
security invoker
set search_path to ''
as $function$
 select private.admin_update_return_request($1,$2,$3);
$function$;

revoke all on function public.admin_save_zovik_coupon(text,text,numeric,numeric,numeric,timestamptz,timestamptz,integer,integer,boolean) from public, anon;
revoke all on function public.admin_update_return_request(uuid,text,text) from public, anon;
grant execute on function public.admin_save_zovik_coupon(text,text,numeric,numeric,numeric,timestamptz,timestamptz,integer,integer,boolean) to authenticated, service_role;
grant execute on function public.admin_update_return_request(uuid,text,text) to authenticated, service_role;
