-- Backend security hardening (2026-12-30)
--
-- Contents:
--   1) Reserved handles (admin/support/official/premium/x/twitter + system
--      names) enforced in the signup trigger, ensure_profile(), direct
--      profile inserts, change_handle(), and availability checks.
--      Existing holders of a reserved handle are grandfathered: nothing is
--      deleted or force-renamed, check_handle_availability() still returns
--      'current' for them, and change_handle() allows keeping/re-casing it.
--      Once they change away, the reserved name cannot be reclaimed.
--      'maisonanurak' is deliberately NOT reserved (current owner holds it).
--   2) Server-side AI rate limit: ai_request_log + consume_ai_rate_limit()
--      (service-role only, advisory-locked sliding windows). The
--      ai-assistant Edge Function fails closed if this RPC is unavailable,
--      so apply this migration BEFORE deploying the updated function.
--   3) Interaction rate limit for posts/replies/messages via BEFORE INSERT
--      triggers + interaction_rate_events. Designed not to break bulk sync:
--      only authenticated inserts of genuinely new row ids count, so the
--      client's repeated upsert of existing rows is free; rows backdated
--      more than 1 hour (local-history migration) are exempt. Residual
--      risk: a determined API abuser can backdate created_at to evade;
--      such content is buried by its timestamp in feeds, but messages
--      still notify. Caps are generous anti-flood ceilings, not UX limits.
--   4) Per-user Storage quota (200MB total, 2000 objects across
--      avatars/covers/media) via a BEFORE INSERT/UPDATE trigger on
--      storage.objects using metadata size/mimetype, plus bucket
--      file_size_limit/allowed_mime_types backfill where unset. Existing
--      files are never touched; non-growing replacements always pass.
--      Limitation: Postgres cannot see file bytes (they live in object
--      storage), so MIME is the client-declared metadata type checked
--      against the bucket allowlist -- magic-byte verification would need
--      an upload-proxy Edge Function and is NOT done here. If Storage ever
--      inserts a row without metadata size, that object counts toward the
--      object cap but not the byte quota.
--
-- No production data is modified by this migration.

-- ===========================================================================
-- 1) Reserved handles
-- ===========================================================================

create or replace function public.is_reserved_handle(p_handle text)
returns boolean
language sql
immutable
set search_path = public
as $$
  select lower(coalesce(p_handle, '')) = any (array[
           'admin', 'administrator', 'support', 'official', 'premium',
           'x', 'twitter', 'xfeed', 'x_feed', 'grok',
           'system', 'root', 'moderator', 'mod', 'staff', 'team', 'owner',
           'help', 'helpdesk', 'info', 'contact', 'security', 'abuse',
           'postmaster', 'webmaster', 'noreply', 'no_reply',
           'null', 'undefined', 'anonymous', 'guest', 'user', 'users',
           'profile', 'profiles', 'settings', 'login', 'logout',
           'signup', 'sign_up', 'register', 'auth', 'api', 'www',
           'mail', 'email', 'news', 'announcement', 'announcements',
           'update', 'updates', 'verified', 'billing', 'payments',
           'legal', 'privacy', 'terms', 'about', 'home', 'explore',
           'search', 'notifications', 'messages', 'bookmarks', 'lists',
           'communities', 'meta', 'supabase', 'github'
         ])
      or lower(coalesce(p_handle, ''))
           ~ '^(admin|administrator|support|official|premium|moderator|staff|system|security|helpdesk)([0-9_].*)?$'
      or lower(coalesce(p_handle, ''))
           ~ '(^|_)(admin|support|official|premium|moderator|staff)$';
$$;
revoke execute on function public.is_reserved_handle(text) from public;
grant execute on function public.is_reserved_handle(text)
  to anon, authenticated;

comment on function public.is_reserved_handle(text) is
  'True for system/impersonation-prone handles that new claims cannot use. '
  'Existing holders are grandfathered by the callers. maisonanurak is not reserved.';

-- Availability: reserved names report as unavailable / 'taken' (the current
-- frontend only distinguishes taken/invalid/available, so no new status).
create or replace function public.is_handle_available(p_handle text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select p_handle ~ '^[A-Za-z0-9_]{3,15}$'
     and not public.is_reserved_handle(p_handle)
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

  -- Grandfathered holder: their current reserved handle stays 'current'.
  if v_uid is not null and exists (
    select 1
    from public.profiles as p
    where p.id = v_uid
      and p.handle = p_handle::citext
  ) then
    return 'current';
  end if;

  if public.is_reserved_handle(p_handle) then
    return 'taken';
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

revoke execute on function public.check_handle_availability(text)
  from public, anon;
grant execute on function public.check_handle_availability(text)
  to authenticated;

-- ensure_profile() goes through is_handle_available(), so reserved names are
-- rejected here too. Display name is truncated to the column limit instead
-- of failing the insert.
create or replace function public.ensure_profile(
  p_handle text default null,
  p_display_name text default null
)
returns public.profiles
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.profiles;
begin
  if v_uid is null then
    raise exception 'not authenticated';
  end if;

  select * into v_row from public.profiles where id = v_uid;
  if found then
    return v_row;
  end if;

  if p_handle is null or not public.is_handle_available(p_handle) then
    raise exception 'handle unavailable';
  end if;

  insert into public.profiles (id, handle, display_name)
  values (
    v_uid,
    p_handle::citext,
    left(coalesce(p_display_name, p_handle), 50)
  )
  returning * into v_row;

  insert into public.user_private_state (user_id) values (v_uid)
  on conflict (user_id) do nothing;

  return v_row;
exception
  when unique_violation then
    raise exception 'handle unavailable';
end;
$$;

revoke execute on function public.ensure_profile(text, text)
  from public, anon;
grant execute on function public.ensure_profile(text, text)
  to authenticated;

-- Direct profile inserts (the frontend's ensureCloudProfile path) cannot
-- claim a reserved handle or someone else's previous handle. Operators
-- (service_role / SQL Editor) and the Auth signup trigger context are
-- exempt; handle_new_user() itself never picks a reserved candidate, so
-- exempting supabase_auth_admin cannot hand one out and only guarantees a
-- signup is never aborted by this guard.
create or replace function public.guard_profile_handle_insert()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') = 'service_role'
     or session_user in ('postgres', 'service_role', 'supabase_admin',
                         'supabase_auth_admin') then
    return new;
  end if;
  if public.is_reserved_handle(new.handle::text) then
    raise exception 'handle_reserved';
  end if;
  if exists (
       select 1
       from public.profile_handle_history as h
       where h.old_handle = new.handle
         and h.user_id <> new.id
     ) then
    raise exception 'handle_taken';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_profiles_guard_handle_insert on public.profiles;
create trigger trg_profiles_guard_handle_insert
  before insert on public.profiles
  for each row execute function public.guard_profile_handle_insert();

-- change_handle(): identical to the 20261230084700 version plus the
-- reserved-handle check after the no-op branch (error: handle_reserved).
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

  -- Reserved system handles cannot be claimed. A grandfathered holder
  -- changing only letter case of their own current handle is exempt.
  if public.is_reserved_handle(p_new_handle)
     and lower(v_old_handle::text) <> lower(p_new_handle) then
    raise exception 'handle_reserved';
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


-- Signup trigger: a requested reserved handle falls back to a generated
-- one, and the generated candidate loop also skips reserved names (e.g.
-- admin@example.com must not become @admin). The loop is bounded with a
-- deterministic fallback so a signup can never spin or abort here.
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
     and not public.is_reserved_handle(v_requested_handle)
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
    if public.is_reserved_handle(v_base_handle) then
      -- 'admin' -> 'adminfan' (suffix digits alone would stay reserved
      -- under the admin[0-9_] pattern and loop forever).
      v_base_handle := left(v_base_handle, 12) || 'fan';
    end if;
    v_candidate := v_base_handle;
    while v_suffix < 100 and (
      public.is_reserved_handle(v_candidate)
      or exists (
        select 1
        from public.profiles as p
        where p.handle = v_candidate::citext
      )
      or exists (
        select 1
        from public.profile_handle_history as h
        where h.old_handle = v_candidate::citext
      )
    ) loop
      v_suffix := v_suffix + 1;
      v_candidate := left(v_base_handle, 15 - length(v_suffix::text))
                     || v_suffix::text;
    end loop;
    if public.is_reserved_handle(v_candidate)
       or exists (
         select 1 from public.profiles as p
         where p.handle = v_candidate::citext
       )
       or exists (
         select 1 from public.profile_handle_history as h
         where h.old_handle = v_candidate::citext
       ) then
      v_candidate := 'user_'
        || substr(md5(new.id::text || clock_timestamp()::text), 1, 8);
    end if;
  end if;

  insert into public.profiles (id, handle, display_name)
  values (
    new.id,
    v_candidate::citext,
    left(coalesce(new.raw_user_meta_data ->> 'display_name', v_candidate), 50)
  )
  on conflict (id) do nothing;

  insert into public.user_private_state (user_id)
  values (new.id)
  on conflict (user_id) do nothing;

  return new;
end;
$$;

-- ===========================================================================
-- 2) AI rate limit (server-side, per user)
-- ===========================================================================

create table if not exists public.ai_request_log (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now()
);

create index if not exists idx_ai_request_log_user_created
  on public.ai_request_log (user_id, created_at desc);

alter table public.ai_request_log enable row level security;
revoke all on table public.ai_request_log from public, anon, authenticated;
grant select, delete on table public.ai_request_log to service_role;

comment on table public.ai_request_log is
  'One row per consumed AI request. Written only by consume_ai_rate_limit() '
  '(service-role RPC); clients have no access. Rows older than 2 days are '
  'deleted opportunistically by the RPC.';

-- Atomically checks the per-minute and per-day sliding windows and, when
-- allowed, records the request in the same transaction. The advisory lock
-- serializes concurrent calls for one user so parallel requests cannot
-- both slip under the cap. Limits are clamped regardless of caller input.
create or replace function public.consume_ai_rate_limit(
  p_user_id uuid,
  p_limit_per_minute int default 10,
  p_limit_per_day int default 200
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_per_minute int := least(greatest(coalesce(p_limit_per_minute, 10), 1), 100);
  v_per_day    int := least(greatest(coalesce(p_limit_per_day, 200), 1), 10000);
  v_now        timestamptz := now();
  v_minute_count int := 0;
  v_day_count    int := 0;
  v_oldest       timestamptz;
  v_retry        int;
begin
  if p_user_id is null then
    raise exception 'user_required' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended('ai_rate_limit:' || p_user_id::text, 0));

  delete from public.ai_request_log
  where user_id = p_user_id
    and created_at < v_now - interval '2 days';

  select count(*) filter (where created_at > v_now - interval '1 minute'),
         count(*),
         min(created_at) filter (where created_at > v_now - interval '1 minute')
    into v_minute_count, v_day_count, v_oldest
  from public.ai_request_log
  where user_id = p_user_id
    and created_at > v_now - interval '1 day';

  if v_minute_count >= v_per_minute then
    v_retry := greatest(1, ceil(extract(epoch from
      (coalesce(v_oldest, v_now) + interval '1 minute' - v_now)))::int);
    return jsonb_build_object(
      'allowed', false,
      'retry_after_seconds', v_retry,
      'limit_per_minute', v_per_minute,
      'limit_per_day', v_per_day,
      'used_last_minute', v_minute_count,
      'used_last_day', v_day_count);
  end if;

  if v_day_count >= v_per_day then
    select min(created_at) into v_oldest
    from public.ai_request_log
    where user_id = p_user_id
      and created_at > v_now - interval '1 day';
    v_retry := greatest(1, ceil(extract(epoch from
      (coalesce(v_oldest, v_now) + interval '1 day' - v_now)))::int);
    return jsonb_build_object(
      'allowed', false,
      'retry_after_seconds', v_retry,
      'limit_per_minute', v_per_minute,
      'limit_per_day', v_per_day,
      'used_last_minute', v_minute_count,
      'used_last_day', v_day_count);
  end if;

  insert into public.ai_request_log (user_id) values (p_user_id);

  return jsonb_build_object(
    'allowed', true,
    'retry_after_seconds', 0,
    'limit_per_minute', v_per_minute,
    'limit_per_day', v_per_day,
    'used_last_minute', v_minute_count + 1,
    'used_last_day', v_day_count + 1);
end;
$$;

revoke execute on function public.consume_ai_rate_limit(uuid, int, int)
  from public, anon, authenticated;
grant execute on function public.consume_ai_rate_limit(uuid, int, int)
  to service_role;

-- ===========================================================================
-- 3) Interaction rate limit (posts / replies / messages)
--    Caps per user: posts 15/10min + 60/hour, replies 30/10min + 120/hour,
--    messages 60/10min + 300/hour. Only authenticated inserts of new row
--    ids with a fresh created_at count (see header for bulk-sync design).
--    Scheduled-post publishing (cron, no authenticated role) is exempt.
-- ===========================================================================

create table if not exists public.interaction_rate_events (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references auth.users (id) on delete cascade,
  kind       text not null check (kind in ('post', 'reply', 'message')),
  created_at timestamptz not null default now()
);

create index if not exists idx_interaction_rate_events_user_kind_created
  on public.interaction_rate_events (user_id, kind, created_at desc);

alter table public.interaction_rate_events enable row level security;
revoke all on table public.interaction_rate_events
  from public, anon, authenticated;
grant select, delete on table public.interaction_rate_events to service_role;

comment on table public.interaction_rate_events is
  'One row per rate-counted post/reply/message insert. Written only by the '
  'rate-limit triggers; clients have no access. Rows older than 2 days are '
  'deleted opportunistically by the trigger helper.';

create or replace function public.consume_interaction_rate_limit(
  p_kind text,
  p_user_id uuid,
  p_table text,
  p_row_id text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_limit_10m int;
  v_limit_1h  int;
  v_count_10m int := 0;
  v_count_1h  int := 0;
  v_exists    boolean;
begin
  case p_kind
    when 'post'    then v_limit_10m := 15; v_limit_1h := 60;
    when 'reply'   then v_limit_10m := 30; v_limit_1h := 120;
    when 'message' then v_limit_10m := 60; v_limit_1h := 300;
    else return;
  end case;
  if p_table not in ('posts', 'replies', 'messages') then
    return;
  end if;

  -- Bulk sync re-upserts every existing row on each push; BEFORE INSERT
  -- triggers fire for conflict rows too, so already-existing ids must not
  -- consume quota or a large account could never sync again.
  execute format(
    'select exists (select 1 from public.%I where id = $1)', p_table)
    into v_exists using p_row_id;
  if v_exists then
    return;
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(
      'interaction_rate:' || p_kind || ':' || p_user_id::text, 0));

  delete from public.interaction_rate_events
  where user_id = p_user_id
    and kind = p_kind
    and created_at < now() - interval '2 days';

  select count(*) filter (where created_at > now() - interval '10 minutes'),
         count(*)
    into v_count_10m, v_count_1h
  from public.interaction_rate_events
  where user_id = p_user_id
    and kind = p_kind
    and created_at > now() - interval '1 hour';

  if v_count_10m >= v_limit_10m or v_count_1h >= v_limit_1h then
    raise exception 'rate_limited'
      using errcode = 'P0001',
            hint = p_kind || ' limit is ' || v_limit_10m
                   || ' per 10 minutes and ' || v_limit_1h || ' per hour';
  end if;

  insert into public.interaction_rate_events (user_id, kind)
  values (p_user_id, p_kind);
end;
$$;

revoke execute on function
  public.consume_interaction_rate_limit(text, uuid, text, text)
  from public, anon, authenticated;
grant execute on function
  public.consume_interaction_rate_limit(text, uuid, text, text)
  to service_role;

create or replace function public.guard_post_rate_limit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') <> 'authenticated'
     or new.author_id is distinct from auth.uid()
     or new.created_at < now() - interval '1 hour' then
    return new;
  end if;
  perform public.consume_interaction_rate_limit(
    'post', new.author_id, 'posts', new.id);
  return new;
end;
$$;

create or replace function public.guard_reply_rate_limit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') <> 'authenticated'
     or new.author_id is distinct from auth.uid()
     or new.created_at < now() - interval '1 hour' then
    return new;
  end if;
  perform public.consume_interaction_rate_limit(
    'reply', new.author_id, 'replies', new.id);
  return new;
end;
$$;

create or replace function public.guard_message_rate_limit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') <> 'authenticated'
     or new.sender_id is distinct from auth.uid()
     or new.created_at < now() - interval '1 hour' then
    return new;
  end if;
  perform public.consume_interaction_rate_limit(
    'message', new.sender_id, 'messages', new.id);
  return new;
end;
$$;

revoke execute on function public.guard_post_rate_limit()
  from public, anon, authenticated;
revoke execute on function public.guard_reply_rate_limit()
  from public, anon, authenticated;
revoke execute on function public.guard_message_rate_limit()
  from public, anon, authenticated;

drop trigger if exists trg_posts_rate_limit on public.posts;
create trigger trg_posts_rate_limit
  before insert on public.posts
  for each row execute function public.guard_post_rate_limit();

drop trigger if exists trg_replies_rate_limit on public.replies;
create trigger trg_replies_rate_limit
  before insert on public.replies
  for each row execute function public.guard_reply_rate_limit();

drop trigger if exists trg_messages_rate_limit on public.messages;
create trigger trg_messages_rate_limit
  before insert on public.messages
  for each row execute function public.guard_message_rate_limit();

-- ===========================================================================
-- 4) Storage quota per user (avatars + covers + media)
-- ===========================================================================

create or replace function public.storage_quota_bytes()
returns bigint
language sql
immutable
set search_path = public
as $$ select 209715200::bigint $$;  -- 200MB

create or replace function public.storage_max_objects()
returns int
language sql
immutable
set search_path = public
as $$ select 2000 $$;

revoke execute on function public.storage_quota_bytes()
  from public, anon, authenticated;
revoke execute on function public.storage_max_objects()
  from public, anon, authenticated;
grant execute on function public.storage_quota_bytes() to service_role;
grant execute on function public.storage_max_objects() to service_role;

-- Ensure the buckets exist with per-file limits; never shrink an operator's
-- existing bucket settings (coalesce keeps whatever is already configured).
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
  file_size_limit = coalesce(storage.buckets.file_size_limit,
                             excluded.file_size_limit),
  allowed_mime_types = coalesce(storage.buckets.allowed_mime_types,
                                excluded.allowed_mime_types);

create or replace function public.storage_usage_for_user(p_user_id uuid)
returns table (total_bytes bigint, object_count bigint)
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(sum(
           case when (o.metadata ->> 'size') ~ '^[0-9]+$'
                then (o.metadata ->> 'size')::bigint
                when (o.metadata ->> 'contentLength') ~ '^[0-9]+$'
                then (o.metadata ->> 'contentLength')::bigint
                else 0 end), 0),
         count(*)
  from storage.objects as o
  where o.bucket_id in ('avatars', 'covers', 'media')
    and o.name like p_user_id::text || '/%';
$$;

revoke execute on function public.storage_usage_for_user(uuid)
  from public, anon, authenticated;
grant execute on function public.storage_usage_for_user(uuid)
  to service_role;

-- Own usage for a future settings UI; only ever returns the caller's numbers.
create or replace function public.my_storage_usage()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_used bigint;
  v_count bigint;
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  select total_bytes, object_count into v_used, v_count
  from public.storage_usage_for_user(v_uid);
  return jsonb_build_object(
    'used_bytes', coalesce(v_used, 0),
    'object_count', coalesce(v_count, 0),
    'quota_bytes', public.storage_quota_bytes(),
    'max_objects', public.storage_max_objects(),
    'remaining_bytes',
      greatest(0, public.storage_quota_bytes() - coalesce(v_used, 0)));
end;
$$;

revoke execute on function public.my_storage_usage() from public, anon;
grant execute on function public.my_storage_usage() to authenticated;

-- Quota + declared-MIME guard. Runs for every writer of these buckets;
-- service_role uploads are exempt from the quota (operator action) but not
-- from the bucket MIME/size checks. Existing objects are never modified:
-- an update that does not grow the object always passes, even when the
-- owner is already over quota, so avatars/covers stay replaceable.
create or replace function public.guard_storage_quota()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_mime text;
  v_allowed text[];
  v_bucket_limit bigint;
  v_new_size bigint;
  v_old_size bigint;
  v_folder text;
  v_uid uuid;
  v_used bigint;
  v_count bigint;
begin
  if new.bucket_id not in ('avatars', 'covers', 'media') then
    return new;
  end if;

  v_mime := lower(coalesce(new.metadata ->> 'mimetype',
                           new.metadata ->> 'contentType', ''));
  select b.allowed_mime_types, b.file_size_limit
    into v_allowed, v_bucket_limit
  from storage.buckets as b
  where b.id = new.bucket_id;

  if v_mime <> '' and v_allowed is not null
     and not (v_mime = any (v_allowed)) then
    raise exception 'storage_mime_not_allowed' using errcode = '22023';
  end if;

  v_new_size := case
    when (new.metadata ->> 'size') ~ '^[0-9]+$'
      then (new.metadata ->> 'size')::bigint
    when (new.metadata ->> 'contentLength') ~ '^[0-9]+$'
      then (new.metadata ->> 'contentLength')::bigint
    else null end;

  if v_new_size is not null and v_bucket_limit is not null
     and v_new_size > v_bucket_limit then
    raise exception 'storage_file_too_large' using errcode = '22023';
  end if;

  if coalesce(auth.role(), '') = 'service_role' then
    return new;
  end if;

  v_folder := (storage.foldername(new.name))[1];
  if v_folder is null
     or v_folder !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then
    -- RLS already restricts authenticated writers to their own uuid folder;
    -- anything else here is an operator/direct-SQL write.
    return new;
  end if;
  v_uid := v_folder::uuid;

  if tg_op = 'UPDATE' then
    v_old_size := case
      when (old.metadata ->> 'size') ~ '^[0-9]+$'
        then (old.metadata ->> 'size')::bigint
      when (old.metadata ->> 'contentLength') ~ '^[0-9]+$'
        then (old.metadata ->> 'contentLength')::bigint
      else null end;
    if v_new_size is not null and v_old_size is not null
       and v_new_size <= v_old_size then
      return new;
    end if;
  end if;

  -- Serialize quota checks per user so parallel uploads cannot both pass
  -- against the same pre-upload total.
  perform pg_advisory_xact_lock(
    hashtextextended('storage_quota:' || v_uid::text, 0));

  select total_bytes, object_count into v_used, v_count
  from public.storage_usage_for_user(v_uid);

  if tg_op = 'UPDATE'
     and old.bucket_id in ('avatars', 'covers', 'media')
     and (storage.foldername(old.name))[1] = v_folder then
    v_used := greatest(0, coalesce(v_used, 0) - coalesce(v_old_size, 0));
    v_count := greatest(0, coalesce(v_count, 0) - 1);
  end if;

  if coalesce(v_count, 0) + 1 > public.storage_max_objects() then
    raise exception 'storage_object_limit_exceeded'
      using errcode = 'P0001',
            hint = 'max ' || public.storage_max_objects()
                   || ' objects per user';
  end if;

  if v_new_size is not null
     and coalesce(v_used, 0) + v_new_size > public.storage_quota_bytes() then
    raise exception 'storage_quota_exceeded'
      using errcode = 'P0001',
            hint = 'quota is ' || public.storage_quota_bytes()
                   || ' bytes per user across avatars/covers/media';
  end if;

  return new;
end;
$$;

revoke execute on function public.guard_storage_quota()
  from public, anon, authenticated;

drop trigger if exists trg_storage_objects_quota_guard on storage.objects;
create trigger trg_storage_objects_quota_guard
  before insert or update on storage.objects
  for each row execute function public.guard_storage_quota();
