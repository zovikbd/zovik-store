-- Keep the public catalog independent from the private admin allowlist.
-- Anonymous visitors can read active products without querying admin_users.
-- Authenticated users can read active products; allowlisted admins can also
-- read inactive products through the existing admin_users RLS policy.

drop policy if exists "Catalog and admin can view products" on public.products;

create policy "Public can view active products"
on public.products
for select
to anon
using (active = true);

create policy "Authenticated can view active products and admins"
on public.products
for select
to authenticated
using (
  active = true
  or exists (
    select 1
    from public.admin_users a
    where a.user_id = (select auth.uid())
  )
);
