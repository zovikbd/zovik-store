
create table public.coupons (
 id uuid primary key default gen_random_uuid(),
 code text not null unique check(code ~ '^[A-Z0-9][A-Z0-9_-]{2,29}$'),
 discount_type text not null check(discount_type in ('percent','fixed')),
 discount_value numeric(12,2) not null check(discount_value>0),
 minimum_subtotal numeric(12,2) not null default 0 check(minimum_subtotal>=0),
 maximum_discount numeric(12,2) check(maximum_discount is null or maximum_discount>0),
 starts_at timestamptz not null default now(), ends_at timestamptz,
 usage_limit integer check(usage_limit is null or usage_limit>0),
 usage_count integer not null default 0 check(usage_count>=0),
 per_phone_limit integer not null default 1 check(per_phone_limit between 1 and 20),
 active boolean not null default false, created_by uuid references auth.users(id),
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 check(ends_at is null or ends_at>starts_at),
 check(discount_type<>'percent' or discount_value<=100)
);
create table public.coupon_redemptions (
 id uuid primary key default gen_random_uuid(),
 coupon_id uuid not null references public.coupons(id) on delete restrict,
 order_id uuid not null unique references public.orders(id) on delete restrict,
 phone_normalized text not null,
 discount_amount numeric(12,2) not null check(discount_amount>=0),
 redeemed_at timestamptz not null default now()
);
alter table public.coupons enable row level security;
alter table public.coupon_redemptions enable row level security;
revoke all on public.coupons,public.coupon_redemptions from anon,authenticated;
grant select on public.coupons to authenticated;
create policy "ZOVIK admins read coupons" on public.coupons for select to authenticated using(exists(select 1 from public.admin_users a where a.user_id=auth.uid()));
alter table public.orders add column coupon_code text;
alter table public.orders add column discount_amount numeric(12,2) not null default 0 check(discount_amount>=0);
CREATE OR REPLACE FUNCTION public.place_cart_order(p_customer_name text, p_phone text, p_address text, p_items jsonb, p_delivery_zone text, p_coupon_code text DEFAULT NULL)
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

revoke all on function public.place_cart_order(text,text,text,jsonb,text) from public,anon,authenticated;
revoke all on function public.place_cart_order(text,text,text,jsonb,text,text) from public,anon,authenticated;
grant execute on function public.place_cart_order(text,text,text,jsonb,text,text) to service_role;
create function public.validate_zovik_coupon(p_code text,p_phone text,p_subtotal numeric) returns jsonb
language plpgsql security definer set search_path to '' as $function$
declare v_coupon public.coupons%rowtype; v_digits text; v_discount numeric:=0;
begin
 if p_code is null or length(btrim(p_code)) not between 3 and 30 or p_code !~ '^[A-Za-z0-9_-]+$'
 or p_phone is null or char_length(btrim(p_phone))>24 or p_phone !~ '^[+0-9().[:space:]-]+$'
 or p_subtotal is null or p_subtotal<=0 then raise exception 'Coupon details are invalid'; end if;
 v_digits:=regexp_replace(p_phone,'[^0-9]','','g');
 if char_length(v_digits) not between 10 and 15 then raise exception 'Customer phone number is invalid'; end if;
 select * into v_coupon from public.coupons where code=upper(btrim(p_code)) and active=true;
 if not found or v_coupon.starts_at>now() or (v_coupon.ends_at is not null and v_coupon.ends_at<now()) then raise exception 'Coupon is invalid or expired'; end if;
 if v_coupon.usage_limit is not null and v_coupon.usage_count>=v_coupon.usage_limit then raise exception 'Coupon usage limit reached'; end if;
 if p_subtotal<v_coupon.minimum_subtotal then raise exception 'Order subtotal is below coupon minimum'; end if;
 if (select count(*) from public.coupon_redemptions r where r.coupon_id=v_coupon.id and r.phone_normalized=v_digits)>=v_coupon.per_phone_limit then raise exception 'Coupon per-customer limit reached'; end if;
 if v_coupon.discount_type='percent' then v_discount:=round(p_subtotal*v_coupon.discount_value/100,2); else v_discount:=v_coupon.discount_value; end if;
 if v_coupon.maximum_discount is not null then v_discount:=least(v_discount,v_coupon.maximum_discount); end if;
 v_discount:=least(p_subtotal,greatest(0,v_discount));
 return jsonb_build_object('valid',true,'code',v_coupon.code,'discount',v_discount,'subtotal',p_subtotal);
end;$function$;
revoke all on function public.validate_zovik_coupon(text,text,numeric) from public,anon,authenticated;
grant execute on function public.validate_zovik_coupon(text,text,numeric) to service_role;
create function public.admin_save_zovik_coupon(p_code text,p_discount_type text,p_discount_value numeric,p_minimum_subtotal numeric,p_maximum_discount numeric,p_starts_at timestamptz,p_ends_at timestamptz,p_usage_limit integer,p_per_phone_limit integer,p_active boolean)
returns uuid language plpgsql security definer set search_path to '' as $function$
declare v_id uuid;
begin
 if auth.uid() is null or not exists(select 1 from public.admin_users where user_id=auth.uid()) then raise exception 'Admin access required'; end if;
 if p_code is null or upper(btrim(p_code)) !~ '^[A-Z0-9][A-Z0-9_-]{2,29}$' or p_discount_type not in ('percent','fixed') or p_discount_value<=0
 or (p_discount_type='percent' and p_discount_value>100) or p_minimum_subtotal<0
 or (p_maximum_discount is not null and p_maximum_discount<=0) or p_per_phone_limit not between 1 and 20
 or (p_usage_limit is not null and p_usage_limit<1) or p_ends_at<=p_starts_at then raise exception 'Coupon configuration is invalid'; end if;
 insert into public.coupons(code,discount_type,discount_value,minimum_subtotal,maximum_discount,starts_at,ends_at,usage_limit,per_phone_limit,active,created_by)
 values(upper(btrim(p_code)),p_discount_type,p_discount_value,p_minimum_subtotal,p_maximum_discount,p_starts_at,p_ends_at,p_usage_limit,p_per_phone_limit,p_active,auth.uid())
 on conflict(code) do update set discount_type=excluded.discount_type,discount_value=excluded.discount_value,minimum_subtotal=excluded.minimum_subtotal,maximum_discount=excluded.maximum_discount,starts_at=excluded.starts_at,ends_at=excluded.ends_at,usage_limit=excluded.usage_limit,per_phone_limit=excluded.per_phone_limit,active=excluded.active,updated_at=now()
 returning id into v_id; return v_id;
end;$function$;
revoke all on function public.admin_save_zovik_coupon(text,text,numeric,numeric,numeric,timestamptz,timestamptz,integer,integer,boolean) from public,anon;
grant execute on function public.admin_save_zovik_coupon(text,text,numeric,numeric,numeric,timestamptz,timestamptz,integer,integer,boolean) to authenticated;
create or replace function public.consume_zovik_rate_limit(p_ip_hash text,p_phone_hash text,p_action text) returns boolean
language plpgsql security definer set search_path to '' as $function$
declare v_ip_count integer; v_phone_count integer;
begin
 if p_action not in ('checkout','review','return','coupon') or p_ip_hash is null or length(p_ip_hash)<>64 or p_phone_hash is null or length(p_phone_hash)<>64 then raise exception 'Invalid rate limit key'; end if;
 insert into public.zovik_request_limits(rate_limit_key,window_started_at,request_count) values(p_action||':ip:'||p_ip_hash,clock_timestamp(),1)
 on conflict(rate_limit_key) do update set window_started_at=case when public.zovik_request_limits.window_started_at<=clock_timestamp()-interval '10 minutes' then clock_timestamp() else public.zovik_request_limits.window_started_at end,
 request_count=case when public.zovik_request_limits.window_started_at<=clock_timestamp()-interval '10 minutes' then 1 else public.zovik_request_limits.request_count+1 end returning request_count into v_ip_count;
 insert into public.zovik_request_limits(rate_limit_key,window_started_at,request_count) values(p_action||':phone:'||p_phone_hash,clock_timestamp(),1)
 on conflict(rate_limit_key) do update set window_started_at=case when public.zovik_request_limits.window_started_at<=clock_timestamp()-interval '10 minutes' then clock_timestamp() else public.zovik_request_limits.window_started_at end,
 request_count=case when public.zovik_request_limits.window_started_at<=clock_timestamp()-interval '10 minutes' then 1 else public.zovik_request_limits.request_count+1 end returning request_count into v_phone_count;
 return v_ip_count<=20 and v_phone_count<=3;
end;$function$;
revoke all on function public.consume_zovik_rate_limit(text,text,text) from public,anon,authenticated;
grant execute on function public.consume_zovik_rate_limit(text,text,text) to service_role;
