create index if not exists idx_coupon_redemptions_coupon_id
  on public.coupon_redemptions (coupon_id);

create index if not exists idx_coupons_created_by
  on public.coupons (created_by);

create index if not exists idx_orders_payment_verified_by
  on public.orders (payment_verified_by);

create index if not exists idx_return_requests_reviewed_by
  on public.return_requests (reviewed_by);
