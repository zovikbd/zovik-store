ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS delivered_at timestamptz;

CREATE OR REPLACE FUNCTION public.handle_zovik_order_status_stock()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $function$
declare
  v_item record;
  v_new_stock integer;
begin
  if current_user <> 'postgres' and (
    auth.uid() is null or not exists (
      select 1 from public.admin_users a where a.user_id = auth.uid()
    )
  ) then
    raise exception 'admin access required' using errcode = '42501';
  end if;
  if new.stock_deducted is distinct from old.stock_deducted then
    raise exception 'stock_deducted is managed automatically';
  end if;
  if new.stock_reserved is distinct from old.stock_reserved then
    raise exception 'stock_reserved is managed automatically';
  end if;
  if new.delivered_at is distinct from old.delivered_at then
    raise exception 'delivered_at is managed automatically';
  end if;
  if new.status is not distinct from old.status then return new; end if;

  if not (
    (old.status = 'pending' and new.status in ('new','confirmed','cancelled')) or
    (old.status = 'new' and new.status in ('confirmed','cancelled')) or
    (old.status = 'confirmed' and new.status in ('processing','cancelled')) or
    (old.status = 'processing' and new.status in ('shipped','cancelled')) or
    (old.status = 'shipped' and new.status = 'delivered')
  ) then
    raise exception 'invalid order status transition: % -> %', old.status, new.status;
  end if;

  if new.status = 'delivered' and old.status is distinct from 'delivered' then
    new.delivered_at := coalesce(old.delivered_at, now());
  end if;

  if new.status = 'confirmed' and old.status in ('pending','new')
     and not coalesce(old.stock_deducted,false) then
    for v_item in
      select q.product_id, sum(q.quantity)::integer as quantity
      from (
        select oi.product_id, oi.quantity from public.order_items oi where oi.order_id = old.id
        union all
        select old.product_id, old.quantity
        where not exists (select 1 from public.order_items oi where oi.order_id = old.id)
      ) q group by q.product_id order by q.product_id
    loop
      if coalesce(old.stock_reserved,false) then
        update public.products p
        set stock=p.stock-v_item.quantity, reserved_stock=p.reserved_stock-v_item.quantity
        where p.id=v_item.product_id and p.stock>=v_item.quantity and p.reserved_stock>=v_item.quantity
        returning p.stock into v_new_stock;
      else
        update public.products p
        set stock=p.stock-v_item.quantity
        where p.id=v_item.product_id and p.stock-coalesce(p.reserved_stock,0)>=v_item.quantity
        returning p.stock into v_new_stock;
      end if;
      if not found then
        raise exception 'insufficient or inconsistent reserved stock for product %',v_item.product_id
          using errcode='23514';
      end if;
      insert into public.stock_movements(product_id,movement_type,quantity_change,unit_cost,note)
      select p.id,'sale',-v_item.quantity,p.cost_price,'Order confirmed: '||old.id::text
      from public.products p where p.id=v_item.product_id;
    end loop;
    new.stock_deducted:=true; new.stock_reserved:=false;
  elsif new.status='cancelled' and coalesce(old.stock_deducted,false) then
    for v_item in
      select q.product_id,sum(q.quantity)::integer as quantity
      from (
        select oi.product_id,oi.quantity from public.order_items oi where oi.order_id=old.id
        union all select old.product_id,old.quantity
        where not exists(select 1 from public.order_items oi where oi.order_id=old.id)
      ) q group by q.product_id order by q.product_id
    loop
      update public.products p set stock=p.stock+v_item.quantity
      where p.id=v_item.product_id returning p.stock into v_new_stock;
      if not found then raise exception 'product missing while restoring cancelled order stock'; end if;
      insert into public.stock_movements(product_id,movement_type,quantity_change,unit_cost,note)
      select p.id,'return',v_item.quantity,p.cost_price,'Cancelled order stock restored: '||old.id::text
      from public.products p where p.id=v_item.product_id;
    end loop;
    new.stock_deducted:=false; new.stock_reserved:=false;
  elsif new.status='cancelled' and coalesce(old.stock_reserved,false) then
    for v_item in
      select q.product_id,sum(q.quantity)::integer as quantity
      from (
        select oi.product_id,oi.quantity from public.order_items oi where oi.order_id=old.id
        union all select old.product_id,old.quantity
        where not exists(select 1 from public.order_items oi where oi.order_id=old.id)
      ) q group by q.product_id order by q.product_id
    loop
      update public.products p set reserved_stock=p.reserved_stock-v_item.quantity
      where p.id=v_item.product_id and p.reserved_stock>=v_item.quantity
      returning p.stock into v_new_stock;
      if not found then
        raise exception 'reserved stock missing while cancelling order for product %',v_item.product_id
          using errcode='23514';
      end if;
    end loop;
    new.stock_reserved:=false; new.stock_deducted:=false;
  else
    new.stock_deducted:=coalesce(old.stock_deducted,false);
    new.stock_reserved:=coalesce(old.stock_reserved,false);
  end if;
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.submit_customer_return_request(
  p_order_id uuid,p_phone text,p_reason text,p_details text DEFAULT ''
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare
  v_order public.orders%rowtype;
  v_phone_digits text;
  v_request_id uuid;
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
  if v_order.status <> 'delivered' or v_order.delivered_at is null then
    raise exception 'Return requests are available only after delivery';
  end if;
  if v_order.delivered_at < now() - interval '3 days' then
    raise exception 'The 3-day return request window has expired';
  end if;
  if regexp_replace(v_order.phone,'[^0-9]','','g') <> v_phone_digits then
    raise exception 'Order phone verification failed';
  end if;
  insert into public.return_requests(order_id,customer_phone,reason,details)
  values (p_order_id,btrim(p_phone),p_reason,btrim(coalesce(p_details,'')))
  returning id into v_request_id;
  return jsonb_build_object('success',true,'request_id',v_request_id);
end;
$function$;
