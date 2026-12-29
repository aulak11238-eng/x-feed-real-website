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
-- ตารางทั้งหมด (public schema):
--   profiles, user_private_state, posts, replies,
--   post_likes, post_reposts, post_bookmarks, reply_likes, poll_votes,
--   follows, scheduled_posts, conversations, messages, notifications,
--   communities, community_members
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
