-- 094: cover and product photo uploads failed. Uploads to "business-media"
-- need a read rule for the user's own folder (the bucket is public, so
-- everyone still sees the photos through their public link).

drop policy if exists business_media_own_read on storage.objects;
create policy business_media_own_read on storage.objects
  for select to authenticated
  using (bucket_id = 'business-media'
         and (storage.foldername(name))[1] = auth.uid()::text);
