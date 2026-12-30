# เว็บไซต์ฟีดแบบ X (เว็บจริง standalone)

เว็บแอปไฟล์เดียว `index.html` เปิดตรงในเบราว์เซอร์ได้ทันที ไม่ต้องติดตั้งอะไร
และนำไปวางบน static hosting เพื่อให้มี URL ของตัวเองได้

เว็บที่เผยแพร่แล้ว: https://aulak11238-eng.github.io/x-feed-real-website/

Repository: https://github.com/aulak11238-eng/x-feed-real-website

รายละเอียดการตรวจทุกหน้า ทุกขั้นตอน ผลทดสอบ และข้อจำกัด: [DETAIL-CHECKLIST.md](DETAIL-CHECKLIST.md)

## เปิดใช้งานทันที

- ดับเบิลคลิกไฟล์ `index.html` เพื่อเปิดในเบราว์เซอร์ (ใช้ได้ทั้งคอมและมือถือ)
- หรือแตกไฟล์ `x-feed-real-website.zip` แล้วเปิด `index.html` ข้างใน

## Deploy ให้มี URL จริง (เลือกอย่างใดอย่างหนึ่ง)

### GitHub Pages

1. สร้าง repository ใหม่บน GitHub แล้วอัปโหลด `index.html` (และ `README.md` ถ้าต้องการ)
2. ไปที่ Settings → Pages → เลือก branch `main` และโฟลเดอร์ `/ (root)` → Save
3. รอสักครู่ เว็บจะอยู่ที่ `https://<ชื่อผู้ใช้>.github.io/<ชื่อ repo>/`

### Netlify / Vercel / Cloudflare Pages

1. สมัคร/เข้าสู่ระบบบริการที่เลือก
2. ลากโฟลเดอร์ที่มี `index.html` วางในหน้า deploy (Netlify Drop / Vercel / Cloudflare Pages Direct Upload)
3. ระบบจะสร้าง URL ให้ทันที เช่น `https://ชื่อเว็บ.netlify.app`

ไม่ต้องตั้งค่า build command ส่วนระบบบัญชี/sync เป็นตัวเลือกเสริมผ่าน Supabase ตามหัวข้อด้านล่าง

## ฟีเจอร์

- ฟีดแบบ X: แท็บ “สำหรับคุณ / กำลังติดตาม”, สำรวจ, แจ้งเตือน, ข้อความ, บุ๊กมาร์ก, ชุมชน, โปรไฟล์ และเมนูเพิ่มเติม
- โพสต์ข้อความ พร้อมวงแหวนนับตัวอักษร บันทึกฉบับร่างอัตโนมัติ และสิทธิ์ผู้ตอบกลับ
- แนบรูป/GIF/วิดีโอจากเครื่องสูงสุด 4 ชิ้น มีตัวอย่างก่อนโพสต์ ลบสื่อ และใส่คำอธิบาย ALT ได้
- สร้างโพล 2–4 ตัวเลือก โหวต/เปลี่ยนโหวต/ถอนโหวต และดูเปอร์เซ็นต์ผลโหวต
- เพิ่มสถานที่แบบเลือกจากรายการหรือพิมพ์เอง โดยไม่ขอสิทธิ์ตำแหน่งจริงจากอุปกรณ์
- อ้างอิงโพสต์ (quote), รีโพสต์, ถูกใจ, บุ๊กมาร์ก, ตอบกลับ, แชร์, คัดลอกลิงก์ และส่งโพสต์ในข้อความ
- แก้ไข ปักหมุด และลบโพสต์ของตัวเองผ่านเมนูจุดสามจุด พร้อมหน้าต่างยืนยันและปุ่มกู้คืนหลังลบ
- ซ่อนโพสต์ ปิดเสียง บล็อก และรายงานโพสต์ในเครื่อง พร้อมจัดการบัญชีที่ปิดเสียง/บล็อกในการตั้งค่า
- ค้นหาโพสต์ ผู้ใช้ แฮชแท็ก และการกล่าวถึง พร้อมประวัติค้นหาล่าสุด ล้างคำค้น และตัวกรองยอดนิยม/ล่าสุด/ผู้ใช้/สื่อ
- การแจ้งเตือนแบบทั้งหมด/ยืนยันแล้ว/การกล่าวถึง กดเปิดรายการที่เกี่ยวข้อง และทำเครื่องหมายว่าอ่านทั้งหมดได้
- ข้อความ: ค้นหา เริ่มบทสนทนา แนบรูป ใส่อีโมจิ แสดงปฏิกิริยา ลบข้อความ ปิดเสียง/บล็อก/ลบบทสนทนา และบันทึกฉบับร่างแชท
- โปรไฟล์: แก้ชื่อ ประวัติ สถานที่ เว็บไซต์ รูปโปรไฟล์ และภาพปก; แท็บโพสต์/ตอบกลับ/สื่อ/ถูกใจ; ดูผู้ติดตามและกำลังติดตาม
- รายการ (Lists): ค้นหา สร้าง แก้ไข ลบ ปักหมุด เลือกสมาชิก (รวมตัวเอง) และดูฟีดเฉพาะรายการ
- ชุมชน (Communities): ค้นหา สร้าง แก้ไข/ลบชุมชนของตัวเอง เข้าร่วม/ออก ดูสมาชิกและกฎ และโพสต์ในชุมชน
- ตั้งเวลาโพสต์: เลือกวันเวลา ดูคิว แก้ไข ยกเลิก หรือโพสต์เลย โดยเก็บสื่อ โพล สถานที่ และการอ้างอิงไว้ครบ
- การตั้งค่าการแสดงผล: ธีมดำ/สลัว/สว่าง สีเน้น ขนาดตัวอักษร ลดการเคลื่อนไหว และเล่นวิดีโออัตโนมัติ
- ส่งออก/นำเข้าข้อมูลเป็น JSON พร้อมตรวจ schema, sanitize, สำรองข้อมูลก่อนแทนที่ และย้อนกลับเมื่อบันทึกไม่สำเร็จ
- ลิงก์ตรงแบบ hash เช่น `#/post/<id>`, `#/profile/<handle>`, `#/chat/<id>`, `#/explore?q=<คำค้น>`, `#/settings` พร้อมหน้าไม่พบข้อมูลและจำตำแหน่งเลื่อนเมื่อย้อนกลับ
- ซิงก์สถานะระหว่างแท็บของเบราว์เซอร์เดียวกันผ่าน `storage` event และเตือนเมื่อพื้นที่ข้อมูลใกล้เต็ม
- รองรับคีย์บอร์ด โฟกัสในหน้าต่างโต้ตอบ ป้ายกำกับสำหรับโปรแกรมอ่านหน้าจอ และจอเล็กถึง 320px
- ผู้ช่วย AI แสดงสถานะการเชื่อมต่อชัดเจน และ Premium ชำระผ่าน Stripe เมื่อผู้ดูแลเปิดใช้งาน

## ข้อจำกัดที่ควรรู้

- ถ้ายังไม่เติม Supabase config หรือยังไม่เข้าสู่ระบบ ข้อมูลจะเก็บใน `localStorage`
  ของเบราว์เซอร์เครื่องนั้นเท่านั้น ไม่ sync ข้ามเครื่อง และหายเมื่อล้างข้อมูลเบราว์เซอร์
  เมื่อเชื่อม Supabase และ login แล้ว ข้อมูลหลักจะ sync ผ่าน backend ตามหัวข้อระบบบัญชีด้านล่าง
- โพสต์ตั้งเวลาในโหมด local จะเผยแพร่เมื่อเปิดเว็บอยู่/เปิดครั้งถัดไป
  ส่วนเมื่อ login และคิว sync แล้ว server cron จะเผยแพร่ให้แม้ปิดเว็บอยู่
- สื่อที่แนบถูกเก็บเป็น data URL ในเครื่อง จึงจำกัดขนาดไฟล์และงบพื้นที่รวมไว้เพื่อไม่ให้เกินโควตา
  ของเบราว์เซอร์ วิดีโอแนบได้เพียงชิ้นเดียวและไม่ผสมกับสื่ออื่น หากไฟล์ใหญ่เกิน เว็บจะแจ้งเตือนให้เลือกไฟล์เล็กลง
- การเปิดหลายแท็บจะโหลดสถานะล่าสุดจากแท็บอื่น แต่ไม่ใช่การ sync ข้ามเครื่องหรือการแก้ไขพร้อมกันแบบเรียลไทม์
- ฟีด เทรนด์ คำแนะนำติดตาม ชุมชน และข้อความใช้ข้อมูลจริงจากบัญชีในเว็บ ไม่มีโพสต์/บัญชี/เทรนด์ตัวอย่างปนอยู่
- เว็บใช้ไอคอน SVG และภาพนามธรรมที่สร้างในไฟล์ ไม่ใช้โลโก้ X จริง ภาพบุคคลจริง หรือสื่อภายนอก

## ระบบบัญชีและ sync ข้ามเครื่อง (Supabase)

โค้ดเตรียมเชื่อม Supabase ไว้แล้ว แต่ **ยังไม่เปิดใช้งานจนกว่าจะเติม config ของ project จริง**
ถ้าเว้น config ว่าง เว็บจะทำงานแบบ local mode เดิมและแสดงสถานะชัดเจนในหน้า Settings

เมื่อเชื่อม project จริงและเข้าสู่ระบบ ระบบรองรับ:

- สมัครบัญชีด้วยอีเมล/รหัสผ่าน, เข้าสู่ระบบ, ออกจากระบบ, magic link และลืม/ตั้งรหัสผ่านใหม่
- สร้างโปรไฟล์และ @handle ไม่ซ้ำ (3–15 ตัวอักษร) และเปลี่ยน @handle ทีหลังได้ที่ปุ่มแก้ไขโปรไฟล์
- sync โปรไฟล์ โพสต์ reply like repost bookmark follow poll vote และการตั้งค่าข้ามเครื่อง
- sync notifications, messages ระหว่างผู้ใช้จริง, lists, communities, scheduled posts, draft, muted/blocked/reports ผ่านตาราง/private state
- อัปโหลด avatar/cover/media ไป Supabase Storage เมื่อ sync
- Realtime subscription สำหรับโพสต์ โปรไฟล์ ปฏิสัมพันธ์ ข้อความ การแจ้งเตือน และการตั้งค่า
- ถ้ามีโพสต์ของตัวเองใน localStorage เดิม เว็บจะถามก่อนอัปโหลดขึ้นบัญชี 

### เปิดใช้งาน

1. สร้าง Supabase project
2. รัน [`supabase/schema.sql`](supabase/schema.sql) ใน SQL Editor
3. ตั้ง Auth Site URL เป็น `https://aulak11238-eng.github.io/x-feed-real-website/`
   และเพิ่ม Redirect URL เดียวกัน รวมถึง `http://localhost:*` ถ้าจะทดสอบ local
4. เติม Project URL และ publishable/anon key ใน `window.XFEED_SUPABASE_CONFIG` ที่ต้นไฟล์ `index.html`
   ดูรูปแบบใน [`config.example.js`](config.example.js)
5. อัปโหลด `index.html` ขึ้น GitHub Pages แล้วทดสอบสมัคร/เข้าสู่ระบบจากสองเบราว์เซอร์หรือสองเครื่อง

รายละเอียดลำดับตั้งค่า RLS, Storage, Realtime, backup และ rollback อยู่ใน
[`supabase/README.md`](supabase/README.md)

> ใช้เฉพาะ publishable/anon key ใน frontend เท่านั้น ห้ามใส่ `service_role` key,
> secret key หรือรหัสผ่านฐานข้อมูลลงใน repo เด็ดขาด ความปลอดภัยของข้อมูลพึ่ง Row Level Security ใน schema

### ข้อจำกัดของ backend เวอร์ชันเตรียมเชื่อม

- Scheduled cron/moderation/push/provider code เพิ่มแล้ว แต่ต้อง deploy และยืนยันบน Supabase จริงก่อนอ้างว่า production ทำงาน
- AI ภายนอกยังต้องตั้งค่า provider ส่วน Premium ใช้ Stripe checkout/webhook เมื่อผู้ดูแลตั้งค่าราคาและ secrets แล้ว
- Report โพสต์จริงเข้า moderation backend แล้ว ส่วน block/mute ยังเป็นค่าของบัญชีผู้ใช้

## สถานะ backend ปัจจุบัน

เชื่อม Supabase project `x-feed-real-website` (Singapore, Free plan) แล้ว ทดสอบสมัคร/login สองบัญชี โพสต์ข้ามบัญชี กดไลก์ sync และ handle ตอนสมัครผ่านจริงเมื่อ 2026-12-30

## Backend รอบล่าสุด: cron, moderation, Web Push และ provider integration

โค้ดชุดนี้เพิ่ม migration/Edge Function สำหรับข้อจำกัดเดิม โดยยังไม่ใส่ secret ลง repo:

- **Scheduled publishing ฝั่งเซิร์ฟเวอร์**: migration เปิด `pg_cron`, สร้าง job
  `xfeed-publish-scheduled-posts` ทุก 1 นาที และใช้ scheduled id เป็น post id
  เพื่อกันโพสต์ซ้ำ เมื่อ login หน้าเว็บจะไม่เผยแพร่คิว cloud เอง แต่จะ pull
  ผลจากเซิร์ฟเวอร์แทน โหมด local ยังเผยแพร่เมื่อเปิดเว็บตามเดิม
- **Moderation backend**: ตาราง `user_roles`, `content_reports`,
  `moderation_actions`, RPC รายงาน/ดำเนินการ, คิวผู้ดูแล `#/moderation`,
  ซ่อน/ลบ/กู้คืนโพสต์, ระงับ/เลิกระงับบัญชี และ audit log
  ผู้ใช้ทั่วไปอ่านได้เฉพาะรายงานของตัวเอง
- **Web Push infrastructure**: `sw.js`, `manifest.webmanifest`, icons,
  ตาราง `push_subscriptions`/`push_outbox`, UI เปิด/ปิด/ทดสอบ และ Edge Function
  `send-push`
- **Web Push bootstrap อัตโนมัติ**: admin กดปุ่มเดียวใน Settings แล้ว Edge
  Function `push-bootstrap` สร้าง VAPID key pair + webhook secret ฝั่งเซิร์ฟเวอร์
  เก็บในตาราง private `app_private_config` ที่ anon/authenticated เข้าถึงไม่ได้
  และล็อกหลังตั้งครั้งแรก เว็บดึงเฉพาะ public key จาก backend เอง
  ไม่ต้องพิมพ์หรือฝัง private key ในแชต/repo/frontend เลย
  (Edge Function secrets `VAPID_*`/`PUSH_WEBHOOK_SECRET` ยังใช้เป็น fallback ได้)
  notification trigger + cron ทุก 1 นาทีอ่าน URL/secret จาก private config
  ตอน runtime แล้วเรียก `send-push` ผ่าน `pg_net` โดย outbox claim แบบ
  atomic กันส่งซ้ำและมี retry/backoff
- **AI/Premium**: Edge Function `ai-assistant` (OpenAI-compatible) แสดงสถานะชัดเจน ส่วน Premium ใช้ Stripe Checkout: บัตรเป็นรายเดือนต่ออายุอัตโนมัติ PromptPay เป็นแพ็ก 30 วันจ่ายครั้งเดียว และเปิดสิทธิเฉพาะหลัง webhook ยืนยันการจ่าย
- **Storage**: migration สร้าง policy แยก bucket `avatars`/`covers`/`media`
  อ่านสาธารณะ เขียนเฉพาะโฟลเดอร์ `<auth.uid()>/...` พร้อม file size/MIME limits
- **service_role grants แบบแคบที่สุด**: migration
  `20261230072700_service_role_grants.sql` ให้สิทธิ์เฉพาะที่ Edge Functions
  ใช้จริง (`select` บน `user_roles`, `select/update/delete` บน
  `push_subscriptions`, `select/update` บน `push_outbox` และ execute RPC
  private config/bootstrap/claim outbox) เพราะ service role ข้าม RLS
  แต่ยังต้องมี table privilege ไม่งั้นเจอ `permission denied for table`
  ส่วน `ai-assistant` ไม่ใช้ service role แตะตาราง ส่วน Premium ใช้ service role แบบแคบตาม migration Stripe
  moderation RPC เป็น security definer สำหรับ authenticated และ cron
  รันด้วยเจ้าของ job จึงไม่ต้อง grant เพิ่ม
- **สถานะ production**: Web Push bootstrap บนเซิร์ฟเวอร์สำเร็จและล็อกแล้ว
  ระหว่างทางต้องรัน grant ฉุกเฉินเฉพาะหน้าใน SQL Editor ก่อนจึงผ่าน
  migration ข้างบนบันทึกสิทธิ์ที่จำเป็นลง repo ให้ตรง production แล้ว
  (แคบกว่าที่รันฉุกเฉิน และมี revoke ตัด insert/delete ที่โค้ดไม่ได้ใช้เมื่อ apply)
  แต่ยังไม่ยืนยันการส่งถึงอุปกรณ์จริงจนกว่าจะเปิด subscription
  บนเบราว์เซอร์ที่อนุญาตการแจ้งเตือนและทดสอบส่งผ่าน

สิ่งที่ต้องตั้งค่าใน Supabase Dashboard หลัง deploy อยู่ใน
[`supabase/README.md`](supabase/README.md) หัวข้อ “ตั้งค่าหลัง deploy รอบ cron/moderation/push”

## เปลี่ยนชื่อผู้ใช้ (@handle)

- แก้ไขโปรไฟล์มีช่อง **ชื่อผู้ใช้ (@handle)** ใช้ 3–15 ตัว `A-Z a-z 0-9 _`
  ตรวจรูปแบบและชื่อซ้ำ (ไม่สนตัวพิมพ์เล็ก/ใหญ่) แบบสดระหว่างพิมพ์
  พร้อมข้อความ error ภาษาไทยในฟอร์ม
- เมื่อ login อยู่ การเปลี่ยนชื่อเรียก RPC `change_handle` ฝั่งเซิร์ฟเวอร์เท่านั้น
  (แก้ `profiles.handle` ตรง ๆ จาก client ไม่ได้ มี guard trigger ป้องกัน)
  RPC อัปเดต snapshot ในโพสต์/reply/follows/notifications, รายการ
  muted/blocked/list ของผู้ใช้คนอื่น และ payload โพสต์ตั้งเวลาของตัวเอง
  ใน transaction เดียว ส่วนข้อความ @mention เดิมในเนื้อโพสต์ไม่ถูกเขียนทับ
- handle เดิมถูกบันทึกในตาราง `profile_handle_history` ลิงก์
  `#/profile/<handle-เดิม>` และ @mention เดิมจึงยังเปิดมาที่บัญชีเดิม
  และผู้อื่นสมัคร/เปลี่ยนมาใช้ handle เดิมไม่ได้ เจ้าของเดิมเปลี่ยนกลับได้
- Migration `20261230084700_fix_change_handle_ambiguity.sql` แก้ production error `column reference "old_handle" is ambiguous` โดยเปลี่ยนตัวแปร PL/pgSQL เป็นชื่อ `v_old_handle`/`v_uid` และ qualify คอลัมน์ด้วย alias ทุกจุด ต้อง deploy migration นี้ทับฟังก์ชันเดิมก่อนเปลี่ยน handle บน production
- โหมด local (ไม่ login) เปลี่ยน handle ในเครื่องได้เช่นกัน โดยตรวจซ้ำกับ
  บัญชีจริงที่โหลดมาและอัปเดตโพสต์/reply/list/บทสนทนาในเครื่องให้ตรงกัน

## Premium จ่ายเงินจริงด้วย Stripe

- **บัตรเครดิต/เดบิต**: Stripe Checkout แบบ subscription รายเดือน THB ต่ออายุอัตโนมัติ จัดการ/ยกเลิกผ่าน Stripe Customer Portal
- **PromptPay**: Stripe Checkout แบบจ่ายครั้งเดียว ได้ Premium 30 วัน ไม่ต่ออายุอัตโนมัติ เพราะ PromptPay บันทึกวิธีจ่ายหรือตัดซ้ำอัตโนมัติไม่ได้
- ราคาไม่ได้ hardcode ในเว็บ ผู้ดูแลกำหนดด้วย Stripe Price IDs หรือ `STRIPE_PREMIUM_AMOUNT_SATANG` ใน Edge Function secrets
- สิทธิ Premium เก็บใน `premium_entitlements` และเปิดเฉพาะหลัง `stripe-webhook` ตรวจลายเซ็น Stripe จาก raw body สำเร็จ การกลับมาที่หน้า success อย่างเดียวไม่เปิดสิทธิ
- ตาราง `premium_customers`, `premium_subscriptions`, `premium_checkout_sessions`, `premium_entitlements`, `payment_events` มี RLS และ idempotency สำหรับ webhook ที่ส่งซ้ำ
- Secrets ที่ต้องตั้งใน Supabase Edge Functions เท่านั้น: `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`, `STRIPE_PRICE_ID` (รายเดือน), `STRIPE_PROMPTPAY_PRICE_ID` (ครั้งเดียว) หรือใช้ `STRIPE_PREMIUM_AMOUNT_SATANG` แทน Price IDs และตั้ง `XFEED_SITE_URL` เป็น URL เว็บจริง ห้ามส่ง secret ในแชตหรือใส่ใน repo/frontend

ขั้นตอน Stripe Dashboard และ webhook อยู่ใน [`supabase/README.md`](supabase/README.md) หัวข้อ Premium/payment

## เก็บกวาดข้อมูลตัวอย่าง

เว็บไม่สร้างโพสต์ บัญชี เทรนด์ ชุมชน รายการ ข้อความ หรือการตอบกลับตัวอย่างอีกต่อไป ข้อมูล seed เดิมในเบราว์เซอร์จะถูกกรองออกเมื่อโหลดสถานะ ส่วนข้อมูลจริงของผู้ใช้ยังอยู่ เมื่อยังไม่มีข้อมูล หน้า Home/Explore/Messages/Lists/Communities จะแสดง empty state ภาษาไทยแทนข้อมูลสมมติ

## Premium 99 บาท: TrueMoney และสลิปโอน (ช่องทางหลัก)

- ราคาเริ่มต้น **99 บาท / 30 วัน** (`PREMIUM_PRICE_SATANG=9900`) เซิร์ฟเวอร์ตรวจยอดเอง ไม่เชื่อราคาจาก browser
- เบอร์รับเงิน `0969732390` (`PREMIUM_RECEIVER_PHONE`)
- TrueMoney: ผู้ใช้วางลิงก์ซองอั่งเปา Edge Function `premium-manual` เรียก `https://foryou.xworms.xyz/api.php` ฝั่งเซิร์ฟเวอร์เท่านั้น เก็บเฉพาะ SHA-256 hash ของ voucher code กันใช้ซ้ำ ไม่ log ลิงก์หรือชื่อ
- โอน PromptPay/ธนาคาร: อัปโหลดสลิป JPG/PNG/WEBP ไม่เกิน 5MB Edge Function ส่งต่อไป `https://slip.x-plan.xyz/api/verify` ตรวจยอดอย่างน้อย 99 บาท duplicate, ref_no ไม่เคยใช้, ผู้รับลงท้ายตรงเบอร์ และเวลาไม่เกิน 1 เดือน เก็บเฉพาะ hash ของ ref_no ไม่เก็บรูปสลิปหรือชื่อผู้โอน
- คำเตือนใน UI: รูปสลิป ชื่อ และ IP อาจถูกเก็บหรือส่งให้ผู้ดูแลร้านโดยผู้ให้บริการตรวจสลิป
- สำเร็จแล้วเปิด Premium 30 วัน หากมีสิทธิ์เดิมอยู่จะต่อจากวันหมดอายุเดิม
- Stripe ยังเป็นช่องทางเสริมแบบพับเก็บใน UI เมื่อผู้ดูแลตั้งค่าแล้วเท่านั้น บัตรเป็นรายเดือน recurring ส่วน PromptPay ผ่าน Stripe เป็น 30 วันจ่ายครั้งเดียว
- ตัวเลือก env เพิ่มเติมสำหรับสลิป: `PREMIUM_EXPECTED_RECEIVER_NAME`, `PREMIUM_EXPECTED_BANK_CODE`, `PREMIUM_EXPECTED_ACCOUNT_NO` หากต้องการให้ผู้ให้บริการตรวจชื่อ/บัญชีผู้รับเข้มขึ้น

## เก็บกวาด UI โปรไฟล์และเมนูมือถือ

- เมนูเพิ่มเติมไม่มี “ดาวน์โหลด index.html”, “เกี่ยวกับเว็บนี้” หรือปุ่มรีเซ็ตข้อมูลอีกต่อไป และลิงก์ “เกี่ยวกับ” ในแถบขวาถูกนำออก
- การล้างข้อมูลย้ายไป Settings ใน “โซนอันตราย” เป็น **ล้างข้อมูลในเครื่องนี้** เท่านั้น ไม่ลบโพสต์ โปรไฟล์ ข้อความ หรือ Premium บนคลาวด์ และเมื่อยังเข้าสู่ระบบอยู่ข้อมูลบัญชีจะ sync กลับมา
- ประวัติเริ่มต้นแบบข้อความตัวอย่างเดิมถูกเคลียร์เป็นค่าว่างเมื่อโหลดข้อมูลเก่าหรือดึงโปรไฟล์จากคลาวด์ โดยไม่เขียนทับประวัติอื่นที่ผู้ใช้ตั้งเอง ฟอร์มแก้ไขโปรไฟล์ใช้ placeholder ภาษาไทยสำหรับประวัติ เว็บไซต์ และอีเมล
- ข้อความใต้รูปโปรไฟล์/ภาพปกบอกตรงสถานะจริง: เมื่อเข้าสู่ระบบรูป sync ผ่านบัญชีข้ามเครื่อง หากยังไม่เข้าสู่ระบบจะเก็บไว้ในเครื่องและต้องเข้าสู่ระบบเพื่อ sync
- เมนูแบบ popover บนมือถือถูกจำกัดให้อยู่ในจอ กว้างไม่เกินขอบจอ เลื่อนภายในได้เมื่อจอเตี้ย ปิดเมื่อแตะนอกเมนู กด Esc เลื่อนหน้า หรือเปลี่ยนขนาดจอ

## รอบตรวจด้วยสกิลที่ติดตั้ง (2026-12-30)

นำสกิล `systematic-debugging`, `webapp-testing`, `security-review`,
`supabase-postgres-best-practices` และ `verification-before-completion`
มาตรวจเว็บจริงในเครื่อง (Chromium headless, บล็อกเครือข่ายภายนอก) และแก้จุดที่พบ:

- แท็บ Explore บนจอ 320/390px ไม่ล้นขอบอีก (ลด min-width แท็บ)
- ข้อความตั้งเวลาโพสต์บอกตรงสถานะ: เข้าสู่ระบบแล้วเซิร์ฟเวอร์เผยแพร่ให้แม้ปิดเว็บ
- Realtime ไม่ดึงข้อมูลทั้งชุดทุกครั้งที่มีคนเปิดอ่านโพสต์อีกต่อไป
  (subscribe โพสต์เฉพาะ INSERT/DELETE, debounce การ pull เป็น 1.5 วินาที)
  และ replies/messages ดึงแถวล่าสุดก่อนเพื่อให้ limit เก็บข้อมูลใหม่แทนข้อมูลเก่า
- Migration `20261230152000_skill_review_hardening.sql`:
  - เปิด Premium แบบ atomic ใน Postgres ทั้งสลิป/TrueMoney
    (`grant_manual_entitlement`) และ Stripe PromptPay
    (`grant_promptpay_entitlement`) พร้อม claim webhook แบบ atomic
    (`claim_payment_event`) กันบวก 30 วันซ้ำจาก retry/duplicate
  - สลิปที่ grant พังกลางทางกู้ได้โดยส่งสลิปเดิมซ้ำจากบัญชีเดิม
  - RLS policy ฟีดประเมิน `auth.uid()`/`is_moderator()` ครั้งเดียวต่อ query
  - คืนเงื่อนไขผู้รับข้อความต้องเป็นผู้ร่วมสนทนา
  - Guard trigger กัน client แก้คอลัมน์เจ้าของ/เซิร์ฟเวอร์ของ
    messages, notifications, scheduled_posts, posts/replies, conversations
  - รายงานซ้ำพร้อมกันคืนรายงานเดิมแทน error, push outbox มีเพดาน retry
    ทุกแขนง, โพสต์ตั้งเวลาที่ fail นับ attempts มี backoff และ dead-letter
    หลัง 10 ครั้ง ไม่บล็อกคิวถาวร
  - เพิ่ม index ตาม query จริงและ FK, เพิ่มตารางที่ขาดเข้า realtime publication,
    ตัด grant service_role ที่ไม่มีโค้ดใช้
- Edge Function `premium-manual` ตรวจ magic bytes ของรูปสลิปจริง,
  จำกัดลองชำระเงิน 10 ครั้ง/ชั่วโมง/บัญชี และตรวจผู้รับเข้มขึ้น
- ข้อจำกัดที่ยังเหลือ: client ยังดึงข้อมูลแบบ bulk pull ทั้งชุดเมื่อ sync
  (ยังไม่ใช่ pagination/aggregate), AI provider ยังไม่มี rate limit ฝั่งเซิร์ฟเวอร์,
  และการจ่ายเงินจริง production ยังต้องทดสอบด้วยซอง/สลิปจริงของผู้ใช้
- รอบ security review เพิ่มเติม: trigger บังคับ handle snapshot จากโปรไฟล์จริง
  กันปลอมตัวเป็นผู้ใช้/admin/Premium คนอื่น, moderator ตัดสินเคสตัวเองหรือ
  ปลดระงับตัวเองไม่ได้และระงับ admin ไม่ได้, สมัครชุมชนเป็น owner เองไม่ได้,
  รายงานสร้างผ่าน RPC เท่านั้นปลอมสถานะ resolved ไม่ได้, โปรไฟล์ที่ client
  สร้างเริ่มแบบไม่มี Premium/ไม่ถูกระงับ, โพสต์ใหม่ view เริ่มที่ 0 และ
  future-date ไม่ได้, Storage ไม่เปิด list ไฟล์ของทุกคนอีก (อ่านผ่าน public
  URL ได้ตามเดิม), push endpoint ต้องเป็นโดเมน push service จริง และ
  service worker เปิดเฉพาะ URL ในเว็บตัวเองเมื่อแตะ notification

## รอบปรับเลย์เอาต์ใกล้ X ต้นฉบับ (2026-12-30)

- แก้ไขโปรไฟล์: แถบบนปิด/หัวข้อ/ปุ่มบันทึกสีขาวตัวอักษรดำ (ธีมสว่างสลับเป็นดำ/ขาว),
  ภาพปกเต็มความกว้างพร้อมปุ่มกล้องกลางภาพ, รูปโปรไฟล์ซ้อนทับมุมซ้ายล่างพร้อมปุ่มกล้อง,
  ฟิลด์ชื่อ/handle/ประวัติ/สถานที่/เว็บไซต์แบบกรอบบาง label เล็กในช่อง,
  ตัวเลือกสีสำรองยุบในหัวข้อเดียว (วงกลม gradient สะอาด ไม่มีสี่เหลี่ยมซ้อน,
  เลือกแล้วมีวงแหวนและ `aria-pressed`) และข้อความ sync สั้นตามสถานะ login จริง
- ทั้งเว็บมือถือ: ตัด avatar/เมนูซ้ำจาก header หน้าย่อย, หน้าย่อยมีปุ่มย้อนกลับ,
  Explore เป็นแถบค้นหาบนสุด, Notifications/Messages มีไอคอนเฟือง,
  ซ่อน composer อินไลน์บน Home มือถือ (ใช้ FAB ขนนกสีฟ้าแทนเครื่องหมาย +),
  ซ่อน FAB ในหน้า Messages/Premium/Settings/Moderation/แชท/AI,
  bottom nav พื้นทึบ, tabs/empty state/spacing ใกล้ต้นฉบับขึ้น,
  โปรไฟล์อวตารเล็กลงและภาพปกไล่สีเรียบ, ไอคอน SVG แทนอิโมจิในข้อมูลโปรไฟล์/โพสต์,
  ชื่อผู้โพสต์ไม่ถูกตัดก่อน handle, composer ไม่มีกรอบโฟกัสสีฟ้าทั้งกล่องและป้ายสั้นลง
- คงฟีเจอร์จริงทั้งหมด ไม่ใช้โลโก้/ฟอนต์/รูปมีลิขสิทธิ์ของ X

## รอบคุณภาพจริง (2026-12-30)

ใช้สกิล `code-review-and-quality`, `web-perf`, `security-review`,
`supabase-postgres-best-practices` และ `verification-before-completion`
ตรวจและแก้ทั้ง frontend/backend ในเครื่อง ยังไม่ถือว่า production ผ่าน
จนกว่า main agent จะ deploy และ smoke test บนระบบจริง

- Frontend pin `@supabase/supabase-js` เป็นเวอร์ชัน exact `2.121.0`
  พร้อม SRI hash ที่คำนวณจากไฟล์ CDN จริง และ CSP ใช้ sha256 hash
  ของ inline config/script/style แทน `script-src 'unsafe-inline'`
  เหลือเฉพาะ `style-src-attr 'unsafe-inline'` สำหรับ style attribute
  จาก template หากแก้ inline script/style ต้องคำนวณ hash ใหม่ทุกครั้ง
- ลด bulk pull: core โหลดเฉพาะข้อมูลแกนหลักและ column ที่ใช้
  notifications/messages/moderation/handle history โหลดแบบ lazy
  ตามหน้า/สิทธิ์ ส่วน badge ใช้ query เบา ๆ ก่อนเข้าเพจ
  limit interactions/messages/notifications ลดลงตามการใช้งานจริง
- Upload ตรวจ magic bytes ของ JPEG/PNG/GIF/WebP/MP4/WebM/Ogg-Theora
  แทนการเชื่อ `file.type` อย่างเดียว สลิป Premium ต้องเป็น
  JPG/PNG/WebP จากเนื้อไฟล์จริงก่อนเรียก Edge Function
- Edge Functions ใช้ CORS allowlist เฉพาะ GitHub Pages origin,
  localhost/127.0.0.1 และ Origin `null` สำหรับ file://
  request ไม่มี Origin สำหรับ Stripe webhook/cron ยังทำงาน
  มี body-size cap ก่อน parse และ error response ไม่รั่วรายละเอียดภายใน
- Migration `20261230160000_backend_security_hardening.sql`:
  AI rate limit ฝั่งเซิร์ฟเวอร์, interaction rate limit สำหรับ
  posts/replies/messages แบบไม่พัง bulk re-sync, reserved handles
  สำหรับชื่อระบบ (ไม่ reserve `maisonanurak` และไม่แตะผู้ถือเดิม)
  และ Storage quota 200MB/2,000 objects ต่อผู้ใช้
- ลำดับ deploy สำคัญ: apply migration ก่อน deploy Edge Functions
  โดยเฉพาะ `ai-assistant` ที่ fail-closed หาก RPC rate limit ใช้ไม่ได้
- ข้อจำกัด: SQL/Storage trigger ยังต้องยืนยันบน Postgres/Supabase จริง
  magic bytes ฝั่ง Storage ทำใน Postgres ไม่ได้ เช็กได้เฉพาะ declared MIME
  และ limit ที่ลดลงอาจตัด count เมื่อข้อมูลเกินเพดานที่กำหนด
