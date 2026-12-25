-- Allow authenticated ZOVIK Staging admins to list/read object metadata in the
-- dedicated product-image bucket. Public image delivery remains controlled by
-- the bucket's public setting; this policy is for authenticated Storage access
-- and enables safe upsert flows together with the existing INSERT/UPDATE rules.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_policies
    WHERE schemaname = 'storage'
      AND tablename = 'objects'
      AND policyname = 'Staging admins read product images'
  ) THEN
    CREATE POLICY "Staging admins read product images"
    ON storage.objects
    FOR SELECT
    TO authenticated
    USING (
      bucket_id = 'zovik-staging-products'
      AND EXISTS (
        SELECT 1
        FROM public.admin_users a
        WHERE a.user_id = (SELECT auth.uid())
      )
    );
  END IF;
END
$$;
