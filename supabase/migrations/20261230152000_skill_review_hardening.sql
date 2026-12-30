-- Hardening from the 2026-12-30 skill review round
-- (systematic-debugging / webapp-testing / security-review /
--  supabase-postgres-best-practices / verification-before-completion).
-- Forward-only migration: do not re-apply older migrations over this one.

-- ---------------------------------------------------------------------------
-- 1) Atomic Premium grants (manual + Stripe PromptPay) and webhook claiming.
--    Previously grant + mark-paid were separate requests, so a retry or a
--    concurrent duplicate could add +30 days twice or consume a slip/voucher
--    without granting entitlement.
-- ---------------------------------------------------------------------------

create or replace function public.grant_manual_entitlement(p_payment_id uuid)
returns timestamptz
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid;
  v_method text;
  v_granted timestamptz;
  v_until timestamptz;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'service role required' using errcode = '42501';
  end if;
  select user_id, method, entitlement_granted_at
    into v_user, v_method, v_granted
    from public.premium_manual_payments
   where id = p_payment_id
   for update;
  if not found then
    raise exception 'payment_not_found' using errcode = 'P0002';
  end if;
  if v_granted is not null then
    select valid_until into v_until
      from public.premium_entitlements where user_id = v_user;
    return v_until;
  end if;
  insert into public.premium_entitlements
    (user_id, status, source, valid_until, last_event_id, updated_at)
  values
    (v_user, 'active', v_method, now() + interval '30 days',
     p_payment_id::text, now())
  on conflict (user_id) do update
    set status = 'active',
        source = excluded.source,
        valid_until = greatest(now(),
                        coalesce(public.premium_entitlements.valid_until, now()))
                      + interval '30 days',
        last_event_id = excluded.last_event_id,
        updated_at = now()
  returning valid_until into v_until;
  update public.premium_manual_payments
     set status = 'verified',
         entitlement_granted_at = now(),
         verified_at = coalesce(verified_at, now()),
         updated_at = now()
   where id = p_payment_id;
  perform public.refresh_premium_profile(v_user);
  return v_until;
end;
$$;
revoke execute on function public.grant_manual_entitlement(uuid)
  from public, anon, authenticated;
grant execute on function public.grant_manual_entitlement(uuid) to service_role;

create or replace function public.claim_payment_event(
  p_event_id text,
  p_type text,
  p_livemode boolean,
  p_object_id text
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_status text;
  v_updated timestamptz;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'service role required' using errcode = '42501';
  end if;
  insert into public.payment_events
    (stripe_event_id, event_type, livemode, stripe_object_id, processing_status)
  values (p_event_id, p_type, p_livemode, p_object_id, 'processing')
  on conflict (stripe_event_id) do nothing;
  if found then
    return 'claimed';
  end if;
  select processing_status, updated_at into v_status, v_updated
    from public.payment_events
   where stripe_event_id = p_event_id
   for update;
  if v_status in ('processed', 'ignored') then
    return 'duplicate';
  end if;
  if v_status = 'processing' and v_updated > now() - interval '5 minutes' then
    return 'busy';
  end if;
  update public.payment_events
     set processing_status = 'processing',
         attempts = attempts + 1,
         error_message = null,
         updated_at = now()
   where stripe_event_id = p_event_id;
  return 'claimed';
end;
$$;
revoke execute on function public.claim_payment_event(text, text, boolean, text)
  from public, anon, authenticated;
grant execute on function public.claim_payment_event(text, text, boolean, text)
  to service_role;

create or replace function public.grant_promptpay_entitlement(
  p_session_id text,
  p_user_id uuid,
  p_customer_id text,
  p_event_id text,
  p_amount_total bigint,
  p_currency text,
  p_payment_intent_id text,
  p_status text,
  p_payment_status text
)
returns timestamptz
language plpgsql
security definer
set search_path = public
as $$
declare
  v_granted timestamptz;
  v_until timestamptz;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'service role required' using errcode = '42501';
  end if;
  insert into public.premium_checkout_sessions
    (stripe_checkout_session_id, user_id, stripe_customer_id, plan, status,
     payment_status, amount_total, currency, stripe_payment_intent_id, updated_at)
  values
    (p_session_id, p_user_id, p_customer_id, 'promptpay_30d',
     coalesce(p_status, 'complete'), p_payment_status, p_amount_total,
     coalesce(p_currency, 'thb'), p_payment_intent_id, now())
  on conflict (stripe_checkout_session_id) do nothing;

  select entitlement_granted_at into v_granted
    from public.premium_checkout_sessions
   where stripe_checkout_session_id = p_session_id
   for update;
  if v_granted is not null then
    select valid_until into v_until
      from public.premium_entitlements where user_id = p_user_id;
    return v_until;
  end if;

  insert into public.premium_entitlements
    (user_id, status, source, valid_until, stripe_customer_id,
     last_event_id, updated_at)
  values
    (p_user_id, 'active', 'stripe_promptpay', now() + interval '30 days',
     p_customer_id, p_event_id, now())
  on conflict (user_id) do update
    set status = 'active',
        source = 'stripe_promptpay',
        valid_until = greatest(now(),
                        coalesce(public.premium_entitlements.valid_until, now()))
                      + interval '30 days',
        stripe_customer_id = excluded.stripe_customer_id,
        cancel_at_period_end = false,
        last_event_id = excluded.last_event_id,
        updated_at = now()
  returning valid_until into v_until;

  update public.premium_checkout_sessions
     set status = coalesce(p_status, status),
         payment_status = p_payment_status,
         amount_total = coalesce(p_amount_total, amount_total),
         currency = coalesce(p_currency, currency),
         stripe_payment_intent_id =
           coalesce(p_payment_intent_id, stripe_payment_intent_id),
         entitlement_granted_at = now(),
         updated_at = now()
   where stripe_checkout_session_id = p_session_id;
  perform public.refresh_premium_profile(p_user_id);
  return v_until;
end;
$$;
revoke execute on function public.grant_promptpay_entitlement(
  text, uuid, text, text, bigint, text, text, text, text)
  from public, anon, authenticated;
grant execute on function public.grant_promptpay_entitlement(
  text, uuid, text, text, bigint, text, text, text, text)
  to service_role;

-- ---------------------------------------------------------------------------
-- 2) RLS performance: evaluate auth.uid()/is_moderator once per query
--    (InitPlan) instead of once per scanned row on the public feed policies.
-- ---------------------------------------------------------------------------

drop policy if exists "posts_select_public" on public.posts;
create policy "posts_select_public" on public.posts
  for select to anon, authenticated
  using (
    author_id = (select auth.uid())
    or (select public.is_moderator((select auth.uid())))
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
    author_id = (select auth.uid())
    or (select public.is_moderator((select auth.uid())))
    or (
      deleted_at is null
      and moderation_hidden_at is null
      and not exists (
        select 1 from public.profiles pr
        where pr.id = author_id and pr.suspended_at is not null
      )
      and exists (
        select 1 from public.posts p
        where p.id = post_id and p.deleted_at is null
          and p.moderation_hidden_at is null
      )
    )
  );

-- Restore the recipient-must-be-a-participant check that the moderation
-- migration dropped from messages_insert_sender.
drop policy if exists "messages_insert_sender" on public.messages;
create policy "messages_insert_sender" on public.messages
  for insert to authenticated
  with check (
    sender_id = (select auth.uid())
    and exists (
      select 1 from public.profiles pr
      where pr.id = (select auth.uid()) and pr.suspended_at is null
    )
    and exists (
      select 1 from public.conversations c
      where c.id = conversation_id
        and sender_id in (c.participant_low, c.participant_high)
        and recipient_id in (c.participant_low, c.participant_high)
    )
  );

-- ---------------------------------------------------------------------------
-- 3) Guard triggers: RLS limits rows, not columns. Clients must not rewrite
--    identity/ownership/server-owned columns through table-level UPDATE.
--    Server paths (service_role, cron, security-definer RPCs running as the
--    owner) are unaffected because auth.role() is not 'authenticated' there;
--    values are silently reverted instead of raising so bulk upserts that
--    echo unchanged columns keep working.
-- ---------------------------------------------------------------------------

create or replace function public.guard_message_columns()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') = 'authenticated' then
    new.conversation_id := old.conversation_id;
    new.sender_id := old.sender_id;
    new.recipient_id := old.recipient_id;
    new.created_at := old.created_at;
    if (select auth.uid()) is distinct from old.sender_id then
      new.body := old.body;
      new.media := old.media;
      new.deleted_at := old.deleted_at;
    end if;
    if (select auth.uid()) is distinct from old.recipient_id then
      new.read_at := old.read_at;
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_guard_message_columns on public.messages;
create trigger trg_guard_message_columns
  before update on public.messages
  for each row execute function public.guard_message_columns();

create or replace function public.guard_notification_columns()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') = 'authenticated' then
    new.user_id := old.user_id;
    new.actor_id := old.actor_id;
    new.actor_handle := old.actor_handle;
    new.type := old.type;
    new.text := old.text;
    new.post_id := old.post_id;
    new.created_at := old.created_at;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_guard_notification_columns on public.notifications;
create trigger trg_guard_notification_columns
  before update on public.notifications
  for each row execute function public.guard_notification_columns();

create or replace function public.guard_scheduled_columns()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') = 'authenticated' then
    new.user_id := old.user_id;
    new.created_at := old.created_at;
    if old.published_at is not null then
      new.published_at := old.published_at;
      new.published_post_id := old.published_post_id;
    end if;
    new.publish_attempts := old.publish_attempts;
    new.last_error := old.last_error;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_guard_scheduled_columns on public.scheduled_posts;
create trigger trg_guard_scheduled_columns
  before update on public.scheduled_posts
  for each row execute function public.guard_scheduled_columns();

create or replace function public.guard_post_identity_columns()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') = 'authenticated' then
    new.author_id := old.author_id;
    new.author_handle := old.author_handle;
    new.created_at := old.created_at;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_guard_post_identity_columns on public.posts;
create trigger trg_guard_post_identity_columns
  before update on public.posts
  for each row execute function public.guard_post_identity_columns();
drop trigger if exists trg_guard_reply_identity_columns on public.replies;
create trigger trg_guard_reply_identity_columns
  before update on public.replies
  for each row execute function public.guard_post_identity_columns();

create or replace function public.guard_conversation_participants()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') = 'authenticated' then
    new.participant_low := old.participant_low;
    new.participant_high := old.participant_high;
    new.created_at := old.created_at;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_guard_conversation_participants
  on public.conversations;
create trigger trg_guard_conversation_participants
  before update on public.conversations
  for each row execute function public.guard_conversation_participants();

-- ---------------------------------------------------------------------------
-- 4) Report submission race: concurrent duplicate reports return the existing
--    open report instead of raising unique_violation.
-- ---------------------------------------------------------------------------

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

  insert into public.content_reports
    (reporter_id, post_id, reported_user_id, reason, details)
  values
    (v_reporter, p_post_id, v_author, left(trim(coalesce(p_reason, 'อื่น ๆ')), 120),
     left(coalesce(p_details, ''), 1000))
  on conflict (reporter_id, post_id) where status in ('open', 'reviewing')
  do update set updated_at = now()
  returning id into v_id;
  return v_id;
end;
$$;
revoke execute on function public.submit_content_report(text, text, text)
  from public, anon;
grant execute on function public.submit_content_report(text, text, text)
  to authenticated;

-- ---------------------------------------------------------------------------
-- 5) Push outbox: cap attempts on the stale-processing reclaim branch too,
--    so a repeatedly dying worker cannot loop a row forever.
-- ---------------------------------------------------------------------------

create or replace function public.claim_push_outbox(
  p_limit int default 50,
  p_notification_id uuid default null
)
returns setof public.push_outbox
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'service role required' using errcode = '42501';
  end if;
  return query
  with candidates as (
    select o.id
    from public.push_outbox o
    where (p_notification_id is null or o.notification_id = p_notification_id)
      and (
        o.status = 'pending'
        or (o.status = 'failed' and o.attempts < 5
            and (o.next_attempt_at is null or o.next_attempt_at <= now()))
        or (o.status = 'processing' and o.attempts < 5
            and coalesce(o.claimed_at, o.created_at) < now() - interval '10 minutes')
      )
    order by o.created_at asc
    limit greatest(1, least(coalesce(p_limit, 50), 200))
    for update skip locked
  )
  update public.push_outbox o
  set status = 'processing',
      attempts = o.attempts + 1,
      claimed_at = now(),
      next_attempt_at = null
  from candidates c
  where o.id = c.id
  returning o.*;
end;
$$;
revoke execute on function public.claim_push_outbox(int, uuid)
  from public, anon, authenticated;
grant execute on function public.claim_push_outbox(int, uuid) to service_role;

-- ---------------------------------------------------------------------------
-- 6) Scheduled cron: failed rows must count attempts and eventually stop
--    blocking the head of the queue. The attempts increment used to live
--    inside the per-row exception block, so it rolled back on every failure.
-- ---------------------------------------------------------------------------

alter table public.scheduled_posts
  add column if not exists next_attempt_at timestamptz,
  add column if not exists dead_letter_at timestamptz;
create unique index if not exists idx_scheduled_published_post
  on public.scheduled_posts (published_post_id)
  where published_post_id is not null;

create or replace function public.publish_due_scheduled_posts(p_limit int default 100)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  v_published int := 0;
  v_media jsonb;
  v_poll jsonb;
  v_quote_id text;
  v_community_id text;
  v_reply_permission text;
  v_existing_author uuid;
  v_duration_ms bigint;
  v_attempts int;
begin
  for r in
    select s.id, s.user_id, s.payload, s.publish_at, s.publish_attempts,
           pr.handle as author_handle
    from public.scheduled_posts s
    join public.profiles pr on pr.id = s.user_id
    where s.published_at is null
      and s.dead_letter_at is null
      and s.publish_attempts < 10
      and (s.next_attempt_at is null or s.next_attempt_at <= now())
      and s.publish_at <= now()
      and pr.suspended_at is null
    order by s.publish_at asc, s.created_at asc
    limit greatest(1, least(coalesce(p_limit, 100), 500))
    for update of s skip locked
  loop
    v_attempts := r.publish_attempts + 1;
    begin
      if jsonb_typeof(r.payload -> 'mediaList') = 'array'
         and jsonb_array_length(r.payload -> 'mediaList') > 0 then
        v_media := r.payload -> 'mediaList';
      elsif jsonb_typeof(r.payload -> 'media') = 'object' then
        v_media := jsonb_build_array(r.payload -> 'media');
      else
        v_media := '[]'::jsonb;
      end if;

      v_poll := null;
      if jsonb_typeof(r.payload -> 'poll') = 'object'
         and jsonb_typeof(r.payload #> '{poll,options}') = 'array'
         and jsonb_array_length(r.payload #> '{poll,options}') >= 2 then
        v_duration_ms := coalesce(
          nullif(r.payload #>> '{poll,durationMs}', '')::bigint,
          86400000
        );
        v_duration_ms := greatest(60000, least(v_duration_ms, 2592000000));
        select jsonb_build_object(
          'options', coalesce(jsonb_agg(
            jsonb_build_object('text', left(
              case when jsonb_typeof(opt) = 'object'
                   then coalesce(opt ->> 'text', '')
                   else trim(both '"' from opt::text) end,
              100))), '[]'::jsonb),
          'endsAt', floor(extract(epoch from (now() + (v_duration_ms || ' milliseconds')::interval)) * 1000),
          'durationMs', v_duration_ms
        ) into v_poll
        from jsonb_array_elements(r.payload #> '{poll,options}') as opt;
      end if;

      v_quote_id := nullif(r.payload ->> 'quoteId', '');
      if v_quote_id is not null and not exists (
        select 1 from public.posts q
        where q.id = v_quote_id and q.deleted_at is null
          and q.moderation_hidden_at is null
      ) then
        v_quote_id := null;
      end if;

      v_community_id := nullif(r.payload ->> 'communityId', '');
      if v_community_id is not null and not exists (
        select 1 from public.communities c where c.id = v_community_id
      ) then
        v_community_id := null;
      end if;

      v_reply_permission := coalesce(nullif(r.payload ->> 'replyTo', ''), 'everyone');
      if v_reply_permission not in ('everyone', 'following', 'mentioned') then
        v_reply_permission := 'everyone';
      end if;

      insert into public.posts (
        id, author_id, author_handle, body, media, poll, location,
        quote_post_id, community_id, reply_permission, view_count, created_at
      ) values (
        r.id,
        r.user_id,
        r.author_handle,
        left(coalesce(r.payload ->> 'text', ''), 4000),
        v_media,
        v_poll,
        left(coalesce(r.payload ->> 'location', ''), 100),
        v_quote_id,
        v_community_id,
        v_reply_permission,
        0,
        now()
      )
      on conflict (id) do nothing;

      select author_id into v_existing_author from public.posts where id = r.id;
      if v_existing_author is distinct from r.user_id then
        update public.scheduled_posts
        set published_at = now(),
            published_post_id = null,
            publish_attempts = v_attempts,
            last_error = 'post id already belongs to another author'
        where id = r.id;
        continue;
      end if;

      update public.scheduled_posts
      set published_at = now(), published_post_id = r.id,
          publish_attempts = v_attempts, last_error = null
      where id = r.id and published_at is null;

      insert into public.notifications (user_id, actor_id, actor_handle, type, text, post_id)
      values (r.user_id, null, null, 'system',
              'โพสต์ที่ตั้งเวลาไว้เผยแพร่แล้ว', r.id);

      v_published := v_published + 1;
    exception when others then
      update public.scheduled_posts
      set publish_attempts = v_attempts,
          last_error = left(sqlerrm, 500),
          next_attempt_at = now() + make_interval(
            mins => least(60, power(2, least(v_attempts, 6))::int)),
          dead_letter_at = case when v_attempts >= 10 then now() end
      where id = r.id;
    end;
  end loop;
  return v_published;
end;
$$;
revoke execute on function public.publish_due_scheduled_posts(int)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 7) Indexes for the queries the client and cron actually run, plus FK
--    indexes so cascades do not seq-scan. Tables are still small, so plain
--    CREATE INDEX inside the migration transaction is acceptable here.
-- ---------------------------------------------------------------------------

create index if not exists idx_posts_visible_feed
  on public.posts (created_at desc, id desc)
  where deleted_at is null and moderation_hidden_at is null;
create index if not exists idx_profiles_suspended
  on public.profiles (id) where suspended_at is not null;
create index if not exists idx_replies_author_created
  on public.replies (author_id, created_at desc);
create index if not exists idx_notifications_actor
  on public.notifications (actor_id);
create index if not exists idx_notifications_post
  on public.notifications (post_id) where post_id is not null;
create index if not exists idx_messages_sender_created
  on public.messages (sender_id, created_at desc);
create index if not exists idx_messages_recipient_created
  on public.messages (recipient_id, created_at desc);
create index if not exists idx_conversations_low_updated
  on public.conversations (participant_low, updated_at desc);
create index if not exists idx_conversations_high_updated
  on public.conversations (participant_high, updated_at desc);
create index if not exists idx_scheduled_user
  on public.scheduled_posts (user_id, publish_at);
create index if not exists idx_content_reports_reporter_created
  on public.content_reports (reporter_id, created_at desc);
create index if not exists idx_content_reports_post
  on public.content_reports (post_id);
create index if not exists idx_moderation_actions_report
  on public.moderation_actions (report_id, created_at desc);
create index if not exists idx_moderation_actions_target_user
  on public.moderation_actions (target_user_id, created_at desc);
create index if not exists idx_push_outbox_user
  on public.push_outbox (user_id, created_at desc);
create index if not exists idx_premium_entitlements_expiry
  on public.premium_entitlements (valid_until)
  where status in ('active', 'trialing', 'past_due', 'canceled');
create index if not exists idx_premium_subscriptions_customer
  on public.premium_subscriptions (stripe_customer_id);
create index if not exists idx_premium_checkout_customer
  on public.premium_checkout_sessions (stripe_customer_id);
create index if not exists idx_community_members_user
  on public.community_members (user_id);
create index if not exists idx_communities_owner
  on public.communities (owner_id);
create index if not exists idx_posts_quote
  on public.posts (quote_post_id) where quote_post_id is not null;
create index if not exists idx_profile_handle_history_changed
  on public.profile_handle_history (changed_at desc);
drop index if exists public.idx_follows_follower;

-- ---------------------------------------------------------------------------
-- 8) Realtime publication: tables the client subscribes to but that were
--    never added, so their events silently never arrived.
-- ---------------------------------------------------------------------------

do $$
declare
  t text;
begin
  foreach t in array array['poll_votes', 'reply_likes', 'scheduled_posts',
                           'communities', 'community_members'] loop
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = t
    ) then
      execute format(
        'alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
exception when others then
  raise notice 'realtime publication not updated: %', sqlerrm;
end;
$$;

-- ---------------------------------------------------------------------------
-- 9) Trim service_role grants that no code path uses directly.
-- ---------------------------------------------------------------------------

revoke all on table public.app_private_config from service_role;
revoke select, update on table public.profiles from service_role;

-- ---------------------------------------------------------------------------
-- 10) Security-review follow-ups: impersonation via handle snapshots,
--     moderator self-dealing, community role forgery, fake resolved
--     reports, profile-insert privilege, storage listing, push endpoints.
-- ---------------------------------------------------------------------------

-- Handle snapshots are derived from the profile, never trusted from client.
create or replace function public.force_author_handle()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_handle citext;
begin
  select handle into v_handle from public.profiles where id = new.author_id;
  if v_handle is not null then
    new.author_handle := v_handle;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_posts_force_author_handle on public.posts;
create trigger trg_posts_force_author_handle
  before insert or update of author_id, author_handle on public.posts
  for each row execute function public.force_author_handle();
drop trigger if exists trg_replies_force_author_handle on public.replies;
create trigger trg_replies_force_author_handle
  before insert or update of author_id, author_handle on public.replies
  for each row execute function public.force_author_handle();

create or replace function public.force_following_handle()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_handle citext;
begin
  select handle into v_handle from public.profiles where id = new.following_id;
  if v_handle is not null then
    new.following_handle := v_handle;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_follows_force_handle on public.follows;
create trigger trg_follows_force_handle
  before insert or update of following_id, following_handle on public.follows
  for each row execute function public.force_following_handle();

create or replace function public.force_actor_handle()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_handle citext;
begin
  if new.actor_id is not null then
    select handle into v_handle from public.profiles where id = new.actor_id;
    new.actor_handle := v_handle;
  else
    new.actor_handle := null;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_notifications_force_actor_handle
  on public.notifications;
create trigger trg_notifications_force_actor_handle
  before insert or update of actor_id, actor_handle on public.notifications
  for each row execute function public.force_actor_handle();

-- Client-created profiles start unprivileged; moderators cannot change
-- their own suspension, and cannot unhide their own posts.
create or replace function public.guard_profile_insert_privileged()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') = 'authenticated' then
    new.premium := false;
    new.suspended_at := null;
    new.suspension_reason := null;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_profiles_guard_insert_privileged on public.profiles;
create trigger trg_profiles_guard_insert_privileged
  before insert on public.profiles
  for each row execute function public.guard_profile_insert_privileged();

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
     and not (public.is_moderator(auth.uid()) and auth.uid() <> old.id) then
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
     and session_user not in ('postgres', 'service_role', 'supabase_admin')
     and not (public.is_moderator(auth.uid()) and auth.uid() <> old.author_id) then
    new.moderation_hidden_at := old.moderation_hidden_at;
    new.moderation_reason := old.moderation_reason;
  end if;
  return new;
end;
$$;

-- Moderators cannot judge their own case, re-decide closed reports, or
-- suspend an admin (admins keep full moderation power).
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
  v_is_admin boolean;
begin
  if not public.is_moderator(v_moderator) then
    raise exception 'moderator role required' using errcode = '42501';
  end if;
  if p_action not in ('dismiss', 'resolve', 'hide_post', 'remove_post',
                      'restore_post', 'suspend_profile', 'unsuspend_profile') then
    raise exception 'unknown moderation action' using errcode = '22023';
  end if;
  select exists (
    select 1 from public.user_roles
    where user_id = v_moderator and role = 'admin'
  ) into v_is_admin;

  select * into v_report
  from public.content_reports
  where id = p_report_id
  for update;
  if not found then
    raise exception 'report not found' using errcode = 'P0002';
  end if;
  if v_report.status not in ('open', 'reviewing') then
    raise exception 'report already closed' using errcode = '22023';
  end if;
  if v_moderator in (v_report.reporter_id, v_report.reported_user_id) then
    raise exception 'cannot moderate your own case' using errcode = '42501';
  end if;
  if p_action = 'suspend_profile' and not v_is_admin and exists (
    select 1 from public.user_roles
    where user_id = v_report.reported_user_id and role = 'admin'
  ) then
    raise exception 'moderators cannot suspend an admin' using errcode = '42501';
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
revoke execute on function public.moderate_report(uuid, text, text)
  from public, anon;
grant execute on function public.moderate_report(uuid, text, text)
  to authenticated;

-- Reports are created only through submit_content_report().
drop policy if exists "content_reports_insert_own" on public.content_reports;
revoke insert on table public.content_reports from authenticated;

-- Community role is 'member' unless the user owns the community.
create or replace function public.guard_community_member_role()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') = 'authenticated'
     and not exists (
       select 1 from public.communities c
       where c.id = new.community_id and c.owner_id = new.user_id
     ) then
    new.role := 'member';
  end if;
  return new;
end;
$$;
drop trigger if exists trg_community_members_guard_role
  on public.community_members;
create trigger trg_community_members_guard_role
  before insert or update on public.community_members
  for each row execute function public.guard_community_member_role();
drop policy if exists "community_members_update_own" on public.community_members;
create policy "community_members_update_own" on public.community_members
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

-- New client posts start at zero views and cannot be future-dated.
create or replace function public.guard_post_insert_fields()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') = 'authenticated' then
    new.view_count := 0;
    if new.created_at > now() then
      new.created_at := now();
    end if;
    new.moderation_hidden_at := null;
    new.moderation_reason := null;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_posts_guard_insert_fields on public.posts;
create trigger trg_posts_guard_insert_fields
  before insert on public.posts
  for each row execute function public.guard_post_insert_fields();

-- Storage: public buckets serve files by URL without a SELECT policy;
-- listing every user's objects through the API is not needed by the client.
do $$
declare
  b text;
begin
  foreach b in array array['avatars', 'covers', 'media'] loop
    execute format('drop policy if exists %I on storage.objects',
                   b || '_public_read');
    execute format(
      'create policy %I on storage.objects for select to authenticated '
      || 'using (bucket_id = %L and (storage.foldername(name))[1] = auth.uid()::text)',
      b || '_select_own_folder', b
    );
  end loop;
end;
$$;
revoke select on table storage.objects from anon;

-- Push endpoints must be real push-service URLs, not arbitrary hosts.
create or replace function public.guard_push_endpoint()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.endpoint !~ '^https://([a-z0-9-]+\.)*(fcm\.googleapis\.com|push\.services\.mozilla\.com|push\.apple\.com|notify\.windows\.com)(:[0-9]+)?(/.*)?$' then
    raise exception 'invalid push endpoint' using errcode = '22023';
  end if;
  return new;
end;
$$;
drop trigger if exists trg_push_subscriptions_guard_endpoint
  on public.push_subscriptions;
create trigger trg_push_subscriptions_guard_endpoint
  before insert or update of endpoint on public.push_subscriptions
  for each row execute function public.guard_push_endpoint();
