create or replace function public.get_customer_order_tracking(p_order_id uuid, p_phone text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_order public.orders%rowtype;
  v_shipment public.delivery_shipments%rowtype;
  v_has_shipment boolean := false;
  v_phone_digits text;
begin
  if p_order_id is null or p_phone is null
     or char_length(btrim(p_phone)) > 24
     or p_phone !~ '^[+0-9().[:space:]-]+$' then
    raise exception 'Order tracking details are invalid';
  end if;
  v_phone_digits := regexp_replace(p_phone, '[^0-9]', '', 'g');
  if char_length(v_phone_digits) not between 10 and 15 then
    raise exception 'Customer phone number is invalid';
  end if;
  select * into v_order from public.orders o
  where o.id = p_order_id
    and regexp_replace(o.phone, '[^0-9]', '', 'g') = v_phone_digits;
  if not found then raise exception 'Order not found or phone verification failed'; end if;
  select * into v_shipment from public.delivery_shipments s
  where s.order_id = p_order_id
  order by s.updated_at desc nulls last, s.created_at desc limit 1;
  v_has_shipment := found;
  return jsonb_build_object(
    'success', true,
    'order_status', v_order.status,
    'payment_status', v_order.payment_status,
    'created_at', v_order.created_at,
    'courier_name', case when v_has_shipment then v_shipment.courier_name else null end,
    'tracking_number', case when v_has_shipment then v_shipment.tracking_number else null end,
    'shipment_status', case when v_has_shipment then v_shipment.status else 'not_booked' end
  );
end;
$function$;
revoke all on function public.get_customer_order_tracking(uuid,text) from public, anon, authenticated;
grant execute on function public.get_customer_order_tracking(uuid,text) to service_role;