create or replace function public.is_zovik_admin()
returns boolean language sql stable security definer set search_path = ''
as $function$
  select exists (select 1 from public.admin_users a where a.user_id = (select auth.uid()));
$function$;
revoke all on function public.is_zovik_admin() from public;
grant execute on function public.is_zovik_admin() to anon, authenticated;
drop policy if exists "Admins manage business expenses" on public.business_expenses;
create policy "Admins manage business expenses" on public.business_expenses for all to authenticated using (public.is_zovik_admin()) with check (public.is_zovik_admin());
drop policy if exists "ZOVIK admins read coupons" on public.coupons;
create policy "ZOVIK admins read coupons" on public.coupons for select to authenticated using (public.is_zovik_admin());
drop policy if exists "Admins manage delivery shipments" on public.delivery_shipments;
create policy "Admins manage delivery shipments" on public.delivery_shipments for all to authenticated using (public.is_zovik_admin()) with check (public.is_zovik_admin());
drop policy if exists "Admins read order items" on public.order_items;
create policy "Admins read order items" on public.order_items for select to authenticated using (public.is_zovik_admin());
drop policy if exists "Admins read orders" on public.orders;
create policy "Admins read orders" on public.orders for select to authenticated using (public.is_zovik_admin());
drop policy if exists "Admins update orders" on public.orders;
create policy "Admins update orders" on public.orders for update to authenticated using (public.is_zovik_admin()) with check (public.is_zovik_admin());
drop policy if exists "Admins delete reviews" on public.product_reviews;
create policy "Admins delete reviews" on public.product_reviews for delete to authenticated using (public.is_zovik_admin());
drop policy if exists "Admins update reviews" on public.product_reviews;
create policy "Admins update reviews" on public.product_reviews for update to authenticated using (public.is_zovik_admin()) with check (public.is_zovik_admin());
drop policy if exists "Approved reviews and admin can view" on public.product_reviews;
create policy "Approved reviews and admin can view" on public.product_reviews for select to anon, authenticated using (approved = true or public.is_zovik_admin());
drop policy if exists "Admins delete products" on public.products;
create policy "Admins delete products" on public.products for delete to authenticated using (public.is_zovik_admin());
drop policy if exists "Admins insert products" on public.products;
create policy "Admins insert products" on public.products for insert to authenticated with check (public.is_zovik_admin());
drop policy if exists "Admins update products" on public.products;
create policy "Admins update products" on public.products for update to authenticated using (public.is_zovik_admin()) with check (public.is_zovik_admin());
drop policy if exists "Authenticated can view active products and admins" on public.products;
create policy "Authenticated can view active products and admins" on public.products for select to authenticated using (active = true or public.is_zovik_admin());
drop policy if exists "Admins read return requests" on public.return_requests;
create policy "Admins read return requests" on public.return_requests for select to authenticated using (public.is_zovik_admin());
drop policy if exists "Admins manage stock movements" on public.stock_movements;
create policy "Admins manage stock movements" on public.stock_movements for all to authenticated using (public.is_zovik_admin()) with check (public.is_zovik_admin());