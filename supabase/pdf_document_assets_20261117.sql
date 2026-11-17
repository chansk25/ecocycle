-- Public OFL font assets only; receipts, names, bank details and device data
-- must never be uploaded here. No customer/staff upload policies are added.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('ecocycle-document-assets','ecocycle-document-assets',true,12582912,
  array['font/ttf','text/plain'])
on conflict(id) do nothing;
