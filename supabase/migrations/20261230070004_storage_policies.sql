-- Explicit per-bucket Storage policies.
-- Public read for avatars/covers/media; authenticated write only in <auth.uid()>/...

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values
  ('avatars', 'avatars', true, 5242880,
   array['image/jpeg', 'image/png', 'image/gif', 'image/webp']),
  ('covers', 'covers', true, 10485760,
   array['image/jpeg', 'image/png', 'image/gif', 'image/webp']),
  ('media', 'media', true, 52428800,
   array['image/jpeg', 'image/png', 'image/gif', 'image/webp',
         'video/mp4', 'video/webm', 'video/quicktime'])
on conflict (id) do update set
  public = excluded.public,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- Remove the older combined policies so Dashboard/policy inspection is unambiguous.
drop policy if exists "storage_public_read" on storage.objects;
drop policy if exists "storage_insert_own_folder" on storage.objects;
drop policy if exists "storage_update_own_folder" on storage.objects;
drop policy if exists "storage_delete_own_folder" on storage.objects;

do $$
declare
  b text;
begin
  foreach b in array array['avatars', 'covers', 'media'] loop
    execute format('drop policy if exists %I on storage.objects', b || '_public_read');
    execute format(
      'create policy %I on storage.objects for select to anon, authenticated using (bucket_id = %L)',
      b || '_public_read', b
    );

    execute format('drop policy if exists %I on storage.objects', b || '_insert_own_folder');
    execute format(
      'create policy %I on storage.objects for insert to authenticated '
      || 'with check (bucket_id = %L and auth.uid() is not null '
      || 'and (storage.foldername(name))[1] = auth.uid()::text)',
      b || '_insert_own_folder', b
    );

    execute format('drop policy if exists %I on storage.objects', b || '_update_own_folder');
    execute format(
      'create policy %I on storage.objects for update to authenticated '
      || 'using (bucket_id = %L and (storage.foldername(name))[1] = auth.uid()::text) '
      || 'with check (bucket_id = %L and (storage.foldername(name))[1] = auth.uid()::text)',
      b || '_update_own_folder', b, b
    );

    execute format('drop policy if exists %I on storage.objects', b || '_delete_own_folder');
    execute format(
      'create policy %I on storage.objects for delete to authenticated '
      || 'using (bucket_id = %L and (storage.foldername(name))[1] = auth.uid()::text)',
      b || '_delete_own_folder', b
    );
  end loop;
end;
$$;

grant select on table storage.objects to anon, authenticated;
grant insert, update, delete on table storage.objects to authenticated;
grant select on table storage.buckets to anon, authenticated;
