-- Fix production error from 20261230084001_change_handle.sql:
--   column reference "old_handle" is ambiguous
--
-- Cause: change_handle() declared a PL/pgSQL variable named old_handle,
-- which is also a column of public.profile_handle_history. Unqualified
-- references inside queries against that table were therefore ambiguous.
-- This migration replaces the affected functions with v_-prefixed local
-- variables and fully qualified table aliases. It does not alter data or
-- the already-applied 20261230084001 migration.

create or replace function public.is_handle_available(p_handle text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select p_handle ~ '^[A-Za-z0-9_]{3,15}$'
     and not exists (
       select 1
       from public.profiles as p
       where p.handle = p_handle::citext
     )
     and not exists (
       select 1
       from public.profile_handle_history as h
       where h.old_handle = p_handle::citext
     );
$$;

create or replace function public.check_handle_availability(p_handle text)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if p_handle is null or p_handle !~ '^[A-Za-z0-9_]{3,15}$' then
    return 'invalid';
  end if;

  if v_uid is not null and exists (
    select 1
    from public.profiles as p
    where p.id = v_uid
      and p.handle = p_handle::citext
  ) then
    return 'current';
  end if;

  if exists (
    select 1
    from public.profiles as p
    where p.handle = p_handle::citext
      and (v_uid is null or p.id <> v_uid)
  ) then
    return 'taken';
  end if;

  if exists (
    select 1
    from public.profile_handle_history as h
    where h.old_handle = p_handle::citext
      and (v_uid is null or h.user_id <> v_uid)
  ) then
    return 'taken';
  end if;

  return 'available';
end;
$$;

revoke execute on function public.check_handle_availability(text) from public, anon;
grant execute on function public.check_handle_availability(text) to authenticated;

create or replace function public.guard_profile_handle_insert()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if exists (
       select 1
       from public.profile_handle_history as h
       where h.old_handle = new.handle
         and h.user_id <> new.id
     )
     and coalesce(auth.role(), '') <> 'service_role'
     and session_user not in ('postgres', 'service_role', 'supabase_admin') then
    raise exception 'handle_taken';
  end if;
  return new;
end;
$$;

create or replace function public.change_handle(p_new_handle text)
returns public.profiles
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_old_handle citext;
  v_profile public.profiles;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if p_new_handle is null or p_new_handle !~ '^[A-Za-z0-9_]{3,15}$' then
    raise exception 'handle_invalid';
  end if;

  select p.handle
    into v_old_handle
  from public.profiles as p
  where p.id = v_uid
  for update;
  if not found then
    raise exception 'profile_not_found';
  end if;

  if v_old_handle::text = p_new_handle then
    select p.*
      into v_profile
    from public.profiles as p
    where p.id = v_uid;
    return v_profile;
  end if;

  if exists (
    select 1
    from public.profiles as p
    where p.handle = p_new_handle::citext
      and p.id <> v_uid
  ) then
    raise exception 'handle_taken';
  end if;

  if exists (
    select 1
    from public.profile_handle_history as h
    where h.old_handle = p_new_handle::citext
      and h.user_id <> v_uid
  ) then
    raise exception 'handle_taken';
  end if;

  perform set_config('xfeed.allow_handle_change', '1', true);

  delete from public.profile_handle_history as h
  where h.old_handle = p_new_handle::citext
    and h.user_id = v_uid;

  insert into public.profile_handle_history (old_handle, user_id)
  values (v_old_handle, v_uid)
  on conflict (old_handle) do update
    set user_id = excluded.user_id,
        changed_at = now()
    where public.profile_handle_history.user_id = excluded.user_id;

  update public.profiles as p
  set handle = p_new_handle::citext
  where p.id = v_uid
  returning p.* into v_profile;

  update public.posts as post
  set author_handle = p_new_handle::citext
  where post.author_id = v_uid
    and post.author_handle = v_old_handle;

  update public.replies as reply
  set author_handle = p_new_handle::citext
  where reply.author_id = v_uid
    and reply.author_handle = v_old_handle;

  update public.follows as follow_row
  set following_handle = p_new_handle::citext
  where follow_row.following_id = v_uid
    and follow_row.following_handle = v_old_handle;

  update public.notifications as notification_row
  set actor_handle = p_new_handle::citext
  where notification_row.actor_id = v_uid
    and notification_row.actor_handle = v_old_handle;

  update public.user_private_state as ups
  set muted = (
        select coalesce(jsonb_agg(
                 case when jsonb_typeof(elem) = 'string'
                           and lower(elem #>> '{}') = lower(v_old_handle::text)
                      then to_jsonb(p_new_handle) else elem end
                 order by ord), '[]'::jsonb)
        from jsonb_array_elements(ups.muted) with ordinality as t(elem, ord)
      )
  where jsonb_typeof(ups.muted) = 'array'
    and exists (
      select 1
      from jsonb_array_elements_text(ups.muted) as m
      where lower(m) = lower(v_old_handle::text)
    );

  update public.user_private_state as ups
  set blocked = (
        select coalesce(jsonb_agg(
                 case when jsonb_typeof(elem) = 'string'
                           and lower(elem #>> '{}') = lower(v_old_handle::text)
                      then to_jsonb(p_new_handle) else elem end
                 order by ord), '[]'::jsonb)
        from jsonb_array_elements(ups.blocked) with ordinality as t(elem, ord)
      )
  where jsonb_typeof(ups.blocked) = 'array'
    and exists (
      select 1
      from jsonb_array_elements_text(ups.blocked) as m
      where lower(m) = lower(v_old_handle::text)
    );

  update public.user_private_state as ups
  set lists = (
        select coalesce(jsonb_agg(
                 case when jsonb_typeof(lst) = 'object'
                           and jsonb_typeof(lst -> 'members') = 'array'
                      then jsonb_set(lst, '{members}', (
                             select coalesce(jsonb_agg(
                                      case when jsonb_typeof(m) = 'string'
                                                and lower(m #>> '{}') = lower(v_old_handle::text)
                                           then to_jsonb(p_new_handle) else m end
                                      order by mord), '[]'::jsonb)
                             from jsonb_array_elements(lst -> 'members')
                               with ordinality as mt(m, mord)
                           ))
                      else lst end
                 order by lord), '[]'::jsonb)
        from jsonb_array_elements(ups.lists) with ordinality as lt(lst, lord)
      )
  where jsonb_typeof(ups.lists) = 'array'
    and ups.lists::text ilike '%' || v_old_handle::text || '%';

  update public.scheduled_posts as scheduled
  set payload = jsonb_set(scheduled.payload, '{handle}', to_jsonb(p_new_handle))
  where scheduled.user_id = v_uid
    and jsonb_typeof(scheduled.payload) = 'object'
    and lower(coalesce(scheduled.payload ->> 'handle', '')) = lower(v_old_handle::text);

  return v_profile;
exception
  when unique_violation then
    raise exception 'handle_taken';
end;
$$;

revoke execute on function public.change_handle(text) from public, anon;
grant execute on function public.change_handle(text) to authenticated;

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_requested_handle text;
  v_base_handle text;
  v_candidate text;
  v_suffix int := 0;
begin
  v_requested_handle := regexp_replace(
    coalesce(new.raw_user_meta_data ->> 'handle', ''),
    '^@', ''
  );

  if v_requested_handle ~ '^[A-Za-z0-9_]{3,15}$'
     and not exists (
       select 1
       from public.profiles as p
       where p.handle = v_requested_handle::citext
     )
     and not exists (
       select 1
       from public.profile_handle_history as h
       where h.old_handle = v_requested_handle::citext
     ) then
    v_candidate := v_requested_handle;
  else
    v_base_handle := regexp_replace(
      split_part(coalesce(new.email, 'user'), '@', 1),
      '[^A-Za-z0-9_]', '', 'g'
    );
    if length(v_base_handle) < 3 then
      v_base_handle := v_base_handle || 'user';
    end if;
    v_base_handle := left(v_base_handle, 12);
    v_candidate := v_base_handle;
    while exists (
      select 1
      from public.profiles as p
      where p.handle = v_candidate::citext
    ) or exists (
      select 1
      from public.profile_handle_history as h
      where h.old_handle = v_candidate::citext
    ) loop
      v_suffix := v_suffix + 1;
      v_candidate := left(v_base_handle, 15 - length(v_suffix::text)) || v_suffix::text;
    end loop;
  end if;

  insert into public.profiles (id, handle, display_name)
  values (
    new.id,
    v_candidate::citext,
    coalesce(new.raw_user_meta_data ->> 'display_name', v_candidate)
  )
  on conflict (id) do nothing;

  insert into public.user_private_state (user_id)
  values (new.id)
  on conflict (user_id) do nothing;

  return new;
end;
$$;
