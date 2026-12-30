-- =============================================================================
-- X-like static website — Supabase backend schema
-- Site: https://aulak11238-eng.github.io/x-feed-real-website/
--
-- วิธีใช้: Supabase Dashboard > SQL Editor > วางไฟล์นี้ทั้งไฟล์ > Run
-- รันซ้ำได้ (idempotent เท่าที่ทำได้): create ... if not exists,
-- drop policy/trigger if exists ก่อนสร้างใหม่, bucket insert on conflict,
-- realtime publication เพิ่มตารางแบบตรวจก่อนเพิ่ม
--
-- ความปลอดภัย:
--   * Frontend ใช้เฉพาะ publishable key / anon key เท่านั้น
--   * ห้ามใส่ service_role key ในเว็บเด็ดขาด (ข้าม RLS ได้ทั้งหมด)
--   * ทุกตารางเปิด Row Level Security (RLS)
--   * Client สร้าง notification ให้คนอื่นเองไม่ได้ — สร้างผ่าน trigger
--     security definer เท่านั้น
--
-- ตารางทั้งหมด (public schema, 29 ตาราง):
--   profiles, user_private_state, posts, replies,
--   post_likes, post_reposts, post_bookmarks, reply_likes, poll_votes,
--   follows, scheduled_posts, conversations, messages, notifications,
--   communities, community_members, user_roles, content_reports,
--   moderation_actions, push_subscriptions, push_outbox, app_private_config,
--   profile_handle_history, premium_customers, premium_subscriptions,
--   premium_checkout_sessions, premium_entitlements, payment_events,
--   premium_manual_payments
-- หมายเหตุ: ไฟล์นี้เป็น bootstrap สำหรับโปรเจกต์เปล่าเท่านั้น production
-- ให้ deploy ผ่าน supabase/migrations/ ตามลำดับ ห้ามวางไฟล์นี้ทั้งไฟล์ซ้ำบน
-- production เพราะถ้ารันพลาดกลางทาง policy อาจค้างเป็นเวอร์ชันเก่า
-- Storage buckets: avatars, covers, media (public read, เขียนเฉพาะโฟลเดอร์ตัวเอง)
-- =============================================================================

create extension if not exists pgcrypto;
create extension if not exists citext;

-- -----------------------------------------------------------------------------
-- Helper: updated_at trigger function
-- -----------------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

-- =============================================================================
-- 1) profiles — โปรไฟล์สาธารณะ 1 แถวต่อ 1 auth user
--    frontend: me{name,handle,bio,hue,avatar,coverHue,coverImg,premium,
--                 joined,location,website}
-- =============================================================================
create table if not exists public.profiles (
  id           uuid primary key references auth.users (id) on delete cascade,
  handle       citext not null unique
               check (handle::text ~ '^[A-Za-z0-9_]{1,15}$'),
  display_name text not null default '' check (char_length(display_name) <= 50),
  bio          text not null default '' check (char_length(bio) <= 300),
  hue          int  not null default 210 check (hue >= 0 and hue <= 360),
  avatar_url   text,                       -- frontend: me.avatar (URL หรือ data URL เดิม)
  cover_url    text,                       -- frontend: me.coverImg
  cover_hue    int  not null default 210 check (cover_hue >= 0 and cover_hue <= 360),
  location     text not null default '' check (char_length(location) <= 100),
  website      text not null default '' check (char_length(website) <= 200),
  premium      boolean not null default false,  -- client ตั้งเองไม่ได้ (ดู trigger ด้านล่าง)
  created_at   timestamptz not null default now(),  -- frontend: me.joined
  updated_at   timestamptz not null default now()
);

-- คอลัมน์สำคัญ เผื่อรันบนฐานข้อมูลที่เคยสร้างตารางเวอร์ชันเก่าไว้
alter table public.profiles add column if not exists avatar_url text;
alter table public.profiles add column if not exists cover_url  text;
alter table public.profiles add column if not exists cover_hue  int not null default 210;
alter table public.profiles add column if not exists premium    boolean not null default false;

-- กัน client ยกตัวเองเป็น Premium: เปลี่ยน premium ได้เฉพาะ service_role / SQL Editor
create or replace function public.guard_profile_premium()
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
  return new;
end;
$$;

drop trigger if exists trg_profiles_guard_premium on public.profiles;
create trigger trg_profiles_guard_premium
  before update on public.profiles
  for each row execute function public.guard_profile_premium();

drop trigger if exists trg_profiles_updated_at on public.profiles;
create trigger trg_profiles_updated_at
  before update on public.profiles
  for each row execute function public.set_updated_at();

-- สร้างโปรไฟล์อัตโนมัติเมื่อสมัคร Auth (handle ชั่วคราวจากอีเมล/สุ่ม ผู้ใช้แก้ทีหลังได้)
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  base_handle text;
  candidate   text;
  suffix      int := 0;
begin
  base_handle := regexp_replace(
                   split_part(coalesce(new.email, 'user'), '@', 1),
                   '[^A-Za-z0-9_]', '', 'g');
  if base_handle = '' then base_handle := 'user'; end if;
  base_handle := left(base_handle, 12);
  candidate := base_handle;
  while exists (select 1 from public.profiles p where p.handle = candidate::citext) loop
    suffix := suffix + 1;
    candidate := left(base_handle, 15 - length(suffix::text)) || suffix::text;
  end loop;

  insert into public.profiles (id, handle, display_name)
  values (new.id, candidate::citext,
          coalesce(new.raw_user_meta_data ->> 'display_name', base_handle))
  on conflict (id) do nothing;

  insert into public.user_private_state (user_id)
  values (new.id)
  on conflict (user_id) do nothing;

  return new;
end;
$$;

-- หมายเหตุ: trigger บน auth.users เป็นวิธีมาตรฐานของ Supabase
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- เช็ก handle ว่างหรือไม่ (frontend เรียก supabase.rpc('is_handle_available', {p_handle}))
create or replace function public.is_handle_available(p_handle text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select p_handle ~ '^[A-Za-z0-9_]{1,15}$'
     and not exists (select 1 from public.profiles where handle = p_handle::citext);
$$;

-- สร้าง/ยืนยันโปรไฟล์ของผู้ใช้ปัจจุบัน (เรียกหลัง login ครั้งแรก ถ้า trigger ไม่ได้สร้างไว้)
-- supabase.rpc('ensure_profile', {p_handle: '...', p_display_name: '...'})
create or replace function public.ensure_profile(p_handle text default null,
                                                 p_display_name text default null)
returns public.profiles
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  row public.profiles;
begin
  if uid is null then
    raise exception 'not authenticated';
  end if;

  select * into row from public.profiles where id = uid;
  if found then
    return row;
  end if;

  if p_handle is null or not public.is_handle_available(p_handle) then
    raise exception 'handle unavailable';
  end if;

  insert into public.profiles (id, handle, display_name)
  values (uid, p_handle::citext, coalesce(p_display_name, p_handle))
  returning * into row;

  insert into public.user_private_state (user_id) values (uid)
  on conflict (user_id) do nothing;

  return row;
end;
$$;

-- =============================================================================
-- 2) user_private_state — state ส่วนตัว sync ข้ามเครื่อง (เจ้าของเท่านั้น)
--    settings/lists/communities(legacy)/muted/blocked/reports เป็น jsonb
--    ตาม shape เดิมของ frontend เพื่อ migrate จาก localStorage ได้ตรง ๆ
-- =============================================================================
create table if not exists public.user_private_state (
  user_id           uuid primary key references public.profiles (id) on delete cascade,
  settings          jsonb not null default '{}'::jsonb,  -- frontend: settings
  lists             jsonb not null default '[]'::jsonb,  -- frontend: lists (List ส่วนตัว)
  communities       jsonb not null default '[]'::jsonb,  -- legacy/migration backup เท่านั้น
                                                          -- ชุมชนสาธารณะใช้ตาราง communities
  muted             jsonb not null default '[]'::jsonb,  -- frontend: muted (array ของ handle)
  blocked           jsonb not null default '[]'::jsonb,  -- frontend: blocked
  reports           jsonb not null default '[]'::jsonb,  -- frontend: reports
  pinned_post_id    text,                                -- frontend: pinnedPostId (ไม่ FK:
                                                          -- อาจชี้โพสต์ seed/local)
  saved_draft       jsonb,                               -- frontend: savedDraft
  recent_searches   jsonb not null default '[]'::jsonb,
  chat_drafts       jsonb not null default '{}'::jsonb,
  grok_msgs         jsonb not null default '[]'::jsonb,  -- ประวัติแชท Grok ฝั่ง client
  migrated_local_at timestamptz,                         -- เวลาที่ย้าย localStorage ขึ้นมา
  updated_at        timestamptz not null default now()
);

alter table public.user_private_state add column if not exists recent_searches   jsonb not null default '[]'::jsonb;
alter table public.user_private_state add column if not exists chat_drafts       jsonb not null default '{}'::jsonb;
alter table public.user_private_state add column if not exists grok_msgs         jsonb not null default '[]'::jsonb;
alter table public.user_private_state add column if not exists migrated_local_at timestamptz;

drop trigger if exists trg_user_private_state_updated_at on public.user_private_state;
create trigger trg_user_private_state_updated_at
  before update on public.user_private_state
  for each row execute function public.set_updated_at();

-- =============================================================================
-- 3) communities + community_members — ชุมชนสาธารณะ (normalized)
--    id เป็น text เพื่อใช้ id เดิมของ frontend (เช่น 'c1') ได้
-- =============================================================================
create table if not exists public.communities (
  id          text primary key check (char_length(id) between 1 and 64),
  name        text not null check (char_length(name) <= 100),
  description text not null default '' check (char_length(description) <= 500),
  hue         int  not null default 210 check (hue >= 0 and hue <= 360),
  owner_id    uuid references public.profiles (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create table if not exists public.community_members (
  community_id text not null references public.communities (id) on delete cascade,
  user_id      uuid not null references public.profiles (id) on delete cascade,
  role         text not null default 'member' check (role in ('owner', 'admin', 'member')),
  created_at   timestamptz not null default now(),
  primary key (community_id, user_id)
);

drop trigger if exists trg_communities_updated_at on public.communities;
create trigger trg_communities_updated_at
  before update on public.communities
  for each row execute function public.set_updated_at();

-- =============================================================================
-- 4) posts — โพสต์หลัก id เป็น text ตาม frontend (เช่น 'u...', 's1')
--    media: jsonb เช่น {"type":"image","url":"..."} หรือ array ของ media
--           (frontend เดิม media/mediaList — เก็บรวมในคอลัมน์เดียว)
--    poll:  jsonb เช่น {"options":["A","B"],"endsAt":"..."} (คะแนนโหวตอยู่ poll_votes)
-- =============================================================================
create table if not exists public.posts (
  id            text primary key check (char_length(id) between 1 and 64),
  author_id     uuid not null references public.profiles (id) on delete cascade,
  author_handle citext not null,              -- snapshot handle ตอนโพสต์
  body          text not null default '' check (char_length(body) <= 4000),  -- frontend: text
  media         jsonb,                        -- frontend: media / mediaList
  poll          jsonb,                        -- frontend: poll
  location      text check (char_length(location) <= 100),
  quote_post_id text references public.posts (id) on delete set null,  -- frontend: quoteId
  community_id  text,                         -- ไม่ FK: รองรับ community seed/local id
  reply_permission text not null default 'everyone' check (reply_permission in ('everyone','following','mentioned')), -- frontend: replyTo
  view_count    bigint not null default 0 check (view_count >= 0),     -- frontend: views
  created_at    timestamptz not null default now(),                    -- frontend: ts
  edited_at     timestamptz,                                           -- frontend: editedAt
  deleted_at    timestamptz                                            -- soft delete (hidden)
);

alter table public.posts add column if not exists media      jsonb;
alter table public.posts add column if not exists poll       jsonb;
alter table public.posts add column if not exists view_count bigint not null default 0;
alter table public.posts add column if not exists deleted_at timestamptz;
alter table public.posts add column if not exists reply_permission text not null default 'everyone';

create index if not exists idx_posts_created_at   on public.posts (created_at desc);
create index if not exists idx_posts_author       on public.posts (author_id, created_at desc);
create index if not exists idx_posts_author_handle on public.posts (author_handle, created_at desc);
create index if not exists idx_posts_community    on public.posts (community_id, created_at desc)
  where community_id is not null;

-- เพิ่มยอดวิวอย่างปลอดภัย (client update view_count ตรง ๆ ไม่ได้ เพราะไม่ใช่เจ้าของโพสต์)
-- supabase.rpc('increment_post_views', {p_post_id: '...'})
create or replace function public.increment_post_views(p_post_id text)
returns void
language sql
security definer
set search_path = public
as $$
  update public.posts set view_count = view_count + 1
  where id = p_post_id and deleted_at is null;
$$;

-- =============================================================================
-- 5) replies — คอมเมนต์ใต้โพสต์ id เป็น text ตาม frontend
-- =============================================================================
create table if not exists public.replies (
  id            text primary key check (char_length(id) between 1 and 64),
  post_id       text not null references public.posts (id) on delete cascade,
  author_id     uuid not null references public.profiles (id) on delete cascade,
  author_handle citext not null,
  body          text not null check (char_length(body) between 1 and 4000),  -- frontend: text
  created_at    timestamptz not null default now(),                          -- frontend: ts
  deleted_at    timestamptz
);

create index if not exists idx_replies_post on public.replies (post_id, created_at);

-- =============================================================================
-- 6) ปฏิสัมพันธ์: likes / reposts / bookmarks / reply_likes / poll_votes
--    จำนวนนับฝั่ง client ด้วย aggregate query (count) หรือดึงแถวแล้วนับ
-- =============================================================================
create table if not exists public.post_likes (
  user_id    uuid not null references public.profiles (id) on delete cascade,
  post_id    text not null references public.posts (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, post_id)
);

create table if not exists public.post_reposts (
  user_id    uuid not null references public.profiles (id) on delete cascade,
  post_id    text not null references public.posts (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, post_id)
);

create table if not exists public.post_bookmarks (
  user_id    uuid not null references public.profiles (id) on delete cascade,
  post_id    text not null references public.posts (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, post_id)
);

create table if not exists public.reply_likes (
  user_id    uuid not null references public.profiles (id) on delete cascade,
  reply_id   text not null references public.replies (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, reply_id)
);

create table if not exists public.poll_votes (
  user_id      uuid not null references public.profiles (id) on delete cascade,
  post_id      text not null references public.posts (id) on delete cascade,
  option_index int  not null check (option_index >= 0 and option_index < 10),
  created_at   timestamptz not null default now(),
  primary key (user_id, post_id)   -- 1 คน 1 โหวตต่อโพสต์ (เปลี่ยนตัวเลือก = update)
);

create index if not exists idx_post_likes_post    on public.post_likes (post_id);
create index if not exists idx_post_reposts_post  on public.post_reposts (post_id);
create index if not exists idx_post_bookmarks_user on public.post_bookmarks (user_id, created_at desc);
create index if not exists idx_reply_likes_reply  on public.reply_likes (reply_id);
create index if not exists idx_poll_votes_post    on public.poll_votes (post_id, option_index);

-- =============================================================================
-- 7) follows — ติดตาม (following_handle เป็น snapshot สำหรับ query ตาม handle)
-- =============================================================================
create table if not exists public.follows (
  follower_id      uuid not null references public.profiles (id) on delete cascade,
  following_id     uuid not null references public.profiles (id) on delete cascade,
  following_handle citext not null,
  created_at       timestamptz not null default now(),
  primary key (follower_id, following_id),
  check (follower_id <> following_id)
);

create index if not exists idx_follows_following on public.follows (following_id);
create index if not exists idx_follows_follower  on public.follows (follower_id);

-- =============================================================================
-- 8) scheduled_posts — โพสต์ตั้งเวลา (เจ้าของเท่านั้น)
--    หมายเหตุ: ไม่มี cron ฝั่ง server ใน schema นี้ — frontend เช็กตอนเปิดเว็บ
--    แล้วโพสต์เอง จากนั้นตั้ง published_at (ดู README ข้อจำกัด)
-- =============================================================================
create table if not exists public.scheduled_posts (
  id           text primary key check (char_length(id) between 1 and 64),
  user_id      uuid not null references public.profiles (id) on delete cascade,
  payload      jsonb not null default '{}'::jsonb,  -- เนื้อหาโพสต์ตาม shape frontend
  publish_at   timestamptz not null,
  published_at timestamptz,
  created_at   timestamptz not null default now()
);

create index if not exists idx_scheduled_user_due
  on public.scheduled_posts (user_id, publish_at) where published_at is null;

-- =============================================================================
-- 9) conversations + messages — DM 1-1
--    participant_low/high เก็บ uuid เรียงน้อย→มาก เพื่อ unique ต่อคู่สนทนา
--    frontend ช่วยเรียงก่อน insert หรือใช้ rpc get_or_create_conversation
-- =============================================================================
create table if not exists public.conversations (
  id               uuid primary key default gen_random_uuid(),
  participant_low  uuid not null references public.profiles (id) on delete cascade,
  participant_high uuid not null references public.profiles (id) on delete cascade,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  unique (participant_low, participant_high),
  check (participant_low < participant_high)
);

drop trigger if exists trg_conversations_updated_at on public.conversations;
create trigger trg_conversations_updated_at
  before update on public.conversations
  for each row execute function public.set_updated_at();

-- เปิด/สร้างห้องแชทกับผู้ใช้ปลายทาง: supabase.rpc('get_or_create_conversation', {p_other_id})
create or replace function public.get_or_create_conversation(p_other_id uuid)
returns public.conversations
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  lo  uuid;
  hi  uuid;
  row public.conversations;
begin
  if uid is null then raise exception 'not authenticated'; end if;
  if p_other_id is null or p_other_id = uid then
    raise exception 'invalid participant';
  end if;
  lo := least(uid, p_other_id);
  hi := greatest(uid, p_other_id);
  insert into public.conversations (participant_low, participant_high)
  values (lo, hi)
  on conflict (participant_low, participant_high) do nothing;
  select * into row from public.conversations
  where participant_low = lo and participant_high = hi;
  return row;
end;
$$;

create table if not exists public.messages (
  id              text primary key check (char_length(id) between 1 and 64),
  conversation_id uuid not null references public.conversations (id) on delete cascade,
  sender_id       uuid not null references public.profiles (id) on delete cascade,
  recipient_id    uuid not null references public.profiles (id) on delete cascade,
  body            text not null default '' check (char_length(body) <= 4000),  -- frontend: text
  media           jsonb,                 -- frontend: media
  reaction        text check (char_length(reaction) <= 16),
  read_at         timestamptz,           -- frontend: read (null = ยังไม่อ่าน)
  created_at      timestamptz not null default now(),  -- frontend: ts
  deleted_at      timestamptz,
  check (sender_id <> recipient_id)
);

create index if not exists idx_messages_conversation
  on public.messages (conversation_id, created_at);
create index if not exists idx_messages_recipient_unread
  on public.messages (recipient_id) where read_at is null;

-- อัปเดต conversations.updated_at เมื่อมีข้อความใหม่ (เรียงรายการแชทล่าสุด)
create or replace function public.touch_conversation()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.conversations set updated_at = now() where id = new.conversation_id;
  return new;
end;
$$;

drop trigger if exists trg_messages_touch_conversation on public.messages;
create trigger trg_messages_touch_conversation
  after insert on public.messages
  for each row execute function public.touch_conversation();

-- =============================================================================
-- 10) notifications — แจ้งเตือน (ผู้รับอ่าน/ทำเครื่องหมายอ่านเท่านั้น)
--     Client insert เองไม่ได้ (ไม่มี insert policy) — trigger สร้างให้
-- =============================================================================
create table if not exists public.notifications (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references public.profiles (id) on delete cascade,  -- ผู้รับ
  actor_id     uuid references public.profiles (id) on delete set null,          -- ผู้กระทำ
  actor_handle citext,
  type         text not null check (type in
                 ('like', 'repost', 'reply', 'follow', 'message', 'mention', 'system')),
  text         text not null default '' check (char_length(text) <= 500),
  post_id      text references public.posts (id) on delete set null,
  read_at      timestamptz,
  created_at   timestamptz not null default now()
);

create index if not exists idx_notifications_user
  on public.notifications (user_id, created_at desc);
create index if not exists idx_notifications_unread
  on public.notifications (user_id) where read_at is null;

-- ตัวช่วยภายใน: สร้าง notification (ข้ามถ้าผู้รับ = ผู้กระทำ)
create or replace function public.create_notification(
  p_user_id uuid, p_actor_id uuid, p_type text, p_text text, p_post_id text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  actor_handle citext;
begin
  if p_user_id is null or p_user_id = p_actor_id then
    return;
  end if;
  select handle into actor_handle from public.profiles where id = p_actor_id;
  insert into public.notifications (user_id, actor_id, actor_handle, type, text, post_id)
  values (p_user_id, p_actor_id, actor_handle, p_type, coalesce(p_text, ''), p_post_id);
end;
$$;

-- ห้าม client เรียก create_notification ตรง ๆ (ใช้ได้เฉพาะ trigger ภายใน)
revoke execute on function public.create_notification(uuid, uuid, text, text, text)
  from public, anon, authenticated;

create or replace function public.notify_post_like()
returns trigger language plpgsql security definer set search_path = public as $$
declare target uuid;
begin
  select author_id into target from public.posts where id = new.post_id;
  perform public.create_notification(target, new.user_id, 'like', 'ถูกใจโพสต์ของคุณ', new.post_id);
  return new;
end; $$;

create or replace function public.notify_post_repost()
returns trigger language plpgsql security definer set search_path = public as $$
declare target uuid;
begin
  select author_id into target from public.posts where id = new.post_id;
  perform public.create_notification(target, new.user_id, 'repost', 'รีโพสต์ของคุณ', new.post_id);
  return new;
end; $$;

create or replace function public.notify_reply()
returns trigger language plpgsql security definer set search_path = public as $$
declare target uuid;
begin
  select author_id into target from public.posts where id = new.post_id;
  perform public.create_notification(target, new.author_id, 'reply',
                                     'ตอบกลับโพสต์ของคุณ', new.post_id);
  return new;
end; $$;

create or replace function public.notify_follow()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public.create_notification(new.following_id, new.follower_id, 'follow',
                                     'เริ่มติดตามคุณ', null);
  return new;
end; $$;

create or replace function public.notify_message()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public.create_notification(new.recipient_id, new.sender_id, 'message',
                                     'ส่งข้อความถึงคุณ', null);
  return new;
end; $$;

drop trigger if exists trg_notify_post_like on public.post_likes;
create trigger trg_notify_post_like
  after insert on public.post_likes
  for each row execute function public.notify_post_like();

drop trigger if exists trg_notify_post_repost on public.post_reposts;
create trigger trg_notify_post_repost
  after insert on public.post_reposts
  for each row execute function public.notify_post_repost();

drop trigger if exists trg_notify_reply on public.replies;
create trigger trg_notify_reply
  after insert on public.replies
  for each row execute function public.notify_reply();

drop trigger if exists trg_notify_follow on public.follows;
create trigger trg_notify_follow
  after insert on public.follows
  for each row execute function public.notify_follow();

drop trigger if exists trg_notify_message on public.messages;
create trigger trg_notify_message
  after insert on public.messages
  for each row execute function public.notify_message();

-- =============================================================================
-- 11) Row Level Security
--     public read: profiles, posts, replies, post_likes, post_reposts,
--                  reply_likes, poll_votes, follows, communities, community_members
--     owner only:  user_private_state, post_bookmarks, scheduled_posts
--     participants: conversations, messages
--     recipient:   notifications (อ่าน + อัปเดต read_at เท่านั้น)
-- =============================================================================
alter table public.profiles           enable row level security;
alter table public.user_private_state enable row level security;
alter table public.communities        enable row level security;
alter table public.community_members  enable row level security;
alter table public.posts              enable row level security;
alter table public.replies            enable row level security;
alter table public.post_likes         enable row level security;
alter table public.post_reposts       enable row level security;
alter table public.post_bookmarks     enable row level security;
alter table public.reply_likes        enable row level security;
alter table public.poll_votes         enable row level security;
alter table public.follows            enable row level security;
alter table public.scheduled_posts    enable row level security;
alter table public.conversations      enable row level security;
alter table public.messages           enable row level security;
alter table public.notifications      enable row level security;

-- profiles -------------------------------------------------------------------
drop policy if exists "profiles_select_public" on public.profiles;
create policy "profiles_select_public" on public.profiles
  for select using (true);

drop policy if exists "profiles_insert_own" on public.profiles;
create policy "profiles_insert_own" on public.profiles
  for insert with check (id = auth.uid());

drop policy if exists "profiles_update_own" on public.profiles;
create policy "profiles_update_own" on public.profiles
  for update using (id = auth.uid()) with check (id = auth.uid());
-- ไม่มี delete policy: ลบโปรไฟล์ผ่านการลบบัญชี Auth เท่านั้น

-- user_private_state ---------------------------------------------------------
drop policy if exists "private_state_select_own" on public.user_private_state;
create policy "private_state_select_own" on public.user_private_state
  for select using (user_id = auth.uid());

drop policy if exists "private_state_insert_own" on public.user_private_state;
create policy "private_state_insert_own" on public.user_private_state
  for insert with check (user_id = auth.uid());

drop policy if exists "private_state_update_own" on public.user_private_state;
create policy "private_state_update_own" on public.user_private_state
  for update using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "private_state_delete_own" on public.user_private_state;
create policy "private_state_delete_own" on public.user_private_state
  for delete using (user_id = auth.uid());

-- communities ----------------------------------------------------------------
drop policy if exists "communities_select_public" on public.communities;
create policy "communities_select_public" on public.communities
  for select using (true);

drop policy if exists "communities_insert_auth" on public.communities;
create policy "communities_insert_auth" on public.communities
  for insert with check (auth.uid() is not null and owner_id = auth.uid());

drop policy if exists "communities_update_owner" on public.communities;
create policy "communities_update_owner" on public.communities
  for update using (owner_id = auth.uid()) with check (owner_id = auth.uid());

drop policy if exists "communities_delete_owner" on public.communities;
create policy "communities_delete_owner" on public.communities
  for delete using (owner_id = auth.uid());

drop policy if exists "community_members_select_public" on public.community_members;
create policy "community_members_select_public" on public.community_members
  for select using (true);

drop policy if exists "community_members_insert_own" on public.community_members;
create policy "community_members_insert_own" on public.community_members
  for insert with check (user_id = auth.uid());

drop policy if exists "community_members_delete_own" on public.community_members;
create policy "community_members_delete_own" on public.community_members
  for delete using (user_id = auth.uid());

-- posts ----------------------------------------------------------------------
drop policy if exists "posts_select_public" on public.posts;
create policy "posts_select_public" on public.posts
  for select using (deleted_at is null or author_id = auth.uid());

drop policy if exists "posts_insert_own" on public.posts;
create policy "posts_insert_own" on public.posts
  for insert with check (author_id = auth.uid());

drop policy if exists "posts_update_own" on public.posts;
create policy "posts_update_own" on public.posts
  for update using (author_id = auth.uid()) with check (author_id = auth.uid());

drop policy if exists "posts_delete_own" on public.posts;
create policy "posts_delete_own" on public.posts
  for delete using (author_id = auth.uid());

-- replies --------------------------------------------------------------------
drop policy if exists "replies_select_public" on public.replies;
create policy "replies_select_public" on public.replies
  for select using (deleted_at is null or author_id = auth.uid());

drop policy if exists "replies_insert_own" on public.replies;
create policy "replies_insert_own" on public.replies
  for insert with check (author_id = auth.uid());

drop policy if exists "replies_update_own" on public.replies;
create policy "replies_update_own" on public.replies
  for update using (author_id = auth.uid()) with check (author_id = auth.uid());

drop policy if exists "replies_delete_own" on public.replies;
create policy "replies_delete_own" on public.replies
  for delete using (author_id = auth.uid());

-- post_likes / post_reposts (อ่านสาธารณะเพื่อแสดงจำนวนและรายชื่อ) -------------
drop policy if exists "post_likes_select_public" on public.post_likes;
create policy "post_likes_select_public" on public.post_likes
  for select using (true);

drop policy if exists "post_likes_insert_own" on public.post_likes;
create policy "post_likes_insert_own" on public.post_likes
  for insert with check (user_id = auth.uid());

drop policy if exists "post_likes_delete_own" on public.post_likes;
create policy "post_likes_delete_own" on public.post_likes
  for delete using (user_id = auth.uid());

drop policy if exists "post_reposts_select_public" on public.post_reposts;
create policy "post_reposts_select_public" on public.post_reposts
  for select using (true);

drop policy if exists "post_reposts_insert_own" on public.post_reposts;
create policy "post_reposts_insert_own" on public.post_reposts
  for insert with check (user_id = auth.uid());

drop policy if exists "post_reposts_delete_own" on public.post_reposts;
create policy "post_reposts_delete_own" on public.post_reposts
  for delete using (user_id = auth.uid());

-- post_bookmarks (ส่วนตัว เจ้าของเท่านั้น) --------------------------------------
drop policy if exists "post_bookmarks_select_own" on public.post_bookmarks;
create policy "post_bookmarks_select_own" on public.post_bookmarks
  for select using (user_id = auth.uid());

drop policy if exists "post_bookmarks_insert_own" on public.post_bookmarks;
create policy "post_bookmarks_insert_own" on public.post_bookmarks
  for insert with check (user_id = auth.uid());

drop policy if exists "post_bookmarks_delete_own" on public.post_bookmarks;
create policy "post_bookmarks_delete_own" on public.post_bookmarks
  for delete using (user_id = auth.uid());

-- reply_likes ------------------------------------------------------------------
drop policy if exists "reply_likes_select_public" on public.reply_likes;
create policy "reply_likes_select_public" on public.reply_likes
  for select using (true);

drop policy if exists "reply_likes_insert_own" on public.reply_likes;
create policy "reply_likes_insert_own" on public.reply_likes
  for insert with check (user_id = auth.uid());

drop policy if exists "reply_likes_delete_own" on public.reply_likes;
create policy "reply_likes_delete_own" on public.reply_likes
  for delete using (user_id = auth.uid());

-- poll_votes (อ่านสาธารณะเพื่อนับคะแนน, โหวต/เปลี่ยน/ถอนเฉพาะของตัวเอง) --------
drop policy if exists "poll_votes_select_public" on public.poll_votes;
create policy "poll_votes_select_public" on public.poll_votes
  for select using (true);

drop policy if exists "poll_votes_insert_own" on public.poll_votes;
create policy "poll_votes_insert_own" on public.poll_votes
  for insert with check (user_id = auth.uid());

drop policy if exists "poll_votes_update_own" on public.poll_votes;
create policy "poll_votes_update_own" on public.poll_votes
  for update using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "poll_votes_delete_own" on public.poll_votes;
create policy "poll_votes_delete_own" on public.poll_votes
  for delete using (user_id = auth.uid());

-- follows ----------------------------------------------------------------------
drop policy if exists "follows_select_public" on public.follows;
create policy "follows_select_public" on public.follows
  for select using (true);

drop policy if exists "follows_insert_own" on public.follows;
create policy "follows_insert_own" on public.follows
  for insert with check (follower_id = auth.uid());

drop policy if exists "follows_delete_own" on public.follows;
create policy "follows_delete_own" on public.follows
  for delete using (follower_id = auth.uid());

-- scheduled_posts (เจ้าของเท่านั้น) ---------------------------------------------
drop policy if exists "scheduled_select_own" on public.scheduled_posts;
create policy "scheduled_select_own" on public.scheduled_posts
  for select using (user_id = auth.uid());

drop policy if exists "scheduled_insert_own" on public.scheduled_posts;
create policy "scheduled_insert_own" on public.scheduled_posts
  for insert with check (user_id = auth.uid());

drop policy if exists "scheduled_update_own" on public.scheduled_posts;
create policy "scheduled_update_own" on public.scheduled_posts
  for update using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "scheduled_delete_own" on public.scheduled_posts;
create policy "scheduled_delete_own" on public.scheduled_posts
  for delete using (user_id = auth.uid());

-- conversations (เฉพาะผู้ร่วมสนทนา) ---------------------------------------------
drop policy if exists "conversations_select_participant" on public.conversations;
create policy "conversations_select_participant" on public.conversations
  for select using (auth.uid() in (participant_low, participant_high));

drop policy if exists "conversations_insert_participant" on public.conversations;
create policy "conversations_insert_participant" on public.conversations
  for insert with check (auth.uid() in (participant_low, participant_high));

drop policy if exists "conversations_update_participant" on public.conversations;
create policy "conversations_update_participant" on public.conversations
  for update using (auth.uid() in (participant_low, participant_high))
  with check (auth.uid() in (participant_low, participant_high));

-- messages (เฉพาะผู้ร่วมสนทนา; ส่งในชื่อตัวเองเท่านั้น) ----------------------------
-- หมายเหตุ: update อนุญาตผู้ร่วมสนทนาเพื่อตั้ง read_at / reaction
-- RLS จำกัดระดับคอลัมน์ไม่ได้ frontend ต้องส่งเฉพาะคอลัมน์ที่ควรแก้
drop policy if exists "messages_select_participant" on public.messages;
create policy "messages_select_participant" on public.messages
  for select using (auth.uid() in (sender_id, recipient_id));

drop policy if exists "messages_insert_sender" on public.messages;
create policy "messages_insert_sender" on public.messages
  for insert with check (
    sender_id = auth.uid()
    and exists (
      select 1 from public.conversations c
      where c.id = conversation_id
        and sender_id    in (c.participant_low, c.participant_high)
        and recipient_id in (c.participant_low, c.participant_high)
    )
  );

drop policy if exists "messages_update_participant" on public.messages;
create policy "messages_update_participant" on public.messages
  for update using (auth.uid() in (sender_id, recipient_id))
  with check (auth.uid() in (sender_id, recipient_id));

drop policy if exists "messages_delete_sender" on public.messages;
create policy "messages_delete_sender" on public.messages
  for delete using (sender_id = auth.uid());

-- notifications (ผู้รับอ่าน/อัปเดตเท่านั้น — ไม่มี insert/delete policy) -----------
drop policy if exists "notifications_select_own" on public.notifications;
create policy "notifications_select_own" on public.notifications
  for select using (user_id = auth.uid());

drop policy if exists "notifications_update_own" on public.notifications;
create policy "notifications_update_own" on public.notifications
  for update using (user_id = auth.uid()) with check (user_id = auth.uid());

-- =============================================================================
-- 12) Storage buckets: avatars / covers / media
--     อ่านสาธารณะ, เขียนเฉพาะโฟลเดอร์ของตัวเอง: <bucket>/<auth.uid()>/<filename>
-- =============================================================================
insert into storage.buckets (id, name, public)
values ('avatars', 'avatars', true),
       ('covers',  'covers',  true),
       ('media',   'media',   true)
on conflict (id) do update set public = excluded.public;

drop policy if exists "storage_public_read" on storage.objects;
create policy "storage_public_read" on storage.objects
  for select using (bucket_id in ('avatars', 'covers', 'media'));

drop policy if exists "storage_insert_own_folder" on storage.objects;
create policy "storage_insert_own_folder" on storage.objects
  for insert with check (
    bucket_id in ('avatars', 'covers', 'media')
    and auth.uid() is not null
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists "storage_update_own_folder" on storage.objects;
create policy "storage_update_own_folder" on storage.objects
  for update using (
    bucket_id in ('avatars', 'covers', 'media')
    and (storage.foldername(name))[1] = auth.uid()::text
  ) with check (
    bucket_id in ('avatars', 'covers', 'media')
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists "storage_delete_own_folder" on storage.objects;
create policy "storage_delete_own_folder" on storage.objects
  for delete using (
    bucket_id in ('avatars', 'covers', 'media')
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- =============================================================================
-- 13) Realtime — เพิ่มตารางเข้า publication supabase_realtime (ตรวจก่อน กัน error)
--     Realtime เคารพ RLS: ผู้ใช้เห็นเฉพาะแถวที่ policy อนุญาต
--     (messages/notifications/user_private_state จึงเห็นเฉพาะของตัวเอง)
-- =============================================================================
do $$
declare
  t text;
begin
  foreach t in array array[
    'posts', 'replies', 'profiles', 'post_likes', 'post_reposts',
    'follows', 'messages', 'notifications', 'user_private_state'
  ] loop
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = t
    ) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end;
$$;

-- =============================================================================
-- จบ schema — ตรวจผลใน Dashboard:
--   Table Editor: เห็น 16 ตาราง, ทุกตารางมี RLS เปิด
--   Storage: เห็น bucket avatars / covers / media (public)
--   Database > Replication: ตารางข้างต้นอยู่ใน supabase_realtime
-- =============================================================================
-- Grant Data API table privileges. RLS policies from the initial migration
-- still decide which rows each role can access.

grant usage on schema public to anon, authenticated;

grant select on table
  public.profiles,
  public.communities,
  public.community_members,
  public.posts,
  public.replies,
  public.post_likes,
  public.post_reposts,
  public.reply_likes,
  public.poll_votes,
  public.follows
to anon;

grant select, insert, update on table public.profiles to authenticated;
grant select, insert, update, delete on table public.user_private_state to authenticated;
grant select, insert, update, delete on table public.communities to authenticated;
grant select, insert, delete on table public.community_members to authenticated;
grant select, insert, update, delete on table public.posts to authenticated;
grant select, insert, update, delete on table public.replies to authenticated;
grant select, insert, delete on table public.post_likes to authenticated;
grant select, insert, delete on table public.post_reposts to authenticated;
grant select, insert, delete on table public.post_bookmarks to authenticated;
grant select, insert, delete on table public.reply_likes to authenticated;
grant select, insert, update, delete on table public.poll_votes to authenticated;
grant select, insert, delete on table public.follows to authenticated;
grant select, insert, update, delete on table public.scheduled_posts to authenticated;
grant select, insert, update on table public.conversations to authenticated;
grant select, insert, update, delete on table public.messages to authenticated;
grant select, update on table public.notifications to authenticated;

grant execute on function public.is_handle_available(text) to anon, authenticated;
grant execute on function public.ensure_profile(text, text) to authenticated;
grant execute on function public.increment_post_views(text) to anon, authenticated;
grant execute on function public.get_or_create_conversation(uuid) to authenticated;
-- Frontend sync uses upserts, which require UPDATE privilege even when the
-- final operation is an insert/delete. RLS remains the row-level guard.

grant select, insert, update, delete on table
  public.profiles,
  public.user_private_state,
  public.communities,
  public.community_members,
  public.posts,
  public.replies,
  public.post_likes,
  public.post_reposts,
  public.post_bookmarks,
  public.reply_likes,
  public.poll_votes,
  public.follows,
  public.scheduled_posts,
  public.conversations,
  public.messages,
  public.notifications
to authenticated;
-- Use the handle chosen in the signup form when it is valid and available.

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

-- ===== supabase/migrations/20261230070001_moderation_backend.sql =====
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

-- ===== supabase/migrations/20261230070002_scheduled_cron.sql =====
-- Server-side scheduled publishing with pg_cron.
-- The scheduled row id is reused as the post id, making retries idempotent.

alter table public.scheduled_posts
  add column if not exists published_post_id text,
  add column if not exists publish_attempts int not null default 0,
  add column if not exists last_error text,
  add column if not exists updated_at timestamptz not null default now();

drop trigger if exists trg_scheduled_posts_updated_at on public.scheduled_posts;
create trigger trg_scheduled_posts_updated_at
  before update on public.scheduled_posts
  for each row execute function public.set_updated_at();

create index if not exists idx_scheduled_due_unpublished
  on public.scheduled_posts (publish_at, created_at)
  where published_at is null;

create extension if not exists pg_cron;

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
begin
  for r in
    select s.id, s.user_id, s.payload, s.publish_at, pr.handle as author_handle
    from public.scheduled_posts s
    join public.profiles pr on pr.id = s.user_id
    where s.published_at is null
      and s.publish_at <= now()
      and pr.suspended_at is null
    order by s.publish_at asc, s.created_at asc
    limit greatest(1, least(coalesce(p_limit, 100), 500))
    for update of s skip locked
  loop
    begin
      update public.scheduled_posts
      set publish_attempts = publish_attempts + 1, last_error = null
      where id = r.id;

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
            last_error = 'post id already belongs to another author'
        where id = r.id;
        continue;
      end if;

      update public.scheduled_posts
      set published_at = now(), published_post_id = r.id, last_error = null
      where id = r.id and published_at is null;

      insert into public.notifications (user_id, actor_id, actor_handle, type, text, post_id)
      values (r.user_id, null, null, 'system',
              'โพสต์ที่ตั้งเวลาไว้เผยแพร่แล้ว', r.id);

      v_published := v_published + 1;
    exception when others then
      update public.scheduled_posts
      set last_error = left(sqlerrm, 500)
      where id = r.id;
    end;
  end loop;
  return v_published;
end;
$$;

revoke execute on function public.publish_due_scheduled_posts(int)
  from public, anon, authenticated;

-- Idempotent named job: replace any previous definition of this job only.
do $$
begin
  if exists (select 1 from cron.job where jobname = 'xfeed-publish-scheduled-posts') then
    perform cron.unschedule('xfeed-publish-scheduled-posts');
  end if;
  perform cron.schedule(
    'xfeed-publish-scheduled-posts',
    '* * * * *',
    'select public.publish_due_scheduled_posts(100);'
  );
end;
$$;

-- ===== supabase/migrations/20261230070003_web_push.sql =====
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

-- ===== supabase/migrations/20261230070004_storage_policies.sql =====
-- Explicit per-bucket Storage policies.
-- Public read for avatars/covers/media; authenticated write only in <auth.uid()>/...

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
  public = excluded.public,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- Remove the older combined policies so Dashboard/policy inspection is unambiguous.
drop policy if exists "storage_public_read" on storage.objects;
drop policy if exists "storage_insert_own_folder" on storage.objects;
drop policy if exists "storage_update_own_folder" on storage.objects;
drop policy if exists "storage_delete_own_folder" on storage.objects;

do $$
declare
  b text;
begin
  foreach b in array array['avatars', 'covers', 'media'] loop
    execute format('drop policy if exists %I on storage.objects', b || '_public_read');
    execute format(
      'create policy %I on storage.objects for select to anon, authenticated using (bucket_id = %L)',
      b || '_public_read', b
    );

    execute format('drop policy if exists %I on storage.objects', b || '_insert_own_folder');
    execute format(
      'create policy %I on storage.objects for insert to authenticated '
      || 'with check (bucket_id = %L and auth.uid() is not null '
      || 'and (storage.foldername(name))[1] = auth.uid()::text)',
      b || '_insert_own_folder', b
    );

    execute format('drop policy if exists %I on storage.objects', b || '_update_own_folder');
    execute format(
      'create policy %I on storage.objects for update to authenticated '
      || 'using (bucket_id = %L and (storage.foldername(name))[1] = auth.uid()::text) '
      || 'with check (bucket_id = %L and (storage.foldername(name))[1] = auth.uid()::text)',
      b || '_update_own_folder', b, b
    );

    execute format('drop policy if exists %I on storage.objects', b || '_delete_own_folder');
    execute format(
      'create policy %I on storage.objects for delete to authenticated '
      || 'using (bucket_id = %L and (storage.foldername(name))[1] = auth.uid()::text)',
      b || '_delete_own_folder', b
    );
  end loop;
end;
$$;

grant select on table storage.objects to anon, authenticated;
grant insert, update, delete on table storage.objects to authenticated;
grant select on table storage.buckets to anon, authenticated;

-- ===== supabase/migrations/20261230071401_push_bootstrap.sql =====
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

-- ===== Mirrors migration 20261230072700_service_role_grants.sql =====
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

-- ===== Mirrors migration 20261230084001_change_handle.sql =====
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

-- ===== Mirrors migration 20261230084700_fix_change_handle_ambiguity.sql =====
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

-- ===== supabase/migrations/20261230152000_skill_review_hardening.sql =====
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

-- ===== Mirrors migration 20261230160000_backend_security_hardening.sql =====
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
