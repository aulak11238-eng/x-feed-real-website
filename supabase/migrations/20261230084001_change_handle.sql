-- Change @handle safely.
--
-- Why this migration exists:
-- The edit-profile UI previously had no handle field, and the profiles
-- update policy alone would have let a client rewrite profiles.handle
-- directly, leaving author_handle / following_handle / actor_handle
-- snapshots and other users' muted/blocked/list references pointing at
-- the old handle. This migration makes public.change_handle(text) the
-- only client path: it validates 3-15 chars [A-Za-z0-9_], checks
-- collisions case-insensitively (profiles.handle is citext), updates
-- every snapshot/reference in one transaction, and records the old
-- handle in profile_handle_history so old profile links and @mentions
-- keep resolving and nobody else can claim the old handle. The owner
-- may reclaim one of their own previous handles.
--
-- Post/reply body text is intentionally NOT rewritten: historical
-- @mentions stay as written and resolve through the history table.

-- ---------------------------------------------------------------------------
-- 1) History of previous handles (public read for link/mention resolution)
-- ---------------------------------------------------------------------------
create table if not exists public.profile_handle_history (
  old_handle citext primary key
             check (old_handle::text ~ '^[A-Za-z0-9_]{1,15}$'),
  user_id    uuid not null references public.profiles (id) on delete cascade,
  changed_at timestamptz not null default now()
);

create index if not exists idx_profile_handle_history_user
  on public.profile_handle_history (user_id);

alter table public.profile_handle_history enable row level security;

drop policy if exists "handle_history_select_public" on public.profile_handle_history;
create policy "handle_history_select_public" on public.profile_handle_history
  for select using (true);
-- No insert/update/delete policies: only change_handle() (security
-- definer) writes here, so clients cannot forge or steal aliases.

grant select on table public.profile_handle_history to anon, authenticated;
revoke insert, update, delete on table public.profile_handle_history
  from anon, authenticated;

-- Realtime so other open sessions learn the alias without a reload.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'profile_handle_history'
     ) then
    alter publication supabase_realtime add table public.profile_handle_history;
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- 2) Availability checks now respect reserved previous handles
-- ---------------------------------------------------------------------------
create or replace function public.is_handle_available(p_handle text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select p_handle ~ '^[A-Za-z0-9_]{3,15}$'
     and not exists (select 1 from public.profiles where handle = p_handle::citext)
     and not exists (select 1 from public.profile_handle_history
                     where old_handle = p_handle::citext);
$$;

-- Status for the signed-in user's edit-profile field. Returns one of:
-- 'invalid', 'current', 'available', 'taken'. A previous handle owned by
-- the caller counts as available (reclaim); anyone else's is 'taken'.
create or replace function public.check_handle_availability(p_handle text)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
begin
  if p_handle is null or p_handle !~ '^[A-Za-z0-9_]{3,15}$' then
    return 'invalid';
  end if;
  if uid is not null and exists (
       select 1 from public.profiles
       where id = uid and handle = p_handle::citext) then
    return 'current';
  end if;
  if exists (select 1 from public.profiles
             where handle = p_handle::citext
               and (uid is null or id <> uid)) then
    return 'taken';
  end if;
  if exists (select 1 from public.profile_handle_history
             where old_handle = p_handle::citext
               and (uid is null or user_id <> uid)) then
    return 'taken';
  end if;
  return 'available';
end;
$$;

revoke execute on function public.check_handle_availability(text) from public, anon;
grant execute on function public.check_handle_availability(text) to authenticated;

-- ---------------------------------------------------------------------------
-- 3) Guard: handle changes only through change_handle(); no claiming a
--    reserved previous handle on insert either.
--    change_handle() sets the transaction-local flag below; PostgREST
--    clients cannot set custom GUCs, and service_role / SQL Editor keep
--    their operator override. session_user (not current_user, which is
--    the function owner inside security definer) identifies the caller.
-- ---------------------------------------------------------------------------
create or replace function public.guard_profile_privileged_fields()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.premium is distinct from old.premium
     and coalesce(auth.role(), '') <> 'service_role'
     and session_user not in ('postgres', 'service_role', 'supabase_admin') then
    new.premium := old.premium;
  end if;
  if (new.suspended_at is distinct from old.suspended_at
      or new.suspension_reason is distinct from old.suspension_reason)
     and coalesce(auth.role(), '') <> 'service_role'
     and session_user not in ('postgres', 'service_role', 'supabase_admin')
     and not public.is_moderator(auth.uid()) then
    new.suspended_at := old.suspended_at;
    new.suspension_reason := old.suspension_reason;
  end if;
  if new.handle::text is distinct from old.handle::text
     and coalesce(current_setting('xfeed.allow_handle_change', true), '') <> '1'
     and coalesce(auth.role(), '') <> 'service_role'
     and session_user not in ('postgres', 'service_role', 'supabase_admin') then
    raise exception 'handle_change_requires_rpc';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_profiles_guard_premium on public.profiles;
drop trigger if exists trg_profiles_guard_privileged on public.profiles;
create trigger trg_profiles_guard_privileged
  before update on public.profiles
  for each row execute function public.guard_profile_privileged_fields();

create or replace function public.guard_profile_handle_insert()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if exists (select 1 from public.profile_handle_history
             where old_handle = new.handle and user_id <> new.id)
     and coalesce(auth.role(), '') <> 'service_role'
     and session_user not in ('postgres', 'service_role', 'supabase_admin') then
    raise exception 'handle_taken';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_profiles_guard_handle_insert on public.profiles;
create trigger trg_profiles_guard_handle_insert
  before insert on public.profiles
  for each row execute function public.guard_profile_handle_insert();

-- ---------------------------------------------------------------------------
-- 4) The one client path: change_handle(p_new_handle)
--    Errors are stable codes the frontend maps to Thai messages:
--    not_authenticated, profile_not_found, handle_invalid, handle_taken
-- ---------------------------------------------------------------------------
create or replace function public.change_handle(p_new_handle text)
returns public.profiles
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  old_handle citext;
  row public.profiles;
begin
  if uid is null then
    raise exception 'not_authenticated';
  end if;
  if p_new_handle is null or p_new_handle !~ '^[A-Za-z0-9_]{3,15}$' then
    raise exception 'handle_invalid';
  end if;

  select handle into old_handle
  from public.profiles
  where id = uid
  for update;
  if not found then
    raise exception 'profile_not_found';
  end if;

  -- No-op when nothing changes, including letter case.
  if old_handle::text = p_new_handle then
    select * into row from public.profiles where id = uid;
    return row;
  end if;

  if exists (select 1 from public.profiles
             where handle = p_new_handle::citext and id <> uid) then
    raise exception 'handle_taken';
  end if;
  if exists (select 1 from public.profile_handle_history
             where old_handle = p_new_handle::citext and user_id <> uid) then
    raise exception 'handle_taken';
  end if;

  perform set_config('xfeed.allow_handle_change', '1', true);

  -- Reclaiming one of my own previous handles frees its alias row.
  delete from public.profile_handle_history
  where old_handle = p_new_handle::citext and user_id = uid;

  -- Reserve the outgoing handle for link/mention resolution.
  insert into public.profile_handle_history (old_handle, user_id)
  values (old_handle, uid)
  on conflict (old_handle) do update
    set user_id = excluded.user_id, changed_at = now()
    where public.profile_handle_history.user_id = excluded.user_id;

  update public.profiles
  set handle = p_new_handle::citext
  where id = uid
  returning * into row;

  -- Snapshot columns that duplicate the handle for display/query.
  update public.posts
  set author_handle = p_new_handle::citext
  where author_id = uid and author_handle = old_handle;

  update public.replies
  set author_handle = p_new_handle::citext
  where author_id = uid and author_handle = old_handle;

  update public.follows
  set following_handle = p_new_handle::citext
  where following_id = uid and following_handle = old_handle;

  update public.notifications
  set actor_handle = p_new_handle::citext
  where actor_id = uid and actor_handle = old_handle;

  -- Other users' private references: muted/blocked handle arrays and
  -- list members. Replace case-insensitively, keep everything else.
  update public.user_private_state ups
  set muted = (
        select coalesce(jsonb_agg(
                 case when jsonb_typeof(elem) = 'string'
                           and lower(elem #>> '{}') = lower(old_handle::text)
                      then to_jsonb(p_new_handle) else elem end
                 order by ord), '[]'::jsonb)
        from jsonb_array_elements(ups.muted) with ordinality as t(elem, ord)
      )
  where jsonb_typeof(ups.muted) = 'array'
    and exists (select 1 from jsonb_array_elements_text(ups.muted) as m
                where lower(m) = lower(old_handle::text));

  update public.user_private_state ups
  set blocked = (
        select coalesce(jsonb_agg(
                 case when jsonb_typeof(elem) = 'string'
                           and lower(elem #>> '{}') = lower(old_handle::text)
                      then to_jsonb(p_new_handle) else elem end
                 order by ord), '[]'::jsonb)
        from jsonb_array_elements(ups.blocked) with ordinality as t(elem, ord)
      )
  where jsonb_typeof(ups.blocked) = 'array'
    and exists (select 1 from jsonb_array_elements_text(ups.blocked) as m
                where lower(m) = lower(old_handle::text));

  update public.user_private_state ups
  set lists = (
        select coalesce(jsonb_agg(
                 case when jsonb_typeof(lst) = 'object'
                           and jsonb_typeof(lst -> 'members') = 'array'
                      then jsonb_set(lst, '{members}', (
                             select coalesce(jsonb_agg(
                                      case when jsonb_typeof(m) = 'string'
                                                and lower(m #>> '{}') = lower(old_handle::text)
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
    and ups.lists::text ilike '%' || old_handle::text || '%';

  -- My own queued scheduled posts carry a handle in the payload.
  update public.scheduled_posts
  set payload = jsonb_set(payload, '{handle}', to_jsonb(p_new_handle))
  where user_id = uid
    and jsonb_typeof(payload) = 'object'
    and lower(coalesce(payload ->> 'handle', '')) = lower(old_handle::text);

  return row;
exception
  when unique_violation then
    raise exception 'handle_taken';
end;
$$;

revoke execute on function public.change_handle(text) from public, anon;
grant execute on function public.change_handle(text) to authenticated;

-- ---------------------------------------------------------------------------
-- 5) Signup trigger: never hand out a reserved previous handle, and never
--    let the insert guard abort an Auth signup — fall back instead.
-- ---------------------------------------------------------------------------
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
     )
     and not exists (
       select 1 from public.profile_handle_history h
       where h.old_handle = requested_handle::citext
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
    ) or exists (
      select 1 from public.profile_handle_history h
      where h.old_handle = candidate::citext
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
