-- Web Push subscriptions + notification outbox.
-- No VAPID private key or webhook secret is stored in this migration/repo.
-- Automatic invocation reads optional Vault secrets at runtime:
--   xfeed_push_function_url, xfeed_push_webhook_secret

create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  endpoint text not null unique check (char_length(endpoint) between 20 and 2048),
  p256dh text not null check (char_length(p256dh) between 20 and 512),
  auth text not null check (char_length(auth) between 8 and 512),
  user_agent text not null default '' check (char_length(user_agent) <= 500),
  enabled boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  last_success_at timestamptz,
  last_failure_at timestamptz
);
create index if not exists idx_push_subscriptions_user_enabled
  on public.push_subscriptions (user_id) where enabled;

create table if not exists public.push_outbox (
  id uuid primary key default gen_random_uuid(),
  notification_id uuid not null unique references public.notifications (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  payload jsonb not null default '{}'::jsonb,
  status text not null default 'pending'
    check (status in ('pending', 'processing', 'sent', 'failed', 'skipped')),
  attempts int not null default 0,
  last_error text,
  created_at timestamptz not null default now(),
  processed_at timestamptz
);
create index if not exists idx_push_outbox_pending
  on public.push_outbox (created_at) where status = 'pending';

drop trigger if exists trg_push_subscriptions_updated_at on public.push_subscriptions;
create trigger trg_push_subscriptions_updated_at
  before update on public.push_subscriptions
  for each row execute function public.set_updated_at();

alter table public.push_subscriptions enable row level security;
alter table public.push_outbox enable row level security;

drop policy if exists "push_subscriptions_select_own" on public.push_subscriptions;
create policy "push_subscriptions_select_own" on public.push_subscriptions
  for select to authenticated using (user_id = auth.uid());
drop policy if exists "push_subscriptions_insert_own" on public.push_subscriptions;
create policy "push_subscriptions_insert_own" on public.push_subscriptions
  for insert to authenticated with check (user_id = auth.uid());
drop policy if exists "push_subscriptions_update_own" on public.push_subscriptions;
create policy "push_subscriptions_update_own" on public.push_subscriptions
  for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists "push_subscriptions_delete_own" on public.push_subscriptions;
create policy "push_subscriptions_delete_own" on public.push_subscriptions
  for delete to authenticated using (user_id = auth.uid());

drop policy if exists "push_outbox_select_own" on public.push_outbox;
create policy "push_outbox_select_own" on public.push_outbox
  for select to authenticated using (user_id = auth.uid());
-- Outbox writes are server-only (trigger / service role in Edge Function).

revoke all on table public.push_subscriptions from anon, authenticated;
revoke all on table public.push_outbox from anon, authenticated;
grant select, insert, update, delete on table public.push_subscriptions to authenticated;
grant select on table public.push_outbox to authenticated;

create extension if not exists pg_net;

create or replace function public.queue_push_notification()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_url text;
  v_secret text;
begin
  insert into public.push_outbox (notification_id, user_id, payload)
  values (
    new.id,
    new.user_id,
    jsonb_build_object(
      'notification_id', new.id,
      'user_id', new.user_id,
      'title', 'X Feed',
      'body', new.text,
      'type', new.type,
      'post_id', new.post_id,
      'url', case when new.post_id is not null
                  then './#/post/' || new.post_id else './#/notifications' end
    )
  )
  on conflict (notification_id) do nothing;

  -- Optional automatic delivery. If Vault/pg_net/secrets are not configured,
  -- the outbox row remains pending and the notification insert still succeeds.
  begin
    if to_regclass('vault.decrypted_secrets') is not null then
      execute $q$
        select
          max(decrypted_secret) filter (where name = 'xfeed_push_function_url'),
          max(decrypted_secret) filter (where name = 'xfeed_push_webhook_secret')
        from vault.decrypted_secrets
        where name in ('xfeed_push_function_url', 'xfeed_push_webhook_secret')
      $q$ into v_url, v_secret;
    end if;
    if v_url is not null and v_secret is not null then
      perform net.http_post(
        url := v_url,
        headers := jsonb_build_object(
          'Content-Type', 'application/json',
          'x-webhook-secret', v_secret
        ),
        body := jsonb_build_object(
          'mode', 'notification',
          'notification_id', new.id
        ),
        timeout_milliseconds := 5000
      );
    end if;
  exception when others then
    -- Never fail the user action that created the notification.
    null;
  end;
  return new;
end;
$$;
revoke execute on function public.queue_push_notification() from public, anon, authenticated;

drop trigger if exists trg_queue_push_notification on public.notifications;
create trigger trg_queue_push_notification
  after insert on public.notifications
  for each row execute function public.queue_push_notification();
