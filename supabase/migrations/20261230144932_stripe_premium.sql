-- Stripe Premium: card subscriptions + one-time PromptPay 30-day passes.
-- Secrets never live in SQL/repo. Edge Functions use STRIPE_* env secrets and
-- the service role; clients can only read their own billing state.

create table if not exists public.premium_customers (
  user_id uuid primary key references auth.users(id) on delete cascade,
  stripe_customer_id text not null unique,
  email text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.premium_subscriptions (
  stripe_subscription_id text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  stripe_customer_id text not null,
  stripe_price_id text,
  status text not null,
  current_period_start timestamptz,
  current_period_end timestamptz,
  cancel_at_period_end boolean not null default false,
  canceled_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists premium_subscriptions_user_idx
  on public.premium_subscriptions(user_id, updated_at desc);

create table if not exists public.premium_checkout_sessions (
  stripe_checkout_session_id text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  stripe_customer_id text,
  plan text not null check (plan in ('card_monthly','promptpay_30d')),
  status text not null default 'open',
  payment_status text,
  amount_total bigint,
  currency text not null default 'thb',
  stripe_payment_intent_id text,
  stripe_subscription_id text,
  entitlement_granted_at timestamptz,
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists premium_checkout_sessions_user_idx
  on public.premium_checkout_sessions(user_id, created_at desc);
create unique index if not exists premium_checkout_sessions_payment_intent_idx
  on public.premium_checkout_sessions(stripe_payment_intent_id)
  where stripe_payment_intent_id is not null;

create table if not exists public.premium_entitlements (
  user_id uuid primary key references auth.users(id) on delete cascade,
  status text not null default 'inactive'
    check (status in ('inactive','active','trialing','past_due','canceled','expired','refunded')),
  source text check (source in ('stripe_subscription','stripe_promptpay','admin')),
  valid_until timestamptz,
  stripe_customer_id text,
  stripe_subscription_id text,
  cancel_at_period_end boolean not null default false,
  last_event_id text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.payment_events (
  stripe_event_id text primary key,
  event_type text not null,
  livemode boolean not null default false,
  stripe_object_id text,
  processing_status text not null default 'processing'
    check (processing_status in ('processing','processed','failed','ignored')),
  attempts int not null default 1,
  error_message text,
  received_at timestamptz not null default now(),
  processed_at timestamptz,
  updated_at timestamptz not null default now()
);

alter table public.premium_customers enable row level security;
alter table public.premium_subscriptions enable row level security;
alter table public.premium_checkout_sessions enable row level security;
alter table public.premium_entitlements enable row level security;
alter table public.payment_events enable row level security;

drop policy if exists premium_customers_select_own on public.premium_customers;
create policy premium_customers_select_own on public.premium_customers
  for select to authenticated using (user_id = auth.uid());
drop policy if exists premium_subscriptions_select_own on public.premium_subscriptions;
create policy premium_subscriptions_select_own on public.premium_subscriptions
  for select to authenticated using (user_id = auth.uid());
drop policy if exists premium_checkout_sessions_select_own on public.premium_checkout_sessions;
create policy premium_checkout_sessions_select_own on public.premium_checkout_sessions
  for select to authenticated using (user_id = auth.uid());
drop policy if exists premium_entitlements_select_own on public.premium_entitlements;
create policy premium_entitlements_select_own on public.premium_entitlements
  for select to authenticated using (user_id = auth.uid());
-- payment_events deliberately has no client policy.

revoke all on table public.premium_customers from public, anon, authenticated;
revoke all on table public.premium_subscriptions from public, anon, authenticated;
revoke all on table public.premium_checkout_sessions from public, anon, authenticated;
revoke all on table public.premium_entitlements from public, anon, authenticated;
revoke all on table public.payment_events from public, anon, authenticated;

grant select on table public.premium_customers to authenticated;
grant select on table public.premium_subscriptions to authenticated;
grant select on table public.premium_checkout_sessions to authenticated;
grant select on table public.premium_entitlements to authenticated;

-- Narrow service-role privileges: exactly what premium-checkout/stripe-webhook do.
grant select, insert, update on table public.premium_customers to service_role;
grant select, insert, update on table public.premium_subscriptions to service_role;
grant select, insert, update on table public.premium_checkout_sessions to service_role;
grant select, insert, update on table public.premium_entitlements to service_role;
grant select, insert, update on table public.payment_events to service_role;
grant select, update on table public.profiles to service_role;

create or replace function public.refresh_premium_profile(p_user_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_active boolean := false;
begin
  select exists (
    select 1 from public.premium_entitlements as e
    where e.user_id = p_user_id
      and e.status in ('active','trialing','past_due','canceled')
      and e.valid_until is not null
      and e.valid_until > now()
  ) into v_active;
  update public.profiles as p set premium = v_active where p.id = p_user_id;
  return v_active;
end;
$$;
revoke execute on function public.refresh_premium_profile(uuid) from public, anon, authenticated;
grant execute on function public.refresh_premium_profile(uuid) to service_role;

create or replace function public.expire_premium_entitlements()
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count int := 0;
  v_user uuid;
begin
  for v_user in
    update public.premium_entitlements as e
       set status = 'expired', updated_at = now()
     where e.status in ('active','trialing','past_due','canceled')
       and e.valid_until is not null
       and e.valid_until <= now()
    returning e.user_id
  loop
    perform public.refresh_premium_profile(v_user);
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;
revoke execute on function public.expire_premium_entitlements() from public, anon, authenticated;
grant execute on function public.expire_premium_entitlements() to service_role;

-- Keep profiles.premium derived from entitlement, including PromptPay expiry.
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron with schema pg_catalog;
    perform cron.schedule(
      'xfeed-expire-premium-entitlements',
      '* * * * *',
      'select public.expire_premium_entitlements();'
    );
  end if;
exception when others then
  raise notice 'premium expiry cron not scheduled: %', sqlerrm;
end;
$$;

-- Realtime for the signed-in user's own entitlement/checkout updates.
do $$
declare
  v_table text;
begin
  foreach v_table in array array[
    'premium_entitlements','premium_subscriptions','premium_checkout_sessions'
  ] loop
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = v_table
    ) then
      execute format('alter publication supabase_realtime add table public.%I', v_table);
    end if;
  end loop;
exception when others then
  raise notice 'premium realtime publication not updated: %', sqlerrm;
end;
$$;
