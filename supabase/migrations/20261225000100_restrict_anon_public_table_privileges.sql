-- Restrict anonymous SQL privileges to the two public storefront read paths.
-- Row-level security still limits products to active rows and reviews to approved rows.
REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA public FROM anon;
GRANT SELECT ON TABLE public.products, public.product_reviews TO anon;
