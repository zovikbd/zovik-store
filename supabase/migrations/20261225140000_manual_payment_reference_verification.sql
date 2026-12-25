ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS payment_reference text,
  ADD COLUMN IF NOT EXISTS payment_verified_at timestamptz,
  ADD COLUMN IF NOT EXISTS payment_verified_by uuid REFERENCES auth.users(id) ON DELETE SET NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.orders'::regclass
      AND conname = 'orders_payment_method_allowed'
  ) THEN
    ALTER TABLE public.orders
      ADD CONSTRAINT orders_payment_method_allowed
      CHECK (payment_method IN ('cod','bkash','nagad','bank','mobile_finance','other')) NOT VALID;
  END IF;
END $$;
ALTER TABLE public.orders VALIDATE CONSTRAINT orders_payment_method_allowed;

CREATE OR REPLACE FUNCTION public.admin_set_order_payment(
  p_order_id uuid,
  p_status text,
  p_method text DEFAULT 'cod'::text,
  p_reference text DEFAULT NULL::text
)
RETURNS boolean
LANGUAGE plpgsql
SET search_path TO ''
AS $function$
begin
  if auth.uid() is null or not exists (
    select 1 from public.admin_users a where a.user_id = auth.uid()
  ) then
    raise exception 'admin access required' using errcode='42501';
  end if;

  if p_status not in ('unpaid','paid','refunded','failed')
     or p_method not in ('cod','bkash','nagad','bank','mobile_finance','other') then
    raise exception 'invalid payment status or method';
  end if;

  if p_reference is not null and (
    char_length(btrim(p_reference)) > 120
    or p_reference ~ '[[:cntrl:]]'
  ) then
    raise exception 'invalid payment reference';
  end if;

  if p_status = 'paid'
     and p_method in ('bkash','nagad','bank','mobile_finance')
     and nullif(btrim(p_reference),'') is null
     and not exists (
       select 1 from public.orders o
       where o.id = p_order_id
         and nullif(btrim(o.payment_reference),'') is not null
     ) then
    raise exception 'payment reference required for manual verification';
  end if;

  update public.orders
  set payment_status = p_status,
      payment_method = p_method,
      payment_reference = case
        when p_method = 'cod' then null
        when nullif(btrim(p_reference),'') is not null then btrim(p_reference)
        else payment_reference
      end,
      payment_verified_at = case
        when p_status = 'paid' then coalesce(payment_verified_at, now())
        when p_status in ('unpaid','failed') then null
        else payment_verified_at
      end,
      payment_verified_by = case
        when p_status = 'paid' then auth.uid()
        when p_status in ('unpaid','failed') then null
        else payment_verified_by
      end
  where id = p_order_id;

  return found;
end;
$function$;

REVOKE EXECUTE ON FUNCTION public.admin_set_order_payment(uuid,text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_order_payment(uuid,text,text,text) TO authenticated, service_role;
