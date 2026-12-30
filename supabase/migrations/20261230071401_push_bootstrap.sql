-- Self-service Web Push bootstrap without typing or committing secrets.
--
-- Security model:
-- * The VAPID private key and push webhook secret live only in
--   public.app_private_config. RLS is enabled, there are no anon/authenticated
--   policies, and all table privileges are revoked from anon/authenticated.
-- * Only the service role may call the private read/store RPCs. The
--   push-bootstrap Edge Function additionally requires a signed-in user whose
--   public.user_roles row has role = 'admin' before it generates anything.
-- * store_push_bootstrap() inserts the singleton row with ON CONFLICT DO
--   NOTHING, so the first successful setup wins and later calls (including a
--   race between two admins) can never rotate/replace the stored keys.
-- * get_public_app_config() is the only client-readable config RPC and it
--   returns just the VAPID public key + configured timestamp.
-- * Notification delivery needs no secret in this repo: the trigger and the
--   per-minute cron read the function URL + webhook secret from the private
--   config row at runtime and call send-push through pg_net. The older Vault
--   secret names remain a fallback for env-configured deployments.
-- * Rotation is intentionally not exposed to any client endpoint. An operator
--   with Dashboard/service-role access must delete the singleton row (and
--   expect existing subscriptions to be re-created) to rotate keys.

create table if not exists public.app_private_config (
  id smallint primary key check (id = 1),
  vapid_public_key text not null
    check (char_length(vapid_public_key) between 20 and 200),
  vapid_private_key text not null
    check (char_length(vapid_private_key) between 20 and 200),
  vapid_subject text not null
    check (vapid_subject ~ '^(mailto:[^[:space:]]+@[^[:space:]]+|https://[^[:space:]]+)$'),
  push_webhook_secret text not null
    check (char_length(push_webhook_secret) between 32 and 200),
  push_function_url text not null
    check (push_function_url ~ '^https://[a-z0-9-]+\.supabase\.co/functions/v1/send-push$'),
  configured_by uuid references public.profiles (id) on delete set null,
  configured_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table public.app_private_config is
  'Server-only Web Push config. Never grant anon/authenticated access; only service-role RPCs read/write it.';

alter table public.app_private_config enable row level security;
revoke all on table public.app_private_config from public, anon, authenticated;
grant select, insert, update, delete on table public.app_private_config to service_role;

drop trigger if exists trg_app_private_config_updated_at on public.app_private_config;
create trigger trg_app_private_config_updated_at
  before update on public.app_private_config
  for each row execute function public.set_updated_at();

-- Public, client-safe view of the push setup state (public key only).
create or replace function public.get_public_app_config()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select jsonb_build_object(
       'push_configured', true,
       'vapid_public_key', vapid_public_key,
       'configured_at', configured_at
     )
     from public.app_private_config where id = 1),
    jsonb_build_object(
      'push_configured', false,
      'vapid_public_key', null,
      'configured_at', null
    )
  );
$$;
revoke execute on function public.get_public_app_config() from public;
grant execute on function public.get_public_app_config() to anon, authenticated;

-- Private config read for Edge Functions running with the service role.
create or replace function public.get_push_private_config()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_row public.app_private_config;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'service role required' using errcode = '42501';
  end if;
  select * into v_row from public.app_private_config where id = 1;
  if not found then
    return null;
  end if;
  return jsonb_build_object(
    'vapid_public_key', v_row.vapid_public_key,
    'vapid_private_key', v_row.vapid_private_key,
    'vapid_subject', v_row.vapid_subject,
    'push_webhook_secret', v_row.push_webhook_secret,
    'push_function_url', v_row.push_function_url,
    'configured_by', v_row.configured_by,
    'configured_at', v_row.configured_at
  );
end;
$$;
revoke execute on function public.get_push_private_config()
  from public, anon, authenticated;
grant execute on function public.get_push_private_config() to service_role;

-- One-time, locked bootstrap store. First writer wins; the returned payload
-- never contains the private key or webhook secret.
create or replace function public.store_push_bootstrap(
  p_vapid_public_key text,
  p_vapid_private_key text,
  p_vapid_subject text,
  p_push_webhook_secret text,
  p_push_function_url text,
  p_configured_by uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_inserted public.app_private_config;
  v_existing public.app_private_config;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'service role required' using errcode = '42501';
  end if;
  if p_configured_by is null or not exists (
    select 1 from public.user_roles
    where user_id = p_configured_by and role = 'admin'
  ) then
    raise exception 'admin role required' using errcode = '42501';
  end if;

  insert into public.app_private_config (
    id, vapid_public_key, vapid_private_key, vapid_subject,
    push_webhook_secret, push_function_url, configured_by
  ) values (
    1, p_vapid_public_key, p_vapid_private_key, p_vapid_subject,
    p_push_webhook_secret, p_push_function_url, p_configured_by
  )
  on conflict (id) do nothing
  returning * into v_inserted;

  if v_inserted.id is not null then
    return jsonb_build_object(
      'created', true,
      'push_configured', true,
      'vapid_public_key', v_inserted.vapid_public_key,
      'configured_at', v_inserted.configured_at
    );
  end if;

  select * into v_existing from public.app_private_config where id = 1;
  return jsonb_build_object(
    'created', false,
    'push_configured', true,
    'vapid_public_key', v_existing.vapid_public_key,
    'configured_at', v_existing.configured_at
  );
end;
$$;
revoke execute on function public.store_push_bootstrap(text, text, text, text, text, uuid)
  from public, anon, authenticated;
grant execute on function public.store_push_bootstrap(text, text, text, text, text, uuid)
  to service_role;

-- Claim a browser subscription for the signed-in user. The endpoint is unique
-- across accounts (shared device), so a plain client upsert would be blocked
-- by RLS when the row still belongs to the previous account. Possession of
-- the endpoint + keys from PushManager is the proof needed to rebind it.
create or replace function public.claim_push_subscription(
  p_endpoint text,
  p_p256dh text,
  p_auth text,
  p_user_agent text default ''
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_id uuid;
begin
  if v_user is null then
    raise exception 'authentication required' using errcode = '42501';
  end if;
  if char_length(coalesce(p_endpoint, '')) not between 20 and 2048
     or char_length(coalesce(p_p256dh, '')) not between 20 and 512
     or char_length(coalesce(p_auth, '')) not between 8 and 512 then
    raise exception 'invalid push subscription' using errcode = '22023';
  end if;
  insert into public.push_subscriptions
    (user_id, endpoint, p256dh, auth, user_agent, enabled)
  values
    (v_user, p_endpoint, p_p256dh, p_auth,
     left(coalesce(p_user_agent, ''), 500), true)
  on conflict (endpoint) do update set
    user_id = excluded.user_id,
    p256dh = excluded.p256dh,
    auth = excluded.auth,
    user_agent = excluded.user_agent,
    enabled = true
  returning id into v_id;
  return v_id;
end;
$$;
revoke execute on function public.claim_push_subscription(text, text, text, text)
  from public, anon;
grant execute on function public.claim_push_subscription(text, text, text, text)
  to authenticated;

-- Outbox claiming with retry/backoff and stale-processing recovery, so the
-- trigger, the cron poller, and a manual admin run cannot double-send.
alter table public.push_outbox
  add column if not exists claimed_at timestamptz,
  add column if not exists next_attempt_at timestamptz,
  add column if not exists updated_at timestamptz not null default now();

drop trigger if exists trg_push_outbox_updated_at on public.push_outbox;
create trigger trg_push_outbox_updated_at
  before update on public.push_outbox
  for each row execute function public.set_updated_at();

create index if not exists idx_push_outbox_ready
  on public.push_outbox (status, next_attempt_at, created_at);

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
        or (o.status = 'processing'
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

-- Ask send-push to drain the outbox. Reads URL/secret from the private config
-- row first, then the legacy Vault names. Returns false (never raises) when
-- push is not configured yet, so notification inserts always succeed.
create or replace function public.request_push_outbox_delivery(
  p_notification_id uuid default null
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_url text;
  v_secret text;
begin
  select push_function_url, push_webhook_secret
    into v_url, v_secret
  from public.app_private_config
  where id = 1;

  if v_url is null or v_secret is null then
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
    exception when others then
      v_url := null;
      v_secret := null;
    end;
  end if;

  if v_url is null or v_secret is null then
    return false;
  end if;
  if p_notification_id is null and not exists (
    select 1 from public.push_outbox
    where status = 'pending'
       or (status = 'failed' and attempts < 5
           and (next_attempt_at is null or next_attempt_at <= now()))
       or (status = 'processing'
           and coalesce(claimed_at, created_at) < now() - interval '10 minutes')
  ) then
    return false;
  end if;

  perform net.http_post(
    url := v_url,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-webhook-secret', v_secret
    ),
    body := case when p_notification_id is not null
      then jsonb_build_object('mode', 'notification',
                              'notification_id', p_notification_id)
      else jsonb_build_object('mode', 'process_outbox')
      end,
    timeout_milliseconds := 5000
  );
  return true;
exception when others then
  return false;
end;
$$;
revoke execute on function public.request_push_outbox_delivery(uuid)
  from public, anon, authenticated;

-- Queue + immediate delivery attempt (no secret in the trigger definition).
create or replace function public.queue_push_notification()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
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

  perform public.request_push_outbox_delivery(new.id);
  return new;
end;
$$;
revoke execute on function public.queue_push_notification()
  from public, anon, authenticated;

drop trigger if exists trg_queue_push_notification on public.notifications;
create trigger trg_queue_push_notification
  after insert on public.notifications
  for each row execute function public.queue_push_notification();

-- Polling fallback: drains rows queued before bootstrap, rows whose pg_net
-- call was lost, and failed rows whose backoff has elapsed.
create extension if not exists pg_cron;
create extension if not exists pg_net;

do $$
begin
  if exists (select 1 from cron.job where jobname = 'xfeed-push-outbox-delivery') then
    perform cron.unschedule('xfeed-push-outbox-delivery');
  end if;
  perform cron.schedule(
    'xfeed-push-outbox-delivery',
    '* * * * *',
    'select public.request_push_outbox_delivery(null);'
  );
end;
$$;
