-- Manual Premium payments chosen by the site owner:
-- TrueMoney gift voucher and bank/PromptPay slip verification.
-- Only hashes of voucher codes / slip references are stored.

alter table public.premium_entitlements
  drop constraint if exists premium_entitlements_source_check;
alter table public.premium_entitlements
  add constraint premium_entitlements_source_check
  check (source in (
    'stripe_subscription','stripe_promptpay','truemoney_gift','bank_slip','admin'
  ));

create table if not exists public.premium_manual_payments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  method text not null check (method in ('truemoney_gift','bank_slip')),
  status text not null default 'pending'
    check (status in ('pending','verified','rejected','failed')),
  amount_satang bigint,
  voucher_hash text unique,
  slip_ref_hash text unique,
  receiver_tail text,
  transferred_at timestamptz,
  verified_at timestamptz,
  entitlement_granted_at timestamptz,
  error_code text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (
    (method = 'truemoney_gift' and voucher_hash is not null and slip_ref_hash is null)
    or
    (method = 'bank_slip' and slip_ref_hash is not null and voucher_hash is null)
  )
);
create index if not exists premium_manual_payments_user_idx
  on public.premium_manual_payments(user_id, created_at desc);

alter table public.premium_manual_payments enable row level security;
drop policy if exists premium_manual_payments_select_own on public.premium_manual_payments;
create policy premium_manual_payments_select_own on public.premium_manual_payments
  for select to authenticated using (user_id = auth.uid());

revoke all on table public.premium_manual_payments from public, anon, authenticated;
grant select on table public.premium_manual_payments to authenticated;
grant select, insert, update on table public.premium_manual_payments to service_role;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'premium_manual_payments'
  ) then
    alter publication supabase_realtime add table public.premium_manual_payments;
  end if;
exception when others then
  raise notice 'manual premium realtime publication not updated: %', sqlerrm;
end;
$$;
