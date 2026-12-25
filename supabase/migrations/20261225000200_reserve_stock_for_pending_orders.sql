ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS stock_reserved boolean NOT NULL DEFAULT false;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.products'::regclass
      AND conname = 'products_reserved_stock_nonnegative'
  ) THEN
    ALTER TABLE public.products
      ADD CONSTRAINT products_reserved_stock_nonnegative
      CHECK (reserved_stock >= 0) NOT VALID;
  END IF;
END $$;
ALTER TABLE public.products
  VALIDATE CONSTRAINT products_reserved_stock_nonnegative;

CREATE OR REPLACE FUNCTION public.place_cart_order(
  p_customer_name text,p_phone text,p_address text,p_items jsonb,p_delivery_zone text
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare
  v_phone_digits text; v_recent_orders integer; v_delivery numeric;
  v_item jsonb; v_product public.products%rowtype; v_product_id uuid;
  v_size text; v_qty integer; v_subtotal numeric:=0; v_total numeric;
  v_first_product public.products%rowtype; v_first_size text; v_first_qty integer;
  v_order_id uuid; v_line_count integer; v_total_qty integer:=0;
  v_product_cart_qty integer; v_reserved_count integer; v_expected_products integer;
begin
  if p_customer_name is null or char_length(btrim(p_customer_name)) not between 2 and 100
    or p_customer_name ~ '[[:cntrl:]]'
    or p_phone is null or char_length(btrim(p_phone))>24
    or p_phone !~ '^[+0-9().[:space:]-]+$'
    or p_address is null or char_length(btrim(p_address)) not between 5 and 500
    or p_address ~ '[[:cntrl:]]' then raise exception 'Customer information is invalid'; end if;
  v_phone_digits:=regexp_replace(p_phone,'[^0-9]','','g');
  if char_length(v_phone_digits) not between 10 and 15 then raise exception 'Customer phone number is invalid'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' then raise exception 'Cart items are invalid'; end if;
  v_line_count:=jsonb_array_length(p_items);
  if v_line_count<1 or v_line_count>10 then raise exception 'Cart must contain between 1 and 10 lines'; end if;
  v_delivery:=case p_delivery_zone when 'dhaka' then 60 when 'sub_dhaka' then 80 when 'outside_dhaka' then 120 else null end;
  if v_delivery is null then raise exception 'Invalid delivery area'; end if;
  perform pg_advisory_xact_lock(hashtext(v_phone_digits));
  select count(*)::integer into v_recent_orders from public.orders o
  where regexp_replace(o.phone,'[^0-9]','','g')=v_phone_digits and o.created_at>=now()-interval '10 minutes';
  if v_recent_orders>=3 then raise exception 'Order limit reached. Please try again after 10 minutes'; end if;
  if exists(select 1 from jsonb_array_elements(p_items) as e(item)
    where jsonb_typeof(e.item)<>'object' or coalesce(e.item->>'product_id','')=''
    or coalesce(e.item->>'size','')='' or coalesce(e.item->>'quantity','') !~ '^[0-9]+$')
  then raise exception 'Cart item details are invalid'; end if;
  if exists(select 1 from (
    select (e.item->>'product_id')::uuid as product_id,btrim(e.item->>'size') as size
    from jsonb_array_elements(p_items) as e(item)
  ) d group by product_id,size having count(*)>1)
  then raise exception 'Duplicate product sizes must be combined'; end if;
  if exists(select 1 from jsonb_array_elements(p_items) as e(item)
    where (e.item->>'quantity')::integer not between 1 and 10
    or char_length(btrim(e.item->>'size')) not between 1 and 30 or (e.item->>'size') ~ '[[:cntrl:]]')
  then raise exception 'Cart quantity or size is invalid'; end if;
  select sum((e.item->>'quantity')::integer)::integer into v_total_qty from jsonb_array_elements(p_items) as e(item);
  if v_total_qty>20 then raise exception 'Cart quantity exceeds the allowed limit'; end if;
  perform p.id from public.products p
  join (select distinct (e.item->>'product_id')::uuid as id from jsonb_array_elements(p_items) as e(item)) q on q.id=p.id
  order by p.id for update of p;
  select count(distinct (e.item->>'product_id')::uuid)::integer into v_expected_products
  from jsonb_array_elements(p_items) as e(item);
  if v_expected_products<>(select count(distinct (e.item->>'product_id')::uuid)::integer
    from jsonb_array_elements(p_items) as e(item)
    join public.products p on p.id=(e.item->>'product_id')::uuid and p.active=true)
  then raise exception 'One or more products are unavailable'; end if;
  for v_item in select e.item from jsonb_array_elements(p_items) as e(item) loop
    v_product_id:=(v_item->>'product_id')::uuid; v_size:=btrim(v_item->>'size'); v_qty:=(v_item->>'quantity')::integer;
    select * into v_product from public.products where id=v_product_id and active=true;
    if not found or v_product.price<=0 or v_product.stock<0 then raise exception 'Product is unavailable'; end if;
    if cardinality(coalesce(v_product.sizes,array[]::text[]))>0 and not (v_size=any(v_product.sizes)) then
      raise exception 'Invalid product size for %',v_product.name;
    end if;
    select sum((e.item->>'quantity')::integer)::integer into v_product_cart_qty
    from jsonb_array_elements(p_items) as e(item) where (e.item->>'product_id')::uuid=v_product_id;
    if v_product.stock-coalesce(v_product.reserved_stock,0)<v_product_cart_qty then
      raise exception 'Insufficient available stock for %',v_product.name;
    end if;
    v_subtotal:=v_subtotal+(v_product.price*v_qty);
    if v_first_product.id is null then v_first_product:=v_product; v_first_size:=v_size; v_first_qty:=v_qty; end if;
  end loop;
  update public.products p set reserved_stock=p.reserved_stock+q.quantity
  from (select (e.item->>'product_id')::uuid as product_id,
    sum((e.item->>'quantity')::integer)::integer as quantity
    from jsonb_array_elements(p_items) as e(item) group by (e.item->>'product_id')::uuid) q
  where p.id=q.product_id and p.stock-p.reserved_stock>=q.quantity;
  get diagnostics v_reserved_count = row_count;
  if v_reserved_count<>v_expected_products then raise exception 'Stock reservation failed; please retry'; end if;
  v_total:=v_subtotal+v_delivery;
  insert into public.orders(customer_name,phone,address,product_id,product_name,size,quantity,unit_price,
    subtotal,total,delivery_zone,delivery_charge,status,stock_deducted,stock_reserved)
  values(btrim(p_customer_name),btrim(p_phone),btrim(p_address),v_first_product.id,v_first_product.name,
    v_first_size,v_first_qty,v_first_product.price,v_subtotal,v_total,p_delivery_zone,v_delivery,'pending',false,true)
  returning id into v_order_id;
  for v_item in select e.item from jsonb_array_elements(p_items) as e(item) loop
    v_product_id:=(v_item->>'product_id')::uuid; v_size:=btrim(v_item->>'size'); v_qty:=(v_item->>'quantity')::integer;
    select * into v_product from public.products where id=v_product_id;
    insert into public.order_items(order_id,product_id,product_name,size,quantity,price)
    values(v_order_id,v_product_id,v_product.name,v_size,v_qty,v_product.price);
  end loop;
  return jsonb_build_object('success',true,'order_id',v_order_id,'subtotal',v_subtotal,
    'delivery_charge',v_delivery,'total',v_total,'items_count',v_line_count,'total_quantity',v_total_qty);
end;
$function$;

CREATE OR REPLACE FUNCTION public.handle_zovik_order_status_stock()
RETURNS trigger LANGUAGE plpgsql SET search_path TO ''
AS $function$
declare v_item record; v_new_stock integer;
begin
  if current_user <> 'postgres' and (auth.uid() is null or not exists(
    select 1 from public.admin_users a where a.user_id=auth.uid()
  )) then raise exception 'admin access required' using errcode='42501'; end if;
  if new.stock_deducted is distinct from old.stock_deducted then raise exception 'stock_deducted is managed automatically'; end if;
  if new.stock_reserved is distinct from old.stock_reserved then raise exception 'stock_reserved is managed automatically'; end if;
  if new.status is not distinct from old.status then return new; end if;
  if not (
    (old.status='pending' and new.status in ('new','confirmed','cancelled')) or
    (old.status='new' and new.status in ('confirmed','cancelled')) or
    (old.status='confirmed' and new.status in ('processing','cancelled')) or
    (old.status='processing' and new.status in ('shipped','cancelled')) or
    (old.status='shipped' and new.status='delivered')
  ) then raise exception 'invalid order status transition: % -> %',old.status,new.status; end if;
  if new.status='confirmed' and old.status in ('pending','new') and not coalesce(old.stock_deducted,false) then
    for v_item in
      select q.product_id,sum(q.quantity)::integer as quantity from (
        select oi.product_id,oi.quantity from public.order_items oi where oi.order_id=old.id
        union all select old.product_id,old.quantity
        where not exists(select 1 from public.order_items oi where oi.order_id=old.id)
      ) q group by q.product_id order by q.product_id
    loop
      if coalesce(old.stock_reserved,false) then
        update public.products p set stock=p.stock-v_item.quantity,reserved_stock=p.reserved_stock-v_item.quantity
        where p.id=v_item.product_id and p.stock>=v_item.quantity and p.reserved_stock>=v_item.quantity
        returning p.stock into v_new_stock;
      else
        update public.products p set stock=p.stock-v_item.quantity
        where p.id=v_item.product_id and p.stock-coalesce(p.reserved_stock,0)>=v_item.quantity
        returning p.stock into v_new_stock;
      end if;
      if not found then raise exception 'insufficient or inconsistent reserved stock for product %',v_item.product_id using errcode='23514'; end if;
      insert into public.stock_movements(product_id,movement_type,quantity_change,unit_cost,note)
      select p.id,'sale',-v_item.quantity,p.cost_price,'Order confirmed: '||old.id::text
      from public.products p where p.id=v_item.product_id;
    end loop;
    new.stock_deducted:=true; new.stock_reserved:=false;
  elsif new.status='cancelled' and coalesce(old.stock_deducted,false) then
    for v_item in
      select q.product_id,sum(q.quantity)::integer as quantity from (
        select oi.product_id,oi.quantity from public.order_items oi where oi.order_id=old.id
        union all select old.product_id,old.quantity
        where not exists(select 1 from public.order_items oi where oi.order_id=old.id)
      ) q group by q.product_id order by q.product_id
    loop
      update public.products p set stock=p.stock+v_item.quantity where p.id=v_item.product_id returning p.stock into v_new_stock;
      if not found then raise exception 'product missing while restoring cancelled order stock'; end if;
      insert into public.stock_movements(product_id,movement_type,quantity_change,unit_cost,note)
      select p.id,'return',v_item.quantity,p.cost_price,'Cancelled order stock restored: '||old.id::text
      from public.products p where p.id=v_item.product_id;
    end loop;
    new.stock_deducted:=false; new.stock_reserved:=false;
  elsif new.status='cancelled' and coalesce(old.stock_reserved,false) then
    for v_item in
      select q.product_id,sum(q.quantity)::integer as quantity from (
        select oi.product_id,oi.quantity from public.order_items oi where oi.order_id=old.id
        union all select old.product_id,old.quantity
        where not exists(select 1 from public.order_items oi where oi.order_id=old.id)
      ) q group by q.product_id order by q.product_id
    loop
      update public.products p set reserved_stock=p.reserved_stock-v_item.quantity
      where p.id=v_item.product_id and p.reserved_stock>=v_item.quantity
      returning p.stock into v_new_stock;
      if not found then raise exception 'reserved stock missing while cancelling order for product %',v_item.product_id using errcode='23514'; end if;
    end loop;
    new.stock_reserved:=false; new.stock_deducted:=false;
  else
    new.stock_deducted:=coalesce(old.stock_deducted,false);
    new.stock_reserved:=coalesce(old.stock_reserved,false);
  end if;
  return new;
end;
$function$;
