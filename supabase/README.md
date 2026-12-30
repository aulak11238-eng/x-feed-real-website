# Supabase Backend สำหรับเว็บ X-like (GitHub Pages)

เว็บ: <https://aulak11238-eng.github.io/x-feed-real-website/>

โฟลเดอร์นี้มี 2 ไฟล์

| ไฟล์ | ใช้ทำอะไร |
|---|---|
| `schema.sql` | สร้างตาราง, RLS, trigger, Storage bucket และ Realtime ทั้งหมดในครั้งเดียว |
| `README.md` | คู่มือนี้ |

หลักการทำงาน: เว็บเป็น static บน GitHub Pages ใช้ Supabase Auth
(email/password + magic link) และ `supabase-js` โหลดเฉพาะเมื่อมี config
ถ้าไม่มี config เว็บยังทำงานแบบ local mode เดิม (localStorage) ได้
ข้อมูลจึง sync ข้ามเครื่อง/ข้ามเบราว์เซอร์ได้เมื่อ login บัญชีเดียวกัน

---

## 1) สร้าง Supabase project

1. เข้า <https://supabase.com/dashboard> แล้วกด **New project**
2. ตั้งชื่อ project เช่น `x-feed` เลือก region ใกล้ผู้ใช้ที่สุด
   (เช่น Singapore) และตั้งรหัสผ่านฐานข้อมูล — **เก็บรหัสนี้ไว้เอง
   ห้ามใส่ในเว็บหรือแชร์ให้ใคร**
3. รอ project สร้างเสร็จ (ประมาณ 1–2 นาที)

## 2) รัน SQL

1. ใน Dashboard ไปที่ **SQL Editor** → **New query**
2. เปิดไฟล์ `supabase/schema.sql` คัดลอก **ทั้งไฟล์** วางลงไป แล้วกด **Run**
3. ตรวจผล:
   - **Table Editor** เห็น 16 ตาราง และทุกตารางมี RLS เปิดอยู่
   - **Storage** เห็น bucket `avatars`, `covers`, `media` (public)
   - **Database → Replication** ตารางที่ระบุอยู่ใน `supabase_realtime`
4. รันไฟล์ซ้ำได้ถ้าจำเป็น (เขียนแบบ idempotent: `create ... if not exists`,
   ลบ policy/trigger เดิมก่อนสร้างใหม่, bucket ใช้ `on conflict`)
   แต่การรันซ้ำจะไม่ลบข้อมูลเดิม

> ถ้า Run แล้ว error ให้จดข้อความ error ทั้งบรรทัดไว้ก่อน
> อย่ารันคำสั่งลบตาราง (`drop table`) เองโดยไม่สำรองข้อมูล

## 3) ตั้งค่า Auth URL

ไปที่ **Authentication → URL Configuration**

| ช่อง | ค่า |
|---|---|
| Site URL | `https://aulak11238-eng.github.io/x-feed-real-website/` |
| Redirect URLs | `https://aulak11238-eng.github.io/x-feed-real-website/**` |
| Redirect URLs (เพิ่มอีกบรรทัด) | `http://localhost:8000/**` (สำหรับทดสอบในเครื่อง ปรับ port ตามที่ใช้จริง) |

ถ้าไม่ตั้งค่านี้ ลิงก์ยืนยันอีเมลและ magic link จะพากลับมาที่เว็บไม่ได้

## 4) เปิดวิธี login: email/password และ magic link

ไปที่ **Authentication → Providers → Email**

- เปิด **Enable Email provider**
- **Confirm email**: แนะนำให้เปิดไว้ ผู้ใช้ต้องกดลิงก์ยืนยันในอีเมลก่อน login
  ครั้งแรก (magic link ใช้ลิงก์ในอีเมลอยู่แล้ว)
- ช่วงทดสอบภายใน ถ้าอีเมลยืนยันมาช้าหรือติด rate limit ของอีเมลฟรี
  ปิด Confirm email ชั่วคราวได้ แต่ควรเปิดกลับก่อนเปิดให้คนอื่นใช้จริง
- Magic link ไม่ต้องตั้งค่าเพิ่ม ใช้ `signInWithOtp` ฝั่งเว็บได้เลย
  อย่าลืมส่ง `emailRedirectTo` เป็น URL ของเว็บ (ต้องอยู่ใน Redirect URLs ข้างบน)

## 5) เอา Project URL + publishable/anon key ใส่เว็บ

1. ไปที่ **Project Settings → API** (หรือ **Settings → API Keys**)
2. คัดลอก 2 ค่า:
   - **Project URL** เช่น `https://xxxxxxxx.supabase.co`
   - **Publishable key** (ขึ้นต้น `sb_publishable_...`) หรือ **anon key**
     แบบเดิม (JWT ขึ้นต้น `eyJ...`) — ใช้ตัวใดตัวหนึ่ง
3. ใส่ 2 ค่านี้ในจุด config ของ `index.html` ที่เตรียมไว้
   (placeholder `window.XFEED_SUPABASE_CONFIG.url` / `window.XFEED_SUPABASE_CONFIG.publishableKey` ที่ต้นไฟล์ `index.html`
   หรือชื่อที่ระบุไว้ในโค้ดหน้าเว็บ) แล้ว commit/push ขึ้น GitHub Pages

> ⚠️ **ห้ามใส่ `service_role` key ในเว็บเด็ดขาด**
> คีย์นี้ข้าม RLS ได้ทั้งหมด ใครเปิดดูซอร์สเว็บก็คัดลอกไปลบ/แก้ข้อมูล
> ของทุกคนได้ publishable/anon key ปลอดภัยที่จะเผยแพร่
> เพราะทุกตารางมี RLS คุมสิทธิ์อยู่แล้ว

## 6) โครงสร้างตาราง (ชื่อที่ frontend ใช้)

| ตาราง | เก็บอะไร | ใครอ่านได้ |
|---|---|---|
| `profiles` | `id, handle, display_name, bio, hue, avatar_url, cover_url, cover_hue, location, website, premium, created_at, updated_at` | ทุกคน |
| `user_private_state` | `user_id, settings, lists, communities (legacy), muted, blocked, reports, pinned_post_id, saved_draft, recent_searches, chat_drafts, grok_msgs, migrated_local_at, updated_at` (jsonb ตาม shape เดิม) | เจ้าของเท่านั้น |
| `posts` | `id (text), author_id, author_handle, body, media (jsonb), poll (jsonb), location, quote_post_id, community_id, reply_permission, view_count, created_at, edited_at, deleted_at` | ทุกคน (ยกเว้นที่ลบแล้ว) |
| `replies` | `id (text), post_id, author_id, author_handle, body, created_at, deleted_at` | ทุกคน (ยกเว้นที่ลบแล้ว) |
| `post_likes` / `post_reposts` | `user_id, post_id, created_at` | ทุกคน (ใช้นับจำนวน) |
| `post_bookmarks` | `user_id, post_id, created_at` | เจ้าของเท่านั้น |
| `reply_likes` | `user_id, reply_id, created_at` | ทุกคน |
| `poll_votes` | `user_id, post_id, option_index, created_at` | ทุกคน (ใช้นับคะแนน) |
| `follows` | `follower_id, following_id, following_handle, created_at` | ทุกคน |
| `scheduled_posts` | `id (text), user_id, payload (jsonb), publish_at, published_at, created_at` | เจ้าของเท่านั้น |
| `conversations` | `id (uuid), participant_low, participant_high, created_at, updated_at` | ผู้ร่วมสนทนา |
| `messages` | `id (text), conversation_id, sender_id, recipient_id, body, media (jsonb), reaction, read_at, created_at, deleted_at` | ผู้ร่วมสนทนา |
| `notifications` | `id (uuid), user_id (ผู้รับ), actor_id, actor_handle, type, text, post_id, read_at, created_at` | ผู้รับเท่านั้น |
| `communities` / `community_members` | ชุมชนสาธารณะแบบ normalized (`id` เป็น text ใช้ id เดิมได้) | ทุกคน |
| `profile_handle_history` | `old_handle (citext PK), user_id, changed_at` — handle เดิมที่ถูกจองไว้สำหรับ redirect ลิงก์/mention | ทุกคน (เขียนได้เฉพาะ RPC `change_handle`) |

หมายเหตุการออกแบบ:

- `posts.id`, `replies.id`, `messages.id`, `scheduled_posts.id` เป็น **text**
  ตาม id เดิมของ frontend (เช่น `u...`, `s1`) ไม่ต้องแปลงเป็น uuid
- `lists` ส่วนตัวเก็บใน `user_private_state.lists` (jsonb) เพื่อ sync ข้ามเครื่อง
  โดยไม่ต้องแยกตาราง ส่วนชุมชนสาธารณะใช้ตาราง `communities` จริง
  คอลัมน์ `user_private_state.communities` ไว้เก็บข้อมูลเดิมตอน migrate เท่านั้น
- จำนวน like/repost/reply/follower นับฝั่ง client ด้วย aggregate query
  (`select count`) ไม่เก็บตัวเลขซ้ำในตารางโพสต์ จะได้ไม่เพี้ยน
- ยอดวิวเพิ่มผ่าน `rpc('increment_post_views', { p_post_id })` เท่านั้น
- notification สร้างโดย trigger ฝั่ง server เมื่อมี like / repost / reply /
  follow / message — client insert notification ให้คนอื่นเองไม่ได้
- สมัคร Auth แล้ว trigger สร้าง `profiles` + `user_private_state` ให้อัตโนมัติ
  (handle ชั่วคราวจากอีเมล แก้ทีหลังได้) หรือเรียก
  `rpc('ensure_profile', { p_handle, p_display_name })` หลัง login
  และเช็ก handle ว่างด้วย `rpc('is_handle_available', { p_handle })`
- เปลี่ยน handle ด้วย `rpc('change_handle', { p_new_handle })` เท่านั้น
  (3–15 ตัว `A-Z a-z 0-9 _`, ไม่ซ้ำแบบ case-insensitive) RPC อัปเดต
  snapshot handle ใน posts/replies/follows/notifications, muted/blocked/
  list members ของทุกบัญชี และ payload โพสต์ตั้งเวลาใน transaction เดียว
  แล้วบันทึก handle เดิมลง `profile_handle_history` เพื่อให้ลิงก์
  `#/profile/<handle-เดิม>` และ @mention เดิมยัง resolve ได้ และกันผู้อื่น
  แย่งใช้ handle เดิม (เจ้าของเดิมเปลี่ยนกลับได้) เช็กสถานะระหว่างพิมพ์ด้วย
  `rpc('check_handle_availability', { p_handle })` ซึ่งคืน
  `invalid` / `current` / `available` / `taken` การแก้
  `profiles.handle` ตรงจาก client ถูก guard trigger ปฏิเสธ
- เปิดห้องแชทด้วย `rpc('get_or_create_conversation', { p_other_id })`
- Storage: อัปโหลดไฟล์ไปที่ `<bucket>/<auth.uid()>/<ชื่อไฟล์>` เท่านั้น
  เช่น `avatars/<uid>/avatar.png`, `media/<uid>/photo.jpg`
  อ่านไฟล์ได้สาธารณะผ่าน public URL แต่เขียนทับโฟลเดอร์คนอื่นไม่ได้
- Realtime เปิดสำหรับ `posts, replies, profiles, post_likes, post_reposts,
  follows, messages, notifications, user_private_state`
  และเคารพ RLS (เห็นเฉพาะแถวที่ตัวเองมีสิทธิ์)

## 7) ทดสอบสอง session (ยืนยันว่า sync จริง)

1. เปิดเว็บในเบราว์เซอร์ปกติ สมัครบัญชี A ด้วยอีเมลแรก ยืนยันอีเมล แล้ว login
2. โพสต์ข้อความ เปลี่ยนชื่อ/รูปโปรไฟล์ กด bookmark และแก้ settings
3. เปิดหน้าต่างไม่ระบุตัวตน (Incognito) หรือเบราว์เซอร์อีกตัว/มือถือ
   login บัญชี A เดิม — ต้องเห็นโพสต์ โปรไฟล์ bookmark และ settings ชุดเดียวกัน
4. สมัครบัญชี B ในอีก session แล้วให้ B กด like / follow / reply / ส่ง DM ถึง A
5. กลับไป session A: ต้องเห็น notification และข้อความ DM
   (ถ้า Realtime ทำงานจะเห็นโดยไม่ต้อง refresh)
6. ลอง logout แล้วเปิดเว็บแบบไม่มี config / ไม่ login:
   เว็บต้องยังใช้ local mode เดิมได้ ไม่พัง

## 8) ข้อจำกัดที่ต้องรู้

- **Scheduled posts**: schema เก็บโพสต์ตั้งเวลาไว้ให้ แต่ไม่มีตัวจับเวลา
  ฝั่ง server — โพสต์จะถูกเผยแพร่เมื่อผู้ใช้เปิดเว็บหลังถึงเวลาเท่านั้น
  (ถ้าต้องการให้โพสต์เองแม้ปิดเว็บ ต้องเพิ่ม `pg_cron` หรือ Edge Function ภายหลัง)
- **Push notification**: ไม่มีในชุดนี้ มีเฉพาะ notification ในเว็บ
  (ตาราง `notifications` + Realtime) การแจ้งเตือนบนมือถือต้องทำแยก
- **Premium**: คอลัมน์ `profiles.premium` มี trigger กันไม่ให้ client
  ตั้งเอง เปลี่ยนได้เฉพาะจาก SQL Editor / service_role
  เช่น `update public.profiles set premium = true where handle = 'ชื่อผู้ใช้';`
  ระบบจ่ายเงินจริงยังไม่ได้เชื่อม
- **Grok**: ประวัติแชทเก็บใน `user_private_state.grok_msgs` เพื่อ sync
  แต่ตัว AI ตอบจริงยังเป็นฝั่ง client/จำลอง ไม่ได้เรียก API ภายนอกผ่าน schema นี้
- **อีเมลฟรีของ Supabase** มี rate limit ส่งอีเมลยืนยัน/magic link ต่อชั่วโมง
  ถ้าใช้จริงจังควรตั้ง Custom SMTP ใน **Authentication → Emails**
- โพสต์ seed/ตัวอย่างใน local mode ไม่มีแถวในฐานข้อมูลจริง
  การ like/reply โพสต์ seed จากบัญชีจริงจะอ้างอิง `post_id` ที่ไม่มีอยู่
  frontend ต้องแยกโพสต์ seed ออกจากโพสต์จริง หรือ seed ลงฐานข้อมูลก่อน

## 9) Backup และ Rollback

- **Backup**: Supabase แผนฟรีไม่มี point-in-time recovery
  ก่อนแก้ schema ครั้งใหญ่ ให้ export ข้อมูลสำคัญจาก
  **Table Editor → Export** (CSV) หรือใช้ `pg_dump` ด้วย connection string
  จาก **Project Settings → Database** (เก็บรหัสผ่านฐานข้อมูลไว้เอง)
- **Rollback ฝั่งเว็บ**: ลบ/เว้นว่าง config (`window.XFEED_SUPABASE_CONFIG` /
  publishable key) แล้ว push ใหม่ เว็บจะกลับไป local mode ทันที
  โดยข้อมูลใน Supabase ยังอยู่ครบ
- **Rollback ฝั่งฐานข้อมูล**: schema นี้เพิ่มตารางใหม่เท่านั้น ไม่แก้ตารางเดิม
  ของ Supabase ถ้าต้องการถอดออกทั้งหมด ให้ backup ก่อน แล้วจึง
  `drop table` ตารางในข้อ 6 ตามลำดับย้อน (ตารางลูกก่อนตารางแม่)
  และลบ bucket ใน Storage — ทำเฉพาะเมื่อแน่ใจว่าไม่ใช้ข้อมูลแล้ว
  เพราะลบแล้วกู้คืนไม่ได้

## 10) ตั้งค่าหลัง deploy รอบ cron/moderation/push

Migration ใหม่:

| ไฟล์ | เนื้อหา |
|---|---|
| `20261230070001_moderation_backend.sql` | roles/reports/audit, hidden/suspended, RLS/grants/RPC |
| `20261230070002_scheduled_cron.sql` | `pg_cron` ทุก 1 นาที, publish แบบ idempotent |
| `20261230070003_web_push.sql` | push subscriptions/outbox, `pg_net` + Vault webhook แบบ optional |
| `20261230070004_storage_policies.sql` | Storage policies แยก bucket + limits/MIME |
| `20261230071401_push_bootstrap.sql` | ตาราง private `app_private_config`, RPC public/private config, bootstrap แบบล็อกครั้งแรก, claim subscription/outbox, trigger+cron เรียก `send-push` โดยไม่ฝัง secret |
| `20261230072700_service_role_grants.sql` | grant สิทธิ์ `service_role` แบบแคบที่สุดให้ Edge Functions (ดูหัวข้อถัดไป) |

หลัง push ขึ้น `main` ให้ตรวจใน Dashboard:

1. **Database → Migrations** ว่า migration ทุกไฟล์ในตารางข้างบน apply สำเร็จ
2. **Database → Cron** มี job `xfeed-publish-scheduled-posts` schedule `* * * * *`
   และ run ล่าสุดไม่ error
3. **Storage → Policies** เห็น policy แยก `avatars_*`, `covers_*`, `media_*`
   (public read + insert/update/delete เฉพาะโฟลเดอร์เจ้าของ)
4. **Edge Functions** มี `send-push`, `push-bootstrap`, `ai-assistant`, `premium-checkout`, `stripe-webhook`
   ถ้า GitHub integration ไม่ deploy functions ให้ deploy ผ่าน Dashboard/CLI
   อย่าถือว่าไฟล์ใน repo = function live จนกว่าจะเห็นใน Dashboard

### สิทธิ์ service_role ของ Edge Functions (สำคัญ)

service role ข้าม RLS ได้ แต่ยังต้องมี table privilege จึงจะอ่าน/เขียนตาราง
ผ่าน Data API ได้ ถ้า migration ไม่ grant จะเจอ
`permission denied for table ...` ตอน Edge Function ทำงานจริง
(เกิดจริงบน production ตอน Web Push bootstrap ต้องรัน grant เฉพาะหน้า
ใน SQL Editor ก่อนจึงผ่าน) migration
`20261230072700_service_role_grants.sql` บันทึกสิทธิ์ที่จำเป็นลง repo แล้ว
โดยตรวจทุก caller และให้แคบที่สุด:

- `select` บน `public.user_roles` สำหรับ `isAdmin()` ใน
  `push-bootstrap`/`send-push`
- `select, update, delete` บน `public.push_subscriptions` สำหรับ
  `send-push` อ่าน subscription ประทับเวลาสำเร็จ/ล้มเหลว และลบ endpoint
  ที่หมดอายุ (404/410)
- `select, update` บน `public.push_outbox` สำหรับประทับสถานะ/backoff
  หลัง claim แถวผ่าน RPC
- `execute` RPC `get_push_private_config()`,
  `store_push_bootstrap(...)`, `claim_push_outbox(...)`
  (re-assert จาก migration bootstrap ให้เป็น checklist เดียว)

สิทธิ์ที่จงใจไม่ให้: insert เข้า `push_subscriptions`/`push_outbox` และ
delete จาก `push_outbox` เพราะไม่มีโค้ด service role ใช้ migration
จึง revoke สิทธิ์ส่วนเกินจาก grant ฉุกเฉินบน production ออกเมื่อ apply ส่วน `ai-assistant` ไม่ใช้ service role แตะตาราง ส่วน Premium ใช้สิทธิ์แคบตาม migration Stripe moderation RPC เป็น security definer
สำหรับ authenticated และ pg_cron/trigger รันด้วยเจ้าของ job
จึงไม่ต้อง grant เพิ่ม ตาราง `app_private_config` มี grant ให้
service role อยู่แล้วจาก migration bootstrap สำหรับการ rotate คีย์
โดยผู้ดูแล ส่วน Edge Functions เข้าถึงผ่าน RPC เท่านั้น

### แต่งตั้งผู้ดูแลคนแรก

หน้าเว็บยกสิทธิ์ให้ตัวเองไม่ได้ ให้ผู้ดูแล project รัน SQL ใน Dashboard
โดยแทน UUID ด้วย UUID จริงจาก **Authentication → Users**:

```sql
insert into public.user_roles (user_id, role)
values ('<USER_UUID>', 'admin')
on conflict (user_id, role) do nothing;
```

จากนั้น logout/login หรือกดดึงข้อมูลล่าสุด แล้วเปิด `#/moderation`

### เปิด Web Push จริง (bootstrap อัตโนมัติ ไม่ต้องพิมพ์ secret)

เงื่อนไขก่อน: deploy migration `20261230071401_push_bootstrap.sql` และ
Edge Functions `push-bootstrap` + `send-push` แล้ว และบัญชีที่จะกดตั้งค่าต้องมี
role `admin` ใน `user_roles` (แต่งตั้งตามหัวข้อก่อนหน้า)

1. เปิดเว็บแบบ HTTPS แล้ว login ด้วยบัญชี admin
2. ไป **Settings → การแจ้งเตือนแบบ Push** เว็บจะตรวจสถานะจาก backend เอง
   ถ้ายังไม่ตั้งค่าและบัญชีเป็น admin จะเห็นปุ่ม **ตั้งค่า Web Push อัตโนมัติ**
3. กดปุ่มและยืนยัน เซิร์ฟเวอร์สร้าง VAPID key pair + webhook secret เอง
   เก็บในตาราง private `app_private_config` (RLS เปิด ไม่มี policy ให้
   anon/authenticated และ revoke สิทธิ์ตารางทั้งหมด) ผ่าน RPC ที่ service
   role เท่านั้นเรียกได้ การตั้งค่าล็อกหลังครั้งแรก กดซ้ำหรือแข่งกันกดก็สร้าง
   ทับ/rotate จากหน้าเว็บไม่ได้ และ private key ไม่ถูกส่งกลับมาที่เบราว์เซอร์
4. เว็บดึงเฉพาะ VAPID **public key** ผ่าน RPC `get_public_app_config()`
   อัตโนมัติ ไม่ต้องแก้ `index.html` จากนั้นผู้ใช้แต่ละคนกด **เปิด Web Push**
   บนอุปกรณ์ของตัวเองและกด **ทดสอบส่งจากเซิร์ฟเวอร์**
5. notification ใหม่จะเข้า `push_outbox` แล้ว trigger เรียก `send-push`
   ทันทีผ่าน `pg_net` โดยอ่าน function URL + webhook secret จาก private
   config ตอน runtime ส่วน cron `xfeed-push-outbox-delivery` ทุก 1 นาที
   เก็บตกแถวที่ค้าง/ล้มเหลว (claim แบบ atomic, retry สูงสุด 5 ครั้งพร้อม
   backoff) จึงไม่ต้องตั้ง Vault หรือพิมพ์ secret ใด ๆ
6. บน iPhone/iPad ต้อง Add to Home Screen/ติดตั้ง PWA ก่อน Web Push จึงทำงาน

ทางเลือกสำรองสำหรับผู้ดูแลที่ต้องการจัดการเอง: ตั้ง Edge Function secrets
`VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT`,
`PUSH_WEBHOOK_SECRET` และ Vault `xfeed_push_function_url` /
`xfeed_push_webhook_secret` แทนได้ ระบบจะใช้ private config จาก bootstrap
ก่อนเสมอ ถ้ามีทั้งสองชุดจะไม่สร้างคีย์ชุดที่สองทับ

การ rotate คีย์จงใจไม่เปิดให้เรียกจาก client: ผู้ดูแล project ต้องลบแถว
singleton ใน `app_private_config` ผ่าน Dashboard/service role เอง แล้วให้
admin bootstrap ใหม่ และผู้ใช้ต้องเปิด Web Push ใหม่ทุกอุปกรณ์

ถ้ายังไม่ bootstrap notification จะเข้า `push_outbox` รอไว้ แต่ยังไม่ส่งถึงอุปกรณ์

### เปิด AI provider จริง

ตั้ง Edge Function secrets:

- `AI_PROVIDER_URL` เช่น base URL แบบ OpenAI-compatible
- `AI_API_KEY`
- `AI_MODEL`

แล้วกด “ตรวจสถานะ AI provider” ในหน้า Grok/ผู้ช่วย ถ้าสถานะ configured
คำถามจะส่งผ่าน Edge Function ไม่ส่ง API key ไป frontend
ผู้ช่วยนี้ยังไม่ใช่ Grok/X อย่างเป็นทางการ

### Premium/payment ด้วย Stripe

Migration `20261230144932_stripe_premium.sql` สร้างตาราง
`premium_customers`, `premium_subscriptions`, `premium_checkout_sessions`,
`premium_entitlements`, `payment_events` พร้อม RLS/grants, cron หมดอายุ
Premium ทุก 1 นาที และ realtime สำหรับ entitlement ของเจ้าของบัญชี
Edge Function `premium-checkout` สร้าง Stripe Checkout/Customer Portal
ส่วน `stripe-webhook` (`verify_jwt = false`) ตรวจ `Stripe-Signature`
จาก raw body ก่อนอัปเดตสิทธิทุกครั้ง

แผนที่รองรับ:

- บัตรเครดิต/เดบิต: subscription รายเดือน THB ต่ออายุอัตโนมัติ
- PromptPay: จ่ายครั้งเดียว Premium 30 วัน ไม่ต่ออายุอัตโนมัติ
  (Stripe PromptPay บันทึกวิธีจ่าย/ตัดซ้ำอัตโนมัติไม่ได้)

สิ่งที่ผู้ดูแลต้องทำเองใน Stripe Dashboard (ห้ามส่ง secret ในแชต):

1. สร้าง/เข้าสู่ระบบ Stripe account ประเทศ Thailand และยืนยันธุรกิจ
   ข้อมูลภาษี และบัญชีธนาคารสำหรับรับเงินให้ครบก่อนเปิด live mode
2. เปิด Payment methods: Cards และ PromptPay
3. สร้าง Product Premium และ Price THB สองแบบ: recurring monthly
   สำหรับบัตร และ one-time สำหรับ PromptPay 30 วัน
   ราคาต้องเป็นราคาที่ผู้ดูแลตัดสินใจเอง เว็บไม่กำหนดราคาแทน
4. ตั้ง Customer Portal ให้ลูกค้ายกเลิก subscription และอัปเดตวิธีจ่ายได้
5. สร้าง webhook endpoint ไปที่
   `https://<PROJECT_REF>.supabase.co/functions/v1/stripe-webhook`
   เลือก events: `checkout.session.completed`,
   `checkout.session.async_payment_succeeded`,
   `checkout.session.async_payment_failed`, `checkout.session.expired`,
   `customer.subscription.created`, `customer.subscription.updated`,
   `customer.subscription.deleted`, `invoice.paid`,
   `invoice.payment_failed`, `charge.refunded`
6. ตั้ง Edge Function secrets ใน Supabase Dashboard เท่านั้น:
   `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`, `STRIPE_PRICE_ID`,
   `STRIPE_PROMPTPAY_PRICE_ID`, `XFEED_SITE_URL`
   หรือแทน Price IDs ด้วย `STRIPE_PREMIUM_AMOUNT_SATANG`
   (จำนวนเต็มสตางค์ ขั้นต่ำ 1000 = 10 บาท) เพื่อให้เซิร์ฟเวอร์สร้าง Price จากยอดนั้น
7. ทดสอบด้วย Stripe test mode ก่อน: บัตรทดสอบ, PromptPay QR ทดสอบ,
   webhook delivery สำเร็จ, สิทธิเปิดหลัง webhook, ยกเลิกผ่าน Portal
   และ refund แล้วสิทธิ PromptPay ถูกถอน จากนั้นจึงสลับ live secrets/prices

ห้ามใส่ `STRIPE_SECRET_KEY` หรือ `STRIPE_WEBHOOK_SECRET` ใน frontend,
GitHub repo, เอกสาร หรือแชต

### เปลี่ยน @handle (migrations `20261230084001_change_handle.sql` + `20261230084700_fix_change_handle_ambiguity.sql`)

หลัง deploy migration นี้ ผู้ใช้ที่ login แล้วเปลี่ยน handle ได้ที่
**โปรไฟล์ → แก้ไขโปรไฟล์ → ชื่อผู้ใช้ (@handle)** ไม่ต้องตั้งค่า Dashboard
เพิ่ม ตรวจบน production โดยเปลี่ยนเป็น handle ที่ต้องการ แล้วเช็กว่า
โพสต์เดิมแสดง handle ใหม่ ลิงก์ `#/profile/<handle-เดิม>` ยังเปิดโปรไฟล์เดิม
บัญชีอื่นใช้ handle เดิมไม่ได้ และ reload/อีกเครื่องเห็น handle ใหม่หลัง sync

> Production bug fix: migration `20261230084001` ประกาศตัวแปร PL/pgSQL
> ชื่อ `old_handle` ชนกับคอลัมน์ `profile_handle_history.old_handle`
> ทำให้ RPC ตอบ `column reference "old_handle" is ambiguous`
> Migration `20261230084700_fix_change_handle_ambiguity.sql` replace
> ฟังก์ชันที่เกี่ยวข้องทั้งหมด โดยใช้ตัวแปร `v_old_handle`, `v_uid`,
> `v_profile`, `v_candidate` และ qualify คอลัมน์ด้วย alias (`p.handle`,
> `h.old_handle`, `h.user_id` เป็นต้น) ไม่แก้ migration เดิมที่ apply แล้ว

## Manual Premium (TrueMoney / slip)

Deploy `premium-manual` with JWT verification. Optional env:
`PREMIUM_PRICE_SATANG=9900`, `PREMIUM_RECEIVER_PHONE=0969732390`,
`PREMIUM_EXPECTED_RECEIVER_NAME`, `PREMIUM_EXPECTED_BANK_CODE`,
`PREMIUM_EXPECTED_ACCOUNT_NO`. No API key is required by the two provider
endpoints supplied by the owner. Gift links and slip files pass through the
Edge Function only; database replay records contain hashes and minimal
metadata, not links, images, or names.

## Skill-review hardening migration (2026-12-30)

Apply `migrations/20261230152000_skill_review_hardening.sql` through the
GitHub integration (push to `main`), then redeploy the changed Edge
Functions `premium-manual`, `stripe-webhook`, `ai-assistant` (and `_shared`).
It adds atomic Premium grant RPCs (`grant_manual_entitlement`,
`grant_promptpay_entitlement`, `claim_payment_event`, service-role only),
RLS InitPlan wrapping on feed policies, the restored message-recipient
participant check, column guard triggers, report-race handling, push retry
caps, scheduled-post attempts/backoff/dead-letter, indexes, and the missing
realtime publication tables. `schema.sql` is a fresh-project bootstrap only;
do not paste the whole file over production.

## Backend security hardening (migration `20261230160000`, 2026-12-30)

**Deploy order matters:** apply
`migrations/20261230160000_backend_security_hardening.sql` first, then
redeploy all Edge Functions (`ai-assistant`, `premium-checkout`,
`premium-manual`, `push-bootstrap`, `send-push`, `stripe-webhook`, plus
`_shared/http.ts` and `_shared/stripe.ts`). `ai-assistant` fails closed
(HTTP 503, provider not called) until `consume_ai_rate_limit()` exists.
`schema.sql` only mirrors the migration for fresh projects; do not paste it
over production.

### Edge Functions: CORS, body caps, error hygiene

- CORS is an allowlist in `_shared/http.ts`: only
  `https://aulak11238-eng.github.io`, `http://localhost[:port]`,
  `http://127.0.0.1[:port]`, and Origin `null` (file:// use; no credentialed
  CORS is ever emitted, and sensitive modes still need a JWT/webhook
  secret/Stripe signature). A present-but-disallowed Origin gets HTTP 403
  before handler logic. Requests with no Origin (Stripe webhook, pg_net
  cron/trigger calls) are processed normally and get no
  `Access-Control-Allow-Origin` back.
- Request bodies are size-capped before JSON/form/text parsing, counting the
  stream so a missing/lying `Content-Length` cannot bypass it:
  `premium-manual` slip form 5.5MB (image itself still ≤5MB), `ai-assistant`
  JSON 64KB, `stripe-webhook` raw body 1MB, all other JSON bodies 16KB.
  Oversized requests get HTTP 413 `payload_too_large`. Upstream provider
  responses (AI/Stripe/TrueMoney/slip) are also capped before parsing.
- Error responses never contain internal `error.message` values
  (`push-bootstrap`, `send-push` were fixed; provider error codes in
  `premium-manual` are allowlist-sanitized). Details go to server logs only.
  `push_outbox.last_error` now stores generic codes because the row owner
  can read it.

### Rate limits

- AI: per-user sliding windows in Postgres (`ai_request_log` +
  service-role-only `consume_ai_rate_limit()`, advisory-locked). Defaults
  10/minute and 200/day; override with Edge Function env
  `AI_RATE_LIMIT_PER_MINUTE` / `AI_RATE_LIMIT_PER_DAY` (RPC clamps to
  1–100 and 1–10000). Over-limit returns HTTP 429 with `Retry-After`.
  Status mode does not consume quota.
- Posts/replies/messages: BEFORE INSERT triggers count only authenticated
  inserts of genuinely new row ids with a fresh `created_at`, so the
  client's bulk upsert re-sync of existing rows and backdated (>1 hour)
  local-history migration do not consume quota. Caps per user: posts
  15/10min + 60/hour, replies 30/10min + 120/hour, messages 60/10min +
  300/hour; violations raise `rate_limited`. Scheduled-post publishing by
  cron is exempt. Known residual: deliberately backdating `created_at`
  evades the trigger (content is buried by timestamp; messages still
  notify). Likes/follows/reports are not covered by this migration.

### Reserved handles

`admin`, `support`, `official`, `premium`, `x`, `twitter`, and other system
names (see `is_reserved_handle()`, including `admin123`/`x_official`-style
variants) cannot be claimed via signup metadata, `ensure_profile()`, direct
profile insert, or `change_handle()` (error `handle_reserved`;
availability checks report them as taken). Signup with a reserved
requested/email-derived handle falls back to a generated handle instead of
failing. Existing holders are grandfathered: nothing is deleted or
force-renamed, availability returns `current` for them, and keeping or
re-casing their handle works; once they change away, the name cannot be
reclaimed. `@MaisonAnurak` is deliberately not reserved.

### Storage quota

Per user across `avatars`/`covers`/`media`: 200MB total and 2000 objects,
enforced by a trigger on `storage.objects` using metadata size, with the
declared MIME type checked against each bucket's `allowed_mime_types` and
per-file `file_size_limit` (backfilled only where previously unset; operator
bucket settings are never shrunk). Existing files are untouched, deletes
free quota, and non-growing replacements (e.g. a new avatar) always pass
even when over quota. `my_storage_usage()` returns the caller's own usage.
Limitation: Postgres cannot inspect file bytes in object storage, so this
checks the declared MIME type, not magic bytes; a mislabeled upload can
still be stored and is served with its declared content type. Real
magic-byte/re-encode validation would need an upload-proxy Edge Function.
If an object row is ever created without metadata size, it counts toward
the object cap but not the byte quota.
