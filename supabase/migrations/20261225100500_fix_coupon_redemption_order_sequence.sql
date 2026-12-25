CREATE OR REPLACE FUNCTION public.place_cart_order(p_customer_name text, p_phone text, p_address text, p_items jsonb, p_delivery_zone text, p_coupon_code text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_phone_digits text;
  v_recent_orders integer;
  v_delivery numeric;
  v_item jsonb;
  v_product public.products%rowtype;
  v_product_id uuid;
  v_size text;
  v_qty integer;
  v_subtotal numeric:=0;
  v_total numeric;
  v_first_product public.products%rowtype;
  v_first_size text;
  v_first_qty integer;
  v_order_id uuid;
  v_line_count integer;
  v_total_qty integer:=0;
  v_product_cart_qty integer;
  v_reserved_count integer;
  v_expected_products integer;
  v_discount numeric:=0;
  v_coupon public.coupons%rowtype;
begin
  if p_customer_name is null or char_length(btrim(p_customer_name)) not between 2 and 100
    or p_customer_name ~ '[[:cntrl:]]'
    or p_phone is null or char_length(btrim(p_phone))>24
    or p_phone !~ '^[+0-9().[:space:]-]+$'
    or p_address is null or char_length(btrim(p_address)) not between 5 and 500
    or p_address ~ '[[:cntrl:]]' then
    raise exception 'Customer information is invalid';
  end if;

  v_phone_digits:=regexp_replace(p_phone,'[^0-9]','','g');
  if char_length(v_phone_digits) not between 10 and 15 then
    raise exception 'Customer phone number is invalid';
  end if;
  if jsonb_typeof(p_items) is distinct from 'array' then
    raise exception 'Cart items are invalid';
  end if;
  v_line_count:=jsonb_array_length(p_items);
  if v_line_count<1 or v_line_count>10 then
    raise exception 'Cart must contain between 1 and 10 lines';
  end if;
  v_delivery:=case p_delivery_zone
    when 'dhaka' then 60
    when 'sub_dhaka' then 80
    when 'outside_dhaka' then 120
    else null
  end;
  if v_delivery is null then raise exception 'Invalid delivery area'; end if;

  perform pg_advisory_xact_lock(hashtext(v_phone_digits));
  select count(*)::integer into v_recent_orders
  from public.orders o
  where regexp_replace(o.phone,'[^0-9]','','g')=v_phone_digits
    and o.created_at>=now()-interval '10 minutes';
  if v_recent_orders>=3 then
    raise exception 'Order limit reached. Please try again after 10 minutes';
  end if;

  if exists(
    select 1 from jsonb_array_elements(p_items) as e(item)
    where jsonb_typeof(e.item)<>'object'
      or coalesce(e.item->>'product_id','')=''
      or coalesce(e.item->>'size','')=''
      or coalesce(e.item->>'quantity','') !~ '^[0-9]+$'
  ) then raise exception 'Cart item details are invalid'; end if;

  if exists(
    select 1
    from (
      select (e.item->>'product_id')::uuid as product_id,
             btrim(e.item->>'size') as size
      from jsonb_array_elements(p_items) as e(item)
    ) d
    group by product_id,size
    having count(*)>1
  ) then raise exception 'Duplicate product sizes must be combined'; end if;

  if exists(
    select 1 from jsonb_array_elements(p_items) as e(item)
    where (e.item->>'quantity')::integer not between 1 and 10
      or char_length(btrim(e.item->>'size')) not between 1 and 30
      or (e.item->>'size') ~ '[[:cntrl:]]'
  ) then raise exception 'Cart quantity or size is invalid'; end if;

  select sum((e.item->>'quantity')::integer)::integer
  into v_total_qty
  from jsonb_array_elements(p_items) as e(item);
  if v_total_qty>20 then raise exception 'Cart quantity exceeds the allowed limit'; end if;

  perform p.id
  from public.products p
  join (
    select distinct (e.item->>'product_id')::uuid as id
    from jsonb_array_elements(p_items) as e(item)
  ) q on q.id=p.id
  order by p.id
  for update of p;

  select count(distinct (e.item->>'product_id')::uuid)::integer
  into v_expected_products
  from jsonb_array_elements(p_items) as e(item);

  if v_expected_products <>
    (select count(distinct (e.item->>'product_id')::uuid)::integer
     from jsonb_array_elements(p_items) as e(item)
     join public.products p on p.id=(e.item->>'product_id')::uuid and p.active=true)
  then raise exception 'One or more products are unavailable'; end if;

  for v_item in select e.item from jsonb_array_elements(p_items) as e(item) loop
    v_product_id:=(v_item->>'product_id')::uuid;
    v_size:=btrim(v_item->>'size');
    v_qty:=(v_item->>'quantity')::integer;
    select * into v_product
    from public.products
    where id=v_product_id and active=true;

    if not found or v_product.price<=0 or v_product.stock<0 then
      raise exception 'Product is unavailable';
    end if;
    if cardinality(coalesce(v_product.sizes,array[]::text[]))>0
       and not (v_size=any(v_product.sizes)) then
      raise exception 'Invalid product size for %',v_product.name;
    end if;

    select sum((e.item->>'quantity')::integer)::integer
    into v_product_cart_qty
    from jsonb_array_elements(p_items) as e(item)
    where (e.item->>'product_id')::uuid=v_product_id;

    if v_product.stock-coalesce(v_product.reserved_stock,0)<v_product_cart_qty then
      raise exception 'Insufficient available stock for %',v_product.name;
    end if;

    v_subtotal:=v_subtotal+(v_product.price*v_qty);
    if v_first_product.id is null then
      v_first_product:=v_product;
      v_first_size:=v_size;
      v_first_qty:=v_qty;
    end if;
  end loop;

  -- Reserve stock while the product rows are locked, preventing concurrent overselling.
  update public.products p
  set reserved_stock=p.reserved_stock+q.quantity
  from (
    select (e.item->>'product_id')::uuid as product_id,
           sum((e.item->>'quantity')::integer)::integer as quantity
    from jsonb_array_elements(p_items) as e(item)
    group by (e.item->>'product_id')::uuid
  ) q
  where p.id=q.product_id
    and p.stock-p.reserved_stock>=q.quantity;

  get diagnostics v_reserved_count = row_count;
  if v_reserved_count<>v_expected_products then
    raise exception 'Stock reservation failed; please retry';
  end if;

  if nullif(upper(btrim(coalesce(p_coupon_code,''))),'') is not null then
    select * into v_coupon from public.coupons where code=upper(btrim(p_coupon_code)) and active=true for update;
    if not found or v_coupon.starts_at>now() or (v_coupon.ends_at is not null and v_coupon.ends_at<now()) then raise exception 'Coupon is invalid or expired'; end if;
    if v_coupon.usage_limit is not null and v_coupon.usage_count>=v_coupon.usage_limit then raise exception 'Coupon usage limit reached'; end if;
    if v_subtotal<v_coupon.minimum_subtotal then raise exception 'Order subtotal is below coupon minimum'; end if;
    if (select count(*) from public.coupon_redemptions r where r.coupon_id=v_coupon.id and r.phone_normalized=v_phone_digits)>=v_coupon.per_phone_limit then raise exception 'Coupon per-customer limit reached'; end if;
    if v_coupon.discount_type='percent' then v_discount:=round(v_subtotal*v_coupon.discount_value/100,2); else v_discount:=v_coupon.discount_value; end if;
    if v_coupon.maximum_discount is not null then v_discount:=least(v_discount,v_coupon.maximum_discount); end if;
    v_discount:=least(v_subtotal,greatest(0,v_discount));
  end if;
  v_total:=v_subtotal-v_discount+v_delivery;
  insert into public.orders(
    customer_name,phone,address,product_id,product_name,size,quantity,
    unit_price,subtotal,total,delivery_zone,delivery_charge,status,
    stock_deducted,stock_reserved,coupon_code,discount_amount
  )
  values(
    btrim(p_customer_name),btrim(p_phone),btrim(p_address),
    v_first_product.id,v_first_product.name,v_first_size,v_first_qty,
    v_first_product.price,v_subtotal,v_total,p_delivery_zone,v_delivery,
    'pending',false,true,nullif(upper(btrim(coalesce(p_coupon_code,''))),''),v_discount
  )
  returning id into v_order_id;

  if v_coupon.id is not null then
    insert into public.coupon_redemptions(coupon_id,order_id,phone_normalized,discount_amount) values(v_coupon.id,v_order_id,v_phone_digits,v_discount);
    update public.coupons set usage_count=usage_count+1,updated_at=now() where id=v_coupon.id;
  end if;

  for v_item in select e.item from jsonb_array_elements(p_items) as e(item) loop
    v_product_id:=(v_item->>'product_id')::uuid;
    v_size:=btrim(v_item->>'size');
    v_qty:=(v_item->>'quantity')::integer;
    select * into v_product from public.products where id=v_product_id;
    insert into public.order_items(order_id,product_id,product_name,size,quantity,price)
    values(v_order_id,v_product_id,v_product.name,v_size,v_qty,v_product.price);
  end loop;

  return jsonb_build_object(
    'success',true,'order_id',v_order_id,'subtotal',v_subtotal,
    'delivery_charge',v_delivery,'discount',v_discount,'coupon_code',nullif(upper(btrim(coalesce(p_coupon_code,''))),''),'total',v_total,
    'items_count',v_line_count,'total_quantity',v_total_qty
  );
end;
$function$
;
revoke all on function public.place_cart_order(text,text,text,jsonb,text,text) from public,anon,authenticated;
grant execute on function public.place_cart_order(text,text,text,jsonb,text,text) to service_role;
