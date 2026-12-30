-- Moderation backend: roles, reports, audit log, hidden posts, suspended profiles.
-- Ordinary users can create/read only their own reports. Moderators act via RPC.

alter table public.profiles
  add column if not exists suspended_at timestamptz,
  add column if not exists suspension_reason text
    check (suspension_reason is null or char_length(suspension_reason) <= 500);

alter table public.posts
  add column if not exists moderation_hidden_at timestamptz,
  add column if not exists moderation_reason text
    check (moderation_reason is null or char_length(moderation_reason) <= 500);

alter table public.replies
  add column if not exists moderation_hidden_at timestamptz,
  add column if not exists moderation_reason text
    check (moderation_reason is null or char_length(moderation_reason) <= 500);

create table if not exists public.user_roles (
  user_id uuid not null references public.profiles (id) on delete cascade,
  role text not null check (role in ('admin', 'moderator')),
  created_at timestamptz not null default now(),
  created_by uuid references public.profiles (id) on delete set null,
  primary key (user_id, role)
);

create table if not exists public.content_reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references public.profiles (id) on delete cascade,
  post_id text not null references public.posts (id) on delete cascade,
  reported_user_id uuid not null references public.profiles (id) on delete cascade,
  reason text not null check (char_length(reason) between 1 and 120),
  details text not null default '' check (char_length(details) <= 1000),
  status text not null default 'open'
    check (status in ('open', 'reviewing', 'resolved', 'dismissed')),
  resolution_action text
    check (resolution_action is null or resolution_action in
      ('dismiss', 'resolve', 'hide_post', 'remove_post', 'restore_post',
       'suspend_profile', 'unsuspend_profile')),
  resolved_by uuid references public.profiles (id) on delete set null,
  resolved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (reporter_id <> reported_user_id)
);

create unique index if not exists idx_content_reports_one_open_per_reporter_post
  on public.content_reports (reporter_id, post_id)
  where status in ('open', 'reviewing');
create index if not exists idx_content_reports_queue
  on public.content_reports (status, created_at desc);
create index if not exists idx_content_reports_reported_user
  on public.content_reports (reported_user_id, created_at desc);

create table if not exists public.moderation_actions (
  id uuid primary key default gen_random_uuid(),
  moderator_id uuid references public.profiles (id) on delete set null,
  report_id uuid references public.content_reports (id) on delete set null,
  action text not null check (char_length(action) between 1 and 80),
  target_post_id text references public.posts (id) on delete set null,
  target_user_id uuid references public.profiles (id) on delete set null,
  reason text not null default '' check (char_length(reason) <= 500),
  created_at timestamptz not null default now()
);
create index if not exists idx_moderation_actions_created
  on public.moderation_actions (created_at desc);

drop trigger if exists trg_content_reports_updated_at on public.content_reports;
create trigger trg_content_reports_updated_at
  before update on public.content_reports
  for each row execute function public.set_updated_at();

create or replace function public.is_moderator(p_user_id uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select p_user_id is not null and exists (
    select 1 from public.user_roles
    where user_id = p_user_id and role in ('admin', 'moderator')
  );
$$;
revoke execute on function public.is_moderator(uuid) from public, anon;
grant execute on function public.is_moderator(uuid) to anon, authenticated; -- RLS policies call this for public reads; it returns only a boolean

-- Clients must not grant themselves Premium or clear/change suspension.
create or replace function public.guard_profile_privileged_fields()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.premium is distinct from old.premium
     and coalesce(auth.role(), '') <> 'service_role'
     and current_user not in ('postgres', 'service_role', 'supabase_admin') then
    new.premium := old.premium;
  end if;
  if (new.suspended_at is distinct from old.suspended_at
      or new.suspension_reason is distinct from old.suspension_reason)
     and coalesce(auth.role(), '') <> 'service_role'
     and current_user not in ('postgres', 'service_role', 'supabase_admin')
     and not public.is_moderator(auth.uid()) then
    new.suspended_at := old.suspended_at;
    new.suspension_reason := old.suspension_reason;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_profiles_guard_premium on public.profiles;
drop trigger if exists trg_profiles_guard_privileged on public.profiles;
create trigger trg_profiles_guard_privileged
  before update on public.profiles
  for each row execute function public.guard_profile_privileged_fields();

create or replace function public.guard_post_moderation_fields()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if (new.moderation_hidden_at is distinct from old.moderation_hidden_at
      or new.moderation_reason is distinct from old.moderation_reason)
     and coalesce(auth.role(), '') <> 'service_role'
     and current_user not in ('postgres', 'service_role', 'supabase_admin')
     and not public.is_moderator(auth.uid()) then
    new.moderation_hidden_at := old.moderation_hidden_at;
    new.moderation_reason := old.moderation_reason;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_posts_guard_moderation on public.posts;
create trigger trg_posts_guard_moderation
  before update on public.posts
  for each row execute function public.guard_post_moderation_fields();
drop trigger if exists trg_replies_guard_moderation on public.replies;
create trigger trg_replies_guard_moderation
  before update on public.replies
  for each row execute function public.guard_post_moderation_fields();

alter table public.user_roles enable row level security;
alter table public.content_reports enable row level security;
alter table public.moderation_actions enable row level security;

drop policy if exists "user_roles_select_own_or_moderator" on public.user_roles;
create policy "user_roles_select_own_or_moderator" on public.user_roles
  for select to authenticated
  using (user_id = auth.uid() or public.is_moderator(auth.uid()));

drop policy if exists "content_reports_select_own_or_moderator" on public.content_reports;
create policy "content_reports_select_own_or_moderator" on public.content_reports
  for select to authenticated
  using (reporter_id = auth.uid() or public.is_moderator(auth.uid()));

drop policy if exists "content_reports_insert_own" on public.content_reports;
create policy "content_reports_insert_own" on public.content_reports
  for insert to authenticated
  with check (
    reporter_id = auth.uid()
    and exists (
      select 1 from public.posts p
      where p.id = post_id
        and p.author_id = reported_user_id
        and p.author_id <> auth.uid()
        and p.deleted_at is null
    )
  );
-- No client UPDATE/DELETE policy for reports: use moderate_report() RPC.

drop policy if exists "moderation_actions_select_moderator" on public.moderation_actions;
create policy "moderation_actions_select_moderator" on public.moderation_actions
  for select to authenticated
  using (public.is_moderator(auth.uid()));

revoke all on table public.user_roles from anon, authenticated;
revoke all on table public.content_reports from anon, authenticated;
revoke all on table public.moderation_actions from anon, authenticated;
grant select on table public.user_roles to authenticated;
grant select, insert on table public.content_reports to authenticated;
grant select on table public.moderation_actions to authenticated;

-- Hidden/suspended content is not public. Author and moderators can still see it.
drop policy if exists "posts_select_public" on public.posts;
create policy "posts_select_public" on public.posts
  for select to anon, authenticated
  using (
    author_id = auth.uid()
    or public.is_moderator(auth.uid())
    or (
      deleted_at is null
      and moderation_hidden_at is null
      and not exists (
        select 1 from public.profiles pr
        where pr.id = author_id and pr.suspended_at is not null
      )
    )
  );

drop policy if exists "replies_select_public" on public.replies;
create policy "replies_select_public" on public.replies
  for select to anon, authenticated
  using (
    author_id = auth.uid()
    or public.is_moderator(auth.uid())
    or (
      deleted_at is null
      and moderation_hidden_at is null
      and not exists (
        select 1 from public.profiles pr
        where pr.id = author_id and pr.suspended_at is not null
      )
      and exists (
        select 1 from public.posts p
        where p.id = post_id and p.deleted_at is null and p.moderation_hidden_at is null
      )
    )
  );

-- Suspended profiles cannot create new public/interaction content.
drop policy if exists "posts_insert_own" on public.posts;
create policy "posts_insert_own" on public.posts
  for insert to authenticated
  with check (
    author_id = auth.uid()
    and exists (select 1 from public.profiles pr where pr.id = auth.uid() and pr.suspended_at is null)
  );
drop policy if exists "replies_insert_own" on public.replies;
create policy "replies_insert_own" on public.replies
  for insert to authenticated
  with check (
    author_id = auth.uid()
    and exists (select 1 from public.profiles pr where pr.id = auth.uid() and pr.suspended_at is null)
  );
drop policy if exists "scheduled_insert_own" on public.scheduled_posts;
create policy "scheduled_insert_own" on public.scheduled_posts
  for insert to authenticated
  with check (
    user_id = auth.uid()
    and exists (select 1 from public.profiles pr where pr.id = auth.uid() and pr.suspended_at is null)
  );
drop policy if exists "messages_insert_sender" on public.messages;
create policy "messages_insert_sender" on public.messages
  for insert to authenticated
  with check (
    sender_id = auth.uid()
    and exists (select 1 from public.profiles pr where pr.id = auth.uid() and pr.suspended_at is null)
    and exists (
      select 1 from public.conversations c
      where c.id = conversation_id
        and auth.uid() in (c.participant_low, c.participant_high)
    )
  );

create or replace function public.submit_content_report(
  p_post_id text,
  p_reason text,
  p_details text default ''
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_reporter uuid := auth.uid();
  v_author uuid;
  v_id uuid;
begin
  if v_reporter is null then
    raise exception 'authentication required' using errcode = '42501';
  end if;
  select author_id into v_author
  from public.posts
  where id = p_post_id and deleted_at is null;
  if v_author is null then
    raise exception 'post not found' using errcode = 'P0002';
  end if;
  if v_author = v_reporter then
    raise exception 'cannot report your own post' using errcode = '22023';
  end if;

  select id into v_id
  from public.content_reports
  where reporter_id = v_reporter and post_id = p_post_id
    and status in ('open', 'reviewing')
  order by created_at desc
  limit 1;
  if v_id is not null then
    return v_id;
  end if;

  insert into public.content_reports
    (reporter_id, post_id, reported_user_id, reason, details)
  values
    (v_reporter, p_post_id, v_author, left(trim(coalesce(p_reason, 'อื่น ๆ')), 120),
     left(coalesce(p_details, ''), 1000))
  returning id into v_id;
  return v_id;
end;
$$;
revoke execute on function public.submit_content_report(text, text, text) from public, anon;
grant execute on function public.submit_content_report(text, text, text) to authenticated;

create or replace function public.moderate_report(
  p_report_id uuid,
  p_action text,
  p_reason text default ''
)
returns public.content_reports
language plpgsql
security definer
set search_path = public
as $$
declare
  v_moderator uuid := auth.uid();
  v_report public.content_reports;
  v_reason text := left(coalesce(p_reason, ''), 500);
begin
  if not public.is_moderator(v_moderator) then
    raise exception 'moderator role required' using errcode = '42501';
  end if;
  if p_action not in ('dismiss', 'resolve', 'hide_post', 'remove_post',
                      'restore_post', 'suspend_profile', 'unsuspend_profile') then
    raise exception 'unknown moderation action' using errcode = '22023';
  end if;

  select * into v_report
  from public.content_reports
  where id = p_report_id
  for update;
  if not found then
    raise exception 'report not found' using errcode = 'P0002';
  end if;

  if p_action = 'hide_post' then
    update public.posts
    set moderation_hidden_at = now(), moderation_reason = nullif(v_reason, '')
    where id = v_report.post_id;
  elsif p_action = 'remove_post' then
    update public.posts
    set deleted_at = coalesce(deleted_at, now()),
        moderation_hidden_at = coalesce(moderation_hidden_at, now()),
        moderation_reason = nullif(v_reason, '')
    where id = v_report.post_id;
  elsif p_action = 'restore_post' then
    update public.posts
    set deleted_at = null, moderation_hidden_at = null, moderation_reason = null
    where id = v_report.post_id;
  elsif p_action = 'suspend_profile' then
    update public.profiles
    set suspended_at = coalesce(suspended_at, now()),
        suspension_reason = nullif(v_reason, '')
    where id = v_report.reported_user_id;
  elsif p_action = 'unsuspend_profile' then
    update public.profiles
    set suspended_at = null, suspension_reason = null
    where id = v_report.reported_user_id;
  end if;

  update public.content_reports
  set status = case when p_action = 'dismiss' then 'dismissed' else 'resolved' end,
      resolution_action = p_action,
      resolved_by = v_moderator,
      resolved_at = now()
  where id = p_report_id
  returning * into v_report;

  insert into public.moderation_actions
    (moderator_id, report_id, action, target_post_id, target_user_id, reason)
  values
    (v_moderator, p_report_id, p_action, v_report.post_id,
     v_report.reported_user_id, v_reason);

  return v_report;
end;
$$;
revoke execute on function public.moderate_report(uuid, text, text) from public, anon;
grant execute on function public.moderate_report(uuid, text, text) to authenticated;

-- Realtime for the admin queue (RLS still filters rows).
do $$
declare t text;
begin
  foreach t in array array['content_reports', 'user_roles', 'moderation_actions'] loop
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t
    ) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end;
$$;
