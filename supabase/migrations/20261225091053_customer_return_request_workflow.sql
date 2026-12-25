CREATE TABLE IF NOT EXISTS public.return_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL UNIQUE REFERENCES public.orders(id) ON DELETE RESTRICT,
  customer_phone text NOT NULL,
  reason text NOT NULL CHECK (reason IN ('size_exchange','wrong_item','defective_item','other')),
  details text NOT NULL DEFAULT '' CHECK (char_length(details) <= 1000),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','approved','rejected','received','refunded','closed')),
  admin_notes text CHECK (admin_notes IS NULL OR char_length(admin_notes) <= 1000),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  reviewed_at timestamptz,
  reviewed_by uuid REFERENCES auth.users(id) ON DELETE SET NULL
);

ALTER TABLE public.return_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.return_requests FROM anon, authenticated;
GRANT SELECT ON TABLE public.return_requests TO authenticated;

DROP POLICY IF EXISTS "Admins read return requests" ON public.return_requests;
CREATE POLICY "Admins read return requests"
ON public.return_requests FOR SELECT TO authenticated
USING (
  EXISTS (SELECT 1 FROM public.admin_users a WHERE a.user_id = (SELECT auth.uid()))
);

CREATE INDEX IF NOT EXISTS idx_return_requests_status_created_at
  ON public.return_requests(status, created_at DESC);

CREATE OR REPLACE FUNCTION public.consume_zovik_rate_limit(
  p_ip_hash text,
  p_phone_hash text,
  p_action text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
  v_ip_count integer;
  v_phone_count integer;
begin
  if p_action not in ('checkout','review','return')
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
$function$;

CREATE OR REPLACE FUNCTION public.submit_customer_return_request(
  p_order_id uuid,p_phone text,p_reason text,p_details text DEFAULT ''
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare v_order public.orders%rowtype; v_phone_digits text; v_request_id uuid;
begin
  if p_order_id is null or p_phone is null or char_length(btrim(p_phone)) > 24
     or p_phone !~ '^[+0-9().[:space:]-]+$'
     or p_reason is null or p_reason not in ('size_exchange','wrong_item','defective_item','other')
     or coalesce(char_length(p_details),0) > 1000
     or coalesce(p_details,'') ~ '[[:cntrl:]]' then
    raise exception 'Return request details are invalid';
  end if;
  v_phone_digits := regexp_replace(p_phone,'[^0-9]','','g');
  if char_length(v_phone_digits) not between 10 and 15 then raise exception 'Customer phone number is invalid'; end if;
  select * into v_order from public.orders o where o.id = p_order_id for share;
  if not found then raise exception 'Order not found'; end if;
  if v_order.status <> 'delivered' then raise exception 'Return requests are available after delivery'; end if;
  if regexp_replace(v_order.phone,'[^0-9]','','g') <> v_phone_digits then raise exception 'Order phone verification failed'; end if;
  insert into public.return_requests(order_id,customer_phone,reason,details)
  values (p_order_id,btrim(p_phone),p_reason,btrim(coalesce(p_details,'')))
  returning id into v_request_id;
  return jsonb_build_object('success',true,'request_id',v_request_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_update_return_request(
  p_request_id uuid,p_status text,p_admin_notes text DEFAULT NULL
)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare v_old_status text;
begin
  if auth.uid() is null or not exists (select 1 from public.admin_users a where a.user_id = auth.uid()) then
    raise exception 'admin access required' using errcode='42501';
  end if;
  if p_status not in ('pending','approved','rejected','received','refunded','closed')
     or (p_admin_notes is not null and (char_length(p_admin_notes) > 1000 or p_admin_notes ~ '[[:cntrl:]]')) then
    raise exception 'invalid return request update';
  end if;
  select r.status into v_old_status from public.return_requests r where r.id = p_request_id for update;
  if not found then return false; end if;
  if p_status <> v_old_status and not (
    (v_old_status = 'pending' and p_status in ('approved','rejected','closed')) or
    (v_old_status = 'approved' and p_status in ('received','refunded','closed')) or
    (v_old_status = 'received' and p_status in ('refunded','closed')) or
    (v_old_status = 'rejected' and p_status = 'closed') or
    (v_old_status = 'refunded' and p_status = 'closed')
  ) then raise exception 'invalid return request status transition'; end if;
  update public.return_requests
  set status = p_status, admin_notes = nullif(btrim(p_admin_notes),''),
      updated_at = now(),
      reviewed_at = case when p_status <> 'pending' then now() else reviewed_at end,
      reviewed_by = auth.uid()
  where id = p_request_id;
  return found;
end;
$function$;

REVOKE EXECUTE ON FUNCTION public.submit_customer_return_request(uuid,text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.submit_customer_return_request(uuid,text,text,text) TO service_role;
REVOKE EXECUTE ON FUNCTION public.admin_update_return_request(uuid,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_update_return_request(uuid,text,text) TO authenticated, service_role;
