drop policy if exists "Approved reviews and admin can view" on public.product_reviews;

create policy "Anyone can view approved reviews"
on public.product_reviews
for select
to anon
using (approved = true);

create policy "Authenticated can view approved reviews and admins can view all"
on public.product_reviews
for select
to authenticated
using (approved = true or public.is_zovik_admin());

revoke execute on function public.is_zovik_admin() from anon, public;
grant execute on function public.is_zovik_admin() to authenticated, service_role;
