-- Use the handle chosen in the signup form when it is valid and available.

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  requested_handle text;
  base_handle text;
  candidate text;
  suffix int := 0;
begin
  requested_handle := regexp_replace(
    coalesce(new.raw_user_meta_data ->> 'handle', ''),
    '^@', ''
  );

  if requested_handle ~ '^[A-Za-z0-9_]{3,15}$'
     and not exists (
       select 1 from public.profiles p
       where p.handle = requested_handle::citext
     ) then
    candidate := requested_handle;
  else
    base_handle := regexp_replace(
      split_part(coalesce(new.email, 'user'), '@', 1),
      '[^A-Za-z0-9_]', '', 'g'
    );
    if length(base_handle) < 3 then
      base_handle := base_handle || 'user';
    end if;
    base_handle := left(base_handle, 12);
    candidate := base_handle;
    while exists (
      select 1 from public.profiles p
      where p.handle = candidate::citext
    ) loop
      suffix := suffix + 1;
      candidate := left(base_handle, 15 - length(suffix::text)) || suffix::text;
    end loop;
  end if;

  insert into public.profiles (id, handle, display_name)
  values (
    new.id,
    candidate::citext,
    coalesce(new.raw_user_meta_data ->> 'display_name', candidate)
  )
  on conflict (id) do nothing;

  insert into public.user_private_state (user_id)
  values (new.id)
  on conflict (user_id) do nothing;

  return new;
end;
$$;
