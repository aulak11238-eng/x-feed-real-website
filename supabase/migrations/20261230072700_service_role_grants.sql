-- Least-privilege service_role grants for Edge Functions.
--
-- Why this migration exists:
-- Production Web Push bootstrap only succeeded after an operator ran ad-hoc
-- grants in the SQL Editor, because earlier migrations granted Data API
-- privileges to anon/authenticated but not to service_role. Bypassing RLS
-- does not remove the need for table privileges, so a service-role client
-- still gets "permission denied for table ..." without these grants.
-- This migration codifies exactly what the code uses, and nothing more.
-- It is intentionally narrower than the emergency production grant
-- (select/insert/update/delete on push_subscriptions and push_outbox):
-- no code path inserts into either table as service_role, and no code path
-- deletes from push_outbox.
--
-- Audit of every service-role caller (2026-12-30):
-- * _shared/http.ts isAdmin()          -> select on public.user_roles
-- * _shared/http.ts loadPushPrivateConfig()
--                                      -> rpc get_push_private_config()
-- * push-bootstrap                     -> isAdmin + loadPushPrivateConfig
--                                         + rpc store_push_bootstrap(...)
-- * send-push sendToUser()             -> select, update, delete on
--                                         public.push_subscriptions
--                                         (select also covers the WHERE id
--                                         reads that update/delete need)
-- * send-push processOutbox()          -> rpc claim_push_outbox(...)
--                                         + select, update on
--                                         public.push_outbox
-- * ai-assistant, premium-checkout     -> no service-role client at all;
--                                         they only verify the caller JWT
--                                         with an anon client, so they need
--                                         no table or RPC grants here.
-- * moderation RPCs (submit_content_report, moderate_report, is_moderator)
--                                      -> security definer, granted to
--                                         authenticated; service_role is
--                                         not a caller.
-- * pg_cron jobs (publish_due_scheduled_posts,
--   request_push_outbox_delivery) and the queue_push_notification trigger
--                                      -> security definer functions run by
--                                         the job/trigger owner, not by
--                                         service_role; no grants needed.
-- * public.app_private_config          -> already granted
--                                         select/insert/update/delete to
--                                         service_role in
--                                         20261230071401_push_bootstrap.sql
--                                         (kept for operator key rotation);
--                                         Edge Functions reach it only
--                                         through the RPCs below.

grant usage on schema public to service_role;

-- isAdmin() in push-bootstrap and send-push.
grant select on table public.user_roles to service_role;

-- send-push reads enabled subscriptions, stamps last_success_at /
-- last_failure_at, and deletes expired endpoints (404/410).
grant select, update, delete on table public.push_subscriptions to service_role;

-- send-push stamps the final status/backoff after claiming rows through
-- claim_push_outbox(). Inserts come from the notification trigger and
-- deletes are not performed by any code path.
grant select, update on table public.push_outbox to service_role;

-- Trim the excess from the emergency production grant so the live
-- privileges match this audit exactly. No repository code path uses
-- these operations as service_role.
revoke insert on table public.push_subscriptions from service_role;
revoke insert, delete on table public.push_outbox from service_role;

-- Re-assert the service-role-only RPC grants from the bootstrap migration
-- so this file is the single checklist for Edge Function privileges.
grant execute on function public.get_push_private_config() to service_role;
grant execute on function public.store_push_bootstrap(text, text, text, text, text, uuid)
  to service_role;
grant execute on function public.claim_push_outbox(int, uuid) to service_role;
