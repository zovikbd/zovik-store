create or replace function public.get_customer_order_tracking(p_order_id uuid, p_phone text)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare v_order public.orders%rowtype; v_shipment public.delivery_shipments%rowtype; v_has_shipment boolean := false; v_phone_digits text;
begin
 if p_order_id is null or p_phone is null or char_length(btrim(p_phone)) > 24 or p_phone !~ '^[+0-9().[:space:]-]+$' then raise exception 'Order tracking details are invalid'; end if;
 v_phone_digits := regexp_replace(p_phone, '[^0-9]', '', 'g');
 if char_length(v_phone_digits) not between 10 and 15 then raise exception 'Customer phone number is invalid'; end if;
 select * into v_order from public.orders o where o.id=p_order_id and regexp_replace(o.phone,'[^0-9]','','g')=v_phone_digits;
 if not found then raise exception 'Order not found or phone verification failed'; end if;
 select * into v_shipment from public.delivery_shipments s where s.order_id=p_order_id order by s.updated_at desc nulls last,s.created_at desc limit 1;
 v_has_shipment := found;
 return jsonb_build_object('success',true,'order_status',v_order.status,'payment_status',v_order.payment_status,'created_at',v_order.created_at,'courier_name',case when v_has_shipment then v_shipment.courier_name else null end,'tracking_number',case when v_has_shipment then v_shipment.tracking_number else null end,'shipment_status',case when v_has_shipment then v_shipment.status else 'not_booked' end);
end;
$function$;
revoke all on function public.get_customer_order_tracking(uuid,text) from public,anon,authenticated;
grant execute on function public.get_customer_order_tracking(uuid,text) to service_role;
create or replace function public.consume_zovik_rate_limit(p_ip_hash text,p_phone_hash text,p_action text)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare v_ip_count integer; v_phone_count integer;
begin
 if p_action not in ('checkout','review','return','coupon','track') or p_ip_hash is null or length(p_ip_hash)<>64 or p_phone_hash is null or length(p_phone_hash)<>64 then raise exception 'Invalid rate limit key'; end if;
 insert into public.zovik_request_limits(rate_limit_key,window_started_at,request_count) values(p_action||':ip:'||p_ip_hash,clock_timestamp(),1)
 on conflict(rate_limit_key) do update set window_started_at=case when public.zovik_request_limits.window_started_at<=clock_timestamp()-interval '10 minutes' then clock_timestamp() else public.zovik_request_limits.window_started_at end,request_count=case when public.zovik_request_limits.window_started_at<=clock_timestamp()-interval '10 minutes' then 1 else public.zovik_request_limits.request_count+1 end returning request_count into v_ip_count;
 insert into public.zovik_request_limits(rate_limit_key,window_started_at,request_count) values(p_action||':phone:'||p_phone_hash,clock_timestamp(),1)
 on conflict(rate_limit_key) do update set window_started_at=case when public.zovik_request_limits.window_started_at<=clock_timestamp()-interval '10 minutes' then clock_timestamp() else public.zovik_request_limits.window_started_at end,request_count=case when public.zovik_request_limits.window_started_at<=clock_timestamp()-interval '10 minutes' then 1 else public.zovik_request_limits.request_count+1 end returning request_count into v_phone_count;
 return v_ip_count<=20 and v_phone_count<=3;
end;
$function$;
revoke all on function public.consume_zovik_rate_limit(text,text,text) from public,anon,authenticated;
grant execute on function public.consume_zovik_rate_limit(text,text,text) to service_role;
