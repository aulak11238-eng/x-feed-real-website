# Detail Checklist — เว็บไซต์ฟีดแบบ X standalone

> สถานะปัจจุบัน: ส่วนต้นเอกสารเป็นบันทึกประวัติการพัฒนา ข้อมูลตัวอย่างและ Premium จำลองที่กล่าวถึงในรอบเก่าถูกถอดออกแล้ว ดูหัวข้อท้ายเอกสารสำหรับสถานะล่าสุด


เอกสารนี้บันทึกผล exhaustive audit ของ `index.html` แบบ static single-file
เป้าหมายคือตรวจทุก surface, ทุกขั้นตอน, ทุก state สำคัญ และระบุข้อจำกัดตามจริง
เว็บนี้ **ไม่ใช่ X จริงและไม่เหมือน X 100%** โค้ดเตรียมเชื่อม Supabase ไว้แล้ว แต่ยังไม่เปิด backend จนกว่าจะเติม config ของ project จริง

- Live URL: https://aulak11238-eng.github.io/x-feed-real-website/
- Repository: https://github.com/aulak11238-eng/x-feed-real-website
- ไฟล์หลัก: `index.html`
- ข้อมูล: local mode ใช้ `localStorage`; เมื่อเติม Supabase config และ login จะ sync ข้อมูลหลักผ่าน Postgres/Storage/Realtime

## สถานะที่ใช้ในเอกสาร

- ✅ ผ่าน: ใช้งานได้จริงในเว็บ static และอยู่ในขอบเขตการตรวจ/ทดสอบ
- ⚠️ ข้อจำกัด: ใช้งานได้แบบจำลองหรือมีข้อจำกัดจาก static/localStorage
- ❌ ทำไม่ได้ใน static: ต้องมีเซิร์ฟเวอร์ บัญชีจริง หรือบริการภายนอก

---

## 1. Global shell, navigation, routing

- ✅ Desktop: เมนูซ้าย หน้าแรก, สำรวจ, แจ้งเตือน, ข้อความ, ผู้ช่วย AI, บุ๊กมาร์ก, ชุมชน, Premium, โปรไฟล์, เพิ่มเติม
- ✅ Tablet: เมนูซ้ายแบบไอคอนเมื่อจอแคบลง และซ่อนแถบขวาเมื่อพื้นที่ไม่พอ
- ✅ Mobile: แถบบน, เมนูล่าง 5 ปุ่ม, ปุ่มโพสต์ลอย, badge แจ้งเตือนและข้อความ, ปุ่มโปรไฟล์/เพิ่มเติมในแถบบนทุกหน้า
- ✅ Active state, hover, focus-visible, `aria-current`, badge จำนวนยังไม่อ่าน
- ✅ แถบขวา: ค้นหา, ล้างคำค้น, เทรนด์จากแฮชแท็กจริง, แนะนำให้ติดตาม, ลิงก์เกี่ยวกับ/ตั้งค่า/ดาวน์โหลด/ตั้งเวลา
- ✅ Footer ระบุชัดว่าบัญชีและเทรนด์เป็นข้อมูลสมมติ Grok/Premium เป็นโหมดจำลอง
- ✅ Hash routes: `#/home`, `#/explore`, `#/notifications`, `#/messages`, `#/bookmarks`, `#/scheduled`, `#/profile`, `#/profile/<handle>`, `#/post/<id>`, `#/chat/<id>`, `#/lists`, `#/list/<id>`, `#/communities`, `#/community/<id>`, `#/grok`, `#/premium`, `#/settings`
- ✅ Search deep link: `#/explore?q=<คำค้น>`
- ✅ Invalid route, invalid encoded hash, post/profile/list/community/chat ที่ไม่มีจริง แสดงหน้า “ไม่พบ” พร้อมปุ่มกลับ ไม่ค้างหน้าขาว
- ✅ Back ใช้ประวัติเบราว์เซอร์เมื่อมีประวัติภายในเว็บ และจำตำแหน่งเลื่อนของแต่ละ route
- ✅ Title ของแท็บเปลี่ยนตามหน้า
- ✅ Loading เริ่มต้นมีข้อความกำลังโหลด และ `<noscript>` แจ้งให้เปิด JavaScript
- ✅ Empty states ทุกหน้าหลักมีคำอธิบายและทางไปต่อ
- ⚠️ Offline: ฟังก์ชันในเครื่องยังใช้ได้และมี toast/สถานะเครือข่าย แต่ไม่มี service worker เพราะเป็นไฟล์เดียวบน static hosting และไม่ได้แยกไฟล์ service worker
- ⚠️ Push notification ยังไม่มี; realtime feed/sync ข้ามเครื่องเตรียมไว้ผ่าน Supabase แต่ต้องเชื่อม project จริงก่อนจึงจะใช้งานได้

## 2. Home, composer, post, thread

### Home

- ✅ แท็บ “สำหรับคุณ” จัดอันดับจากความนิยม/ความใหม่ และโพสต์ใหม่ของตัวเองเห็นทันที
- ✅ แท็บ “กำลังติดตาม” แสดงโพสต์ของตัวเองและบัญชีที่ติดตาม
- ✅ โพสต์ที่ซ่อน ปิดเสียง หรือบล็อกไม่แสดงในฟีดหลัก
- ✅ Timestamp แบบสัมพัทธ์และวันที่ไทย, count formatting K/M, จำนวนไม่ติดลบ

### Composer

- ✅ ข้อความ, วงแหวนนับตัวอักษร, จำนวนคงเหลือ, เตือนใกล้เต็มและเกินกำหนด
- ✅ นับตัวอักษรแบบ grapheme ด้วย `Intl.Segmenter` เมื่อเบราว์เซอร์รองรับ
- ✅ Draft autosave แบบ debounce, กู้คืนหลัง reload, ล้าง draft ก่อนบันทึกโพสต์เพื่อไม่ให้ draft ฟื้นคืน, ทิ้งฉบับร่างทั้งชุด และปุ่มโพสต์ลอยเปลี่ยนเป็นไอคอนแก้ไขเมื่อมี draft
- ✅ สิทธิ์ผู้ตอบกลับ: ทุกคน, คนที่ฉันติดตาม, เฉพาะคนที่ถูกกล่าวถึง
- ✅ เลือกโพสต์ในฟีดหลักหรือชุมชนที่เข้าร่วม และตรวจสมาชิกภาพอีกครั้งตอนส่ง
- ✅ แนบรูป/GIF/วิดีโอสูงสุด 4 ชิ้น, preview, ลบรายชิ้น, ALT text
- ✅ วิดีโอแนบได้ชิ้นเดียวและไม่ผสมกับสื่ออื่น เพื่อควบคุมพื้นที่ localStorage
- ✅ GIF ภาพเคลื่อนไหวต้นฉบับ 4 แบบ และอัปโหลด GIF จากเครื่อง
- ✅ Poll 2–4 ตัวเลือก, ป้องกันตัวเลือกซ้ำ, ระยะเวลา 1 ชม./6 ชม./1 วัน/3 วัน/7 วัน
- ✅ Emoji picker แทรกที่ตำแหน่งเคอร์เซอร์
- ✅ Schedule, location แบบเลือก/พิมพ์เองโดยไม่ขอ GPS
- ✅ Quote post พร้อมยืนยันเมื่อมี draft เดิม
- ✅ Validation: ว่าง, ยาวเกิน, poll ไม่ครบ/ซ้ำ, เวลาในอดีต, ชุมชนไม่ถูกต้อง
- ✅ Ctrl/Cmd+Enter เพื่อโพสต์จาก composer

### Post actions

- ✅ Reply, repost/เลิกรีโพสต์, quote, like, views, bookmark, share menu
- ✅ Copy link, copy text, เลือกผู้รับก่อนส่งโพสต์ในข้อความ และเตือนเมื่อคัดลอกลิงก์จากไฟล์ local
- ✅ เมนูจุดสามจุด: pin/unpin, edit, delete + undo, bookmark, copy, follow/unfollow, hide + undo, mute + undo, block, report
- ✅ Delete ล้าง pinned reference และ quote ที่ชี้ไปโพสต์ที่ลบแสดงสถานะไม่พร้อมใช้งาน
- ✅ Edit ตรวจความยาวและแสดงเวลาแก้ไข
- ✅ Hashtag, mention, URL, www link และ email กดได้; ลิงก์ภายนอกเปิดแท็บใหม่พร้อม `rel="noopener noreferrer"`
- ✅ Media viewer แบบ modal สำหรับรูป/GIF/ภาพประกอบ พร้อม ALT
- ✅ วิดีโอที่อัปโหลดใช้ controls ของเบราว์เซอร์
- ✅ Canvas video ตัวอย่างเล่น/หยุด, หยุดเมื่อออกนอกจอ, เคารพ autoplay/reduced motion
- ✅ Poll vote/เปลี่ยน/ถอนโหวต, เปอร์เซ็นต์, เวลาคงเหลือ, โพลหมดอายุโหวตไม่ได้
- ✅ Views เพิ่มครั้งเดียวต่อโพสต์ใน session เดียว ไม่เพิ่มซ้ำทุกครั้งที่เปิด

### Thread detail

- ✅ เปิดโพสต์, วันที่เวลา, views, reply permission
- ✅ ช่องตอบกลับตรวจว่าง/ความยาว, แสดงจำนวนตัวอักษร, Ctrl/Cmd+Enter
- ✅ ถ้าไม่มีสิทธิ์ตอบกลับ แสดงเหตุผลและไม่แสดงช่องที่กดแล้วใช้ไม่ได้
- ✅ Reply like/unlike และลบ reply ของตัวเอง
- ✅ Empty state เมื่อยังไม่มี reply

## 3. Explore, search, notifications, messages, bookmarks

### Explore / Search

- ✅ แท็บสำหรับคุณ, กำลังมาแรง, ข่าว, กีฬา, บันเทิง
- ✅ เทรนด์จากแฮชแท็กจริงระบุว่าเป็นข้อมูลตัวอย่าง ไม่ใช่สถิติจริง
- ✅ ค้นหาโพสต์จากข้อความ ชื่อ handle สถานที่ poll และ reply
- ✅ ค้นหาผู้ใช้จากชื่อ handle และ bio รวมถึงโปรไฟล์ของตัวเอง
- ✅ ตัวกรองยอดนิยม, ล่าสุด, ผู้ใช้, สื่อ
- ✅ Recent searches สูงสุด 10 รายการ, กดค้นซ้ำ, ล้างทั้งหมด
- ✅ Clear query, no-results state, search input ไม่เสียโฟกัสระหว่างพิมพ์
- ✅ Rail search และ Explore search ใช้คำค้นร่วมกัน

### Notifications

- ✅ แท็บทั้งหมด, ยืนยันแล้ว, การกล่าวถึง
- ✅ Unread dot, badge, จำนวนยังไม่อ่าน, อ่านทั้งหมด
- ✅ กด notification เพื่อทำเครื่องหมายว่าอ่านและเปิดโพสต์/โปรไฟล์ที่เกี่ยวข้องเมื่อมีข้อมูล
- ✅ Notification text เป็น plain text และ escape ก่อนแสดง ไม่รับ HTML จาก import
- ⚠️ Notification เป็นข้อมูลตัวอย่าง/เหตุการณ์ในเครื่อง ไม่ใช่การแจ้งเตือนจากผู้ใช้จริง

### Messages

- ✅ รายการบทสนทนาเรียงตามข้อความล่าสุด, unread badge, muted indicator
- ✅ ค้นหาชื่อ handle และเนื้อความ, ล้างคำค้น, empty/no-results
- ✅ เริ่มบทสนทนาใหม่, เปิดบทสนทนาเดิม, deep link `#/chat/<id>`
- ✅ ส่งข้อความ, แนบรูป, emoji ที่ตำแหน่งเคอร์เซอร์, draft แชทคงอยู่หลัง reload
- ✅ Reaction ❤️ 😂 👍 แบบ toggle
- ✅ ลบข้อความของตัวเอง
- ✅ เมนูบทสนทนา: ดูโปรไฟล์, ปิดเสียง/เลิกปิดเสียง, บล็อก, ลบบทสนทนา
- ✅ บัญชีที่บล็อกส่งข้อความไม่ได้และมีปุ่มเลิกบล็อก
- ✅ Auto-reply จำลอง, ไม่ตอบเมื่อบล็อก, unread เมื่อไม่ได้เปิดบทสนทนานั้น
- ⚠️ ปลายทางเป็นบัญชีจริงและข้อความอยู่เฉพาะในเครื่อง

### Bookmarks

- ✅ รายการบุ๊กมาร์ก, ค้นหา, ล้างคำค้น, empty/no-results
- ✅ นำออกจากบุ๊กมาร์กจากโพสต์หรือเมนูแชร์

## 4. Profile

- ✅ โปรไฟล์ตัวเองและบัญชีจริง
- ✅ Cover, avatar, ชื่อ, handle, bio, location, website, joined, Premium badge จำลอง
- ✅ Website ตรวจว่าเป็น http/https หรือโดเมน และเปิดแบบปลอดภัย
- ✅ แก้ชื่อ, bio, location, website, สี avatar, สี cover, อัปโหลด/ลบ avatar และ cover
- ✅ Validation ชื่อว่างและ website ไม่ถูกต้อง
- ✅ Follow/unfollow พร้อม `aria-pressed`, ป้องกัน follow ตัวเองหรือบัญชีที่บล็อก
- ✅ Followers/following modal
- ✅ Message, profile menu, mute, block, unmute/unblock banner
- ✅ Tabs: โพสต์, ตอบกลับ, สื่อ, ถูกใจ
- ✅ Pinned post แสดงเฉพาะแท็บโพสต์ของเจ้าของโปรไฟล์
- ✅ รายการถูกใจของบัญชีอื่นแสดงเป็นส่วนตัว ไม่สร้างข้อมูลหลอก
- ⚠️ Followers/following ของบัญชีจริงเป็นข้อมูลจำลองในเครื่อง

## 5. Lists, Communities, Grok, Premium, Settings, Scheduled

### Lists

- ✅ ค้นหารายการ, ล้างคำค้น, empty/no-results
- ✅ สร้าง, แก้ไข, ลบ, ปักหมุด/เลิกปักหมุด
- ✅ ป้องกันชื่อซ้ำและเปิดรายการที่ไม่มีจริง
- ✅ เลือกสมาชิกจากบัญชีจริงและตัวเอง
- ✅ ฟีดเฉพาะรายการ, จำนวนสมาชิก, private lock
- ⚠️ Private เป็นเครื่องหมายในเครื่อง ไม่ใช่สิทธิ์บนเซิร์ฟเวอร์

### Communities

- ✅ ค้นหาชุมชน, ล้างคำค้น, joined/discover, empty/no-results
- ✅ สร้าง, เข้าร่วม, ออกจากชุมชนพร้อมยืนยัน
- ✅ แก้ไขและลบชุมชนที่ตัวเองสร้าง
- ✅ สมาชิกและกฎชุมชน
- ✅ โพสต์ในชุมชน, badge ชุมชนบนโพสต์, ออกจากชุมชนแล้ว draft ไม่ชี้ไปชุมชนนั้นต่อ
- ✅ จำนวนสมาชิกไม่นับตัวเองซ้ำ
- ⚠️ ชุมชนและสมาชิกเป็นข้อมูลในเครื่อง โพสต์ชุมชนยังแสดงในฟีดหลัก/โปรไฟล์

### ผู้ช่วย AI

- ✅ ป้ายจำลองชัดเจนว่าไม่ใช่ Grok จริงและไม่เชื่อม AI ภายนอก
- ✅ คำถามแนะนำ, สรุปฟีด, เทรนด์, โพสต์นิยม, ค้นหาโพสต์
- ✅ ค้นหาภาษาไทยแบบ substring/ngram พื้นฐาน
- ✅ ประวัติสูงสุด 100 ข้อความ, timestamp, ล้างประวัติ, จำกัดคำถาม 1,000 ตัวอักษร, คืนโฟกัสหลังส่ง
- ⚠️ คำตอบสร้างจากโพสต์ในเครื่องเท่านั้น

### Premium

- ✅ ป้ายจำลองชัดเจน ไม่ตัดเงิน ไม่ขอข้อมูลบัตร
- ✅ เปิด/ปิด Premium, verified badge, โพสต์ยาว 2,000 grapheme
- ✅ ปิด Premium แล้วเตือนถ้า draft ยาวเกิน 280
- ✅ Edit post ตรวจ limit ปัจจุบัน
- ⚠️ ไม่มีสิทธิประโยชน์หรือการชำระเงินจริง

### Settings

- ✅ ธีมดำ/สลัว/สว่าง
- ✅ สีเน้น 5 สี
- ✅ ขนาดตัวอักษร 4 ระดับ
- ✅ Reduce motion หยุด GIF/CSS animation, canvas และ transition
- ✅ Autoplay เฉพาะ canvas ตัวอย่าง
- ✅ จัดการ muted/blocked
- ✅ Export/import/reset, storage meter, backup download เมื่อมีข้อมูลสำรอง
- ✅ แสดงสถานะออนไลน์/ออฟไลน์และข้อจำกัด localStorage
- ✅ ค่า settings จาก import ถูก whitelist

### Scheduled

- ✅ เลือกวันเวลา, quick options, แสดง timezone ของเครื่อง
- ✅ คิวเรียงตามเวลา, เวลาคงเหลือ, overdue state
- ✅ โพสต์เลย, แก้ไข, ยกเลิก + กู้คืน
- ✅ แก้ไขรายการโดยยืนยันก่อนแทนที่ draft เดิม
- ✅ เก็บ media, poll, location, quote, community, reply permission
- ✅ Poll เริ่มนับเวลาหมดอายุเมื่อเผยแพร่ ไม่ใช่ตอนสร้างคิว
- ✅ โพสต์เลยเวลาเผยแพร่เมื่อเปิดเว็บ/กลับมาที่แท็บ/ตรวจคิวทุก 20 วินาที
- ✅ เวลาโพสต์ใช้เวลาที่ตั้งไว้ ไม่ใช่เวลาเปิดเว็บช้า
- ⚠️ ถ้าปิดเว็บ โพสต์จะไม่เผยแพร่จนกว่าจะเปิดเว็บอีกครั้ง

## 6. Persistence, migration, security, quota

- ✅ Schema sanitizer สำหรับ load/import ทุกครั้ง
- ✅ ตรวจชนิด array/object/string/number/timestamp/handle/ID/settings
- ✅ Deduplicate IDs ของ posts, replies, scheduled, notifications, conversations, messages, lists, communities
- ✅ Media อนุญาตเฉพาะ data URL รูป/GIF/วิดีโอชนิดที่กำหนด ไม่โหลดสื่อภายนอกจาก import
- ✅ Escape ข้อความและ attribute, รวมถึง single quote, ID, handle, media src, cover/avatar
- ✅ CSP ปิด external connect/media และจำกัด script/style ให้อยู่ในไฟล์
- ✅ Corrupt JSON หรือ state ไม่รองรับ: สำรอง raw data ก่อนเริ่ม seed
- ✅ Import จำกัด 12 MB, รองรับไฟล์ export แบบ wrapper และ raw state เดิม, แสดงสรุปก่อนแทนที่, สำรองข้อมูลเดิม
- ✅ Export มี metadata, วันที่ในชื่อไฟล์ และเตือนว่ามีข้อมูลส่วนตัว
- ✅ Reset สำรองข้อมูลก่อน, ล้าง UI/draft/toast/lastDeleted และตรวจผลบันทึก
- ✅ Save ล้มเหลวจาก quota: rollback ไปสถานะล่าสุดที่บันทึกสำเร็จ, แจ้ง error, ไม่แสดง toast สำเร็จหลอก
- ✅ Draft autosave ไม่เขียนทับข้อมูลที่เปลี่ยนจากแท็บอื่นหรือข้อมูลเสียก่อน backup
- ✅ Multi-tab ใช้ `storage` event โหลดสถานะล่าสุด และ scheduled ตรวจ storage ก่อนเผยแพร่เพื่อลดการเผยแพร่ซ้ำ
- ✅ Storage budget: เตือน/หยุดรับสื่อเมื่อใกล้เต็ม และแสดงพื้นที่โดยประมาณในการตั้งค่า
- ✅ Seed ถูกบันทึกครั้งแรกเพื่อให้เวลาโพสต์จริงไม่เลื่อนทุก reload
- ⚠️ localStorage มีโควตาจำกัดและข้อมูลหายเมื่อล้างข้อมูลเบราว์เซอร์
- ⚠️ Backup เป็นข้อมูลดิบใน localStorage ชุดเดียว ไม่ใช่ประวัติเวอร์ชันหลายชุด
- ❌ Encryption, account recovery, cloud backup และ sync ข้ามเครื่อง ต้องมีระบบบัญชี/เซิร์ฟเวอร์

## 7. Accessibility

- ✅ Skip link ไปเนื้อหาหลักโดยไม่เปลี่ยน hash route
- ✅ Keyboard: Tab, Shift+Tab, Escape ปิดเฉพาะชั้นบนสุด, Ctrl/Cmd+Enter ใน composer/reply และไม่ส่งข้อความระหว่าง IME composition
- ✅ Focus ถูกคืนไปปุ่มเดิมหลัง rerender จาก like/bookmark/follow/poll/tab และวิดีโอรักษาตำแหน่ง/สถานะเล่นเมื่อ render ใหม่
- ✅ Modal ซ้อนกันได้ เช่น เปิดตั้งเวลา/สถานที่/ALT จาก compose modal แล้วกลับไป composer เดิม
- ✅ Tabs ใช้ ArrowLeft/ArrowRight/Home/End และ `aria-selected`
- ✅ Popover เป็น menu/menuitem, ArrowUp/ArrowDown, Escape คืนโฟกัสไปปุ่มเดิม
- ✅ Modal focus trap, คืนโฟกัส, `aria-modal`, `aria-labelledby`
- ✅ `aria-label`, `aria-pressed`, `aria-current`, switch `aria-checked`, live region สำหรับ toast
- ✅ รูปมี ALT หรือคำอธิบายเริ่มต้น, media viewer แสดง ALT
- ✅ Touch target หลักอย่างน้อยประมาณ 40px; ลิงก์ hashtag/mention ในบรรทัดข้อความมี padding เพิ่มแต่ยังเป็น inline link ตามลักษณะเนื้อหา
- ✅ Reduced motion ทั้งจากระบบและ setting ของเว็บ
- ✅ สีตัวอักษรรองปรับให้สว่างขึ้นในธีมดำ และธีมสว่าง/สลัวใช้ตัวแปรแยก
- ⚠️ วิดีโอที่ผู้ใช้อัปโหลดไม่มี caption อัตโนมัติ ผู้ใช้ต้องใส่ ALT เอง
- ⚠️ ยังไม่ได้ทดสอบกับ screen reader จริงทุกตัว จึงไม่ควรอ้างว่าผ่าน WCAG ทุกข้อ

## 8. Performance และ responsive

- ✅ Local mode ไม่มี CDN/external asset; เมื่อเปิด Supabase จะโหลด supabase-js จาก jsDelivr และเชื่อม `*.supabase.co` เท่านั้นตาม CSP
- ✅ รูปใช้ lazy loading/async decoding
- ✅ Canvas หยุดเมื่อออกนอกจอ
- ✅ Search render debounce และรักษาโฟกัส/ตำแหน่งเคอร์เซอร์
- ✅ Draft save debounce
- ✅ ทดสอบความกว้าง 320, 390, 768, 1024, 1440px
- ✅ ทดสอบทุกหน้าหลักที่ทุกความกว้างข้างต้นว่าไม่มี horizontal overflow
- ✅ ข้อความยาวไม่มีช่องว่างและ hashtag ยาวไม่ดันหน้าจอ
- ⚠️ ข้อมูลสื่อจำนวนมากใน localStorage ทำให้โหลด/บันทึกช้าลงได้ตามโควตาเบราว์เซอร์

## 9. Automated tests ที่รันจริง

ทดสอบด้วย Chromium ผ่าน Playwright กับไฟล์ local โดยตรง

### ชุดที่ 1: 37 checks ผ่านทั้งหมด

- Home render และ navigation
- Route ทุกหน้าหลัก 18 เส้นทาง
- Invalid route และ invalid encoded hash
- Post, draft cleared, delete, undo
- Like, bookmark, thread reply
- Poll duplicate validation และ vote
- Search recent และ filters
- Notifications tabs/read all
- Messages reaction, draft หลัง reload, send
- Lists create/self member และ Communities create/owner controls
- Settings theme/reduced motion/storage
- Scheduled queue/post now
- Corrupt storage backup และ sanitize XSS จาก state/import
- Responsive 320/390/768/1024/1440
- Keyboard tabs/popover Escape
- ไม่มี console error หรือ page error

### ชุดที่ 2: 12 checks ผ่านทั้งหมด

- Quote/repost/share menu
- Media upload, preview, ALT, viewer, post
- Profile edit validation, follow, mute/unmute
- Grok, Premium, grapheme count
- Overdue scheduled publish และ poll expiry เริ่มเมื่อเผยแพร่
- Export download และ invalid import
- Valid import sanitize/replace
- Quota rollback และไม่แสดงความสำเร็จหลอก
- Multi-tab storage sync
- ทุกหน้าหลักที่ 320/390/768/1024/1440 ไม่มี horizontal overflow
- Touch target พื้นฐาน
- ไม่มี console error หรือ page error

รวม automated checks ที่ระบุชื่อ: **49 checks ผ่านทั้งหมด**

## 10. ข้อจำกัดที่เหลือและสิ่งที่ยังไม่ใช่ X จริง

- ❌ ไม่มีบัญชีผู้ใช้จริง, login, password, session หรือสิทธิ์บนเซิร์ฟเวอร์
- ❌ ไม่มีผู้ใช้จริงคนอื่น, realtime timeline, realtime chat, push notification
- ❌ ไม่เชื่อม X, Grok, Premium, payment หรือ API ภายนอก
- ❌ Report/block/mute มีผลเฉพาะในเครื่อง ไม่ส่งไปผู้ดูแลระบบจริง
- ❌ Scheduled post ไม่เผยแพร่ระหว่างปิดเว็บ
- ❌ ข้อมูลไม่ sync ข้ามเครื่อง/เบราว์เซอร์ และหายเมื่อล้าง site data
- ⚠️ บัญชี โพสต์ เทรนด์ ชุมชน ตัวเลขผู้ติดตาม และ auto-reply เป็นข้อมูลตัวอย่าง
- ⚠️ ฟอนต์ใช้ system font ไม่ใช่ TwitterChirp และไอคอน/ภาพเป็น SVG/CSS ต้นฉบับ ไม่ใช้โลโก้ X จริง
- ⚠️ วิดีโอตัวอย่างเป็น canvas animation ไม่ใช่ไฟล์วิดีโอจริง
- ⚠️ การจัดอันดับฟีดเป็นสูตรในเครื่อง ไม่ใช่อัลกอริทึมของ X
- ⚠️ Import/export เป็นการย้ายข้อมูลด้วยตนเองและไฟล์อาจมีข้อมูลส่วนตัว


## 11. Supabase account + cross-device sync (เตรียมพร้อม deploy)

### Frontend

- ✅ มี public config placeholder `window.XFEED_SUPABASE_CONFIG.url` และ `publishableKey` ที่ต้น `index.html`
- ✅ ถ้า config ว่าง/ไม่ถูกต้อง เว็บคง local mode เดิม ไม่โหลด Supabase client และแสดงสถานะใน Settings/right rail
- ✅ ปฏิเสธ config ที่เป็น service_role/secret โดยตรวจรูปแบบ key ก่อนเชื่อม
- ✅ Auth UI: สมัครอีเมล/รหัสผ่าน, login, logout, magic link, forgot/reset password
- ✅ สร้าง profile/@handle ไม่ซ้ำ 3–15 ตัวอักษร และ fallback handle เมื่อชนกันในกรณี login ครั้งแรก
- ✅ Pull/merge profiles, posts, replies, likes, reposts, bookmarks, poll votes, reply likes, follows
- ✅ Push โพสต์/reply ของตัวเอง, soft-delete โพสต์/reply/ข้อความที่เคย sync, interactions, follows
- ✅ Sync settings, lists, communities, draft, recent searches, chat drafts, muted/blocked/reports, pinned post ผ่าน `user_private_state` และตาราง communities/community_members
- ✅ Sync scheduled queue, notifications read state และ messages ระหว่างผู้ใช้จริง
- ✅ Upload avatar/cover/post media/message media ที่เป็น data URL ไป Storage buckets `avatars`, `covers`, `media`
- ✅ Realtime subscription แล้ว pull ข้อมูลล่าสุดแบบ debounce เมื่อมีการเปลี่ยนแปลง
- ✅ Migration prompt: ถามก่อนอัปโหลดโพสต์/คิวของตัวเองจาก localStorage, ไม่ upload seed posts, เลือกใช้ข้อมูลคลาวด์อย่างเดียวได้โดยโพสต์เดิมยังอยู่เฉพาะเครื่อง
- ✅ สถานะ sync/error/last sync และปุ่ม sync/pull ทันทีใน Settings
- ✅ `window.XFeedCloud` สำหรับตรวจสถานะ/sync/pull/signOut โดยไม่เปิดเผย key

### Backend schema

- ✅ `supabase/schema.sql`: 16 ตาราง, RLS ทุกตาราง, policies, indexes/constraints/triggers
- ✅ Notification triggers สำหรับ like/repost/reply/follow/message โดย client insert notification ให้คนอื่นเองไม่ได้
- ✅ Storage buckets `avatars`, `covers`, `media` public read และเขียนเฉพาะโฟลเดอร์ของผู้ใช้
- ✅ Realtime publication แบบตรวจก่อนเพิ่มตาราง
- ✅ RPC `is_handle_available`, `ensure_profile`, `increment_post_views`, `get_or_create_conversation`
- ✅ SQL idempotent เท่าที่ทำได้และ parse ด้วย PostgreSQL grammar ผ่าน 220 statements
- ⚠️ ยังไม่ได้รัน schema บน Supabase project จริง จึงต้องยืนยัน Auth/Storage/Realtime/RLS ตอน deploy ครั้งแรก

### Mock/local tests เพิ่มเติม

ทดสอบด้วย Chromium/Playwright และ mock Supabase client ในเครื่อง **19/19 checks ผ่าน**:

- Local mode render, สถานะ config missing, modal วิธีเชื่อม, โพสต์ local, mobile overflow, console errors
- Migration prompt, upload โพสต์ของตัวเอง, ไม่ upload seed posts
- Pull โพสต์จากผู้ใช้อื่น, like sync, สร้างโพสต์แล้ว sync, settings sync
- จำลองข้อมูลเปลี่ยนจาก session ที่สองแล้ว pull เห็นโพสต์ใหม่
- Desktop และ 320px ไม่มี horizontal overflow, ไม่มี console/page error

### ยังต้องทำกับ project จริง

- ❌ ยังไม่มี Supabase Project URL + publishable/anon key จึงยังอ้างไม่ได้ว่า sync ใช้งานจริง
- ❌ ต้องรัน `supabase/schema.sql`, ตั้ง Auth Site/Redirect URLs และทดสอบสมัคร/login สอง session/สองเครื่อง
- ⚠️ Scheduled posts ยังไม่มี server cron และไม่มี push notification
- ⚠️ Grok/Premium/เทรนด์/บัญชีจริงยังเป็น simulation/local data

## ผลทดสอบ backend จริง 2026-12-30

- ✅ Supabase migrations apply ครบ 4 รายการ
- ✅ สมัคร/login สองบัญชีและ session คงอยู่หลัง reload
- ✅ บัญชีแรกโพสต์ บัญชีที่สองเห็นโพสต์จาก backend และกดไลก์ sync สำเร็จ
- ✅ กลับเข้าบัญชีแรกแล้วโพสต์และไลก์ยังอยู่
- ✅ บัญชีใหม่ใช้ handle ที่กรอกตอนสมัครจริง

## 12. รอบ cron / moderation / Web Push / provider integration

### โค้ดที่เพิ่ม

- ✅ Migration moderation: `user_roles`, `content_reports`, `moderation_actions`,
  โพสต์ซ่อนโดยผู้ดูแล, บัญชีถูกระงับ, RLS/grants, RPC `submit_content_report`
  และ `moderate_report`, audit log
- ✅ Frontend รายงานโพสต์จริงเข้า backend เมื่อ login และโพสต์อยู่บน Supabase;
  โพสต์จริง/local ยังรายงานเฉพาะในเครื่องและแสดงข้อความตามจริง
- ✅ หน้า `#/moderation` เฉพาะ role admin/moderator: dismiss/resolve,
  hide/remove/restore post, suspend/unsuspend profile, audit log ล่าสุด
- ✅ Migration scheduled cron: เปิด `pg_cron`, job ทุก 1 นาที,
  ใช้ scheduled id เป็น post id, `FOR UPDATE SKIP LOCKED`, เคารพ author handle
  ปัจจุบัน, suspended profile, community/quote ที่ยังมีอยู่, poll/media/location
- ✅ Frontend เมื่อ login ไม่เผยแพร่ scheduled cloud เอง จึงไม่ซ้ำกับ server cron;
  pull จะตัดคิวที่ server เผยแพร่แล้ว และ scheduled media upload ไป Storage ก่อน sync
- ✅ PWA/Web Push: `sw.js`, `manifest.webmanifest`, icons ต้นฉบับ,
  `push_subscriptions`, `push_outbox`, trigger จาก notifications,
  UI เปิด/ปิด/ทดสอบ และสถานะรอ VAPID อย่างชัดเจน
- ✅ Edge Functions: `send-push`, `ai-assistant`, `premium-checkout`
  พร้อม `supabase/config.toml`; secret อ่านจาก environment เท่านั้น
- ✅ Storage migration: policy แยก bucket, public read, write เฉพาะ
  `<auth.uid()>/...`, file size/MIME limits
- ⚠️ ยังไม่ได้ deploy/ทดสอบกับ Supabase จริงในรอบเขียนโค้ดนี้ จึงยังไม่ยืนยันว่า
  cron job, Edge Functions, Storage policy count และ Web Push ทำงานบน production
- ⚠️ Web Push ยังส่งจริงไม่ได้จนกว่าจะสร้าง VAPID keys, ใส่ public key ใน frontend,
  ตั้ง private key/webhook secret ใน Edge Function secrets และ Vault
- ⚠️ AI/Premium ยังไม่ใช่บริการจริงจนกว่าจะเชื่อม provider และทดสอบ checkout/webhook
- ⚠️ เทรนด์และบัญชี/โพสต์จริงยังเป็นข้อมูลสมมติ ไม่ใช่ข้อมูล X จริง

## 13. รอบ Web Push bootstrap อัตโนมัติ + ตรวจ Storage/report

### โค้ดที่เพิ่ม/แก้

- ✅ Migration `20261230071401_push_bootstrap.sql`: ตาราง private
  `app_private_config` (RLS เปิด ไม่มี policy ให้ anon/authenticated,
  revoke สิทธิ์ตารางทั้งหมด) เก็บ VAPID private key + webhook secret
  ที่เซิร์ฟเวอร์สร้างเองเท่านั้น
- ✅ RPC `get_public_app_config()` ให้ anon/authenticated อ่านเฉพาะ
  VAPID public key + เวลาตั้งค่า ส่วน `get_push_private_config()` และ
  `store_push_bootstrap()` เรียกได้เฉพาะ service role และ store ตรวจ
  role `admin` ของผู้ตั้งค่าอีกชั้น พร้อม insert แบบ first-writer-wins
  จึงล็อกหลังครั้งแรกและ rotate จาก client ไม่ได้
- ✅ Edge Function `push-bootstrap` (`verify_jwt = true`): ต้อง login และ
  เป็น admin เท่านั้น สร้าง VAPID keys + webhook secret ฝั่งเซิร์ฟเวอร์
  ไม่คืน/ไม่ log private material และไม่สร้างคีย์ทับ env config เดิม
- ✅ `send-push` อ่าน config จาก private bootstrap ก่อน แล้ว fallback ไป
  Edge Function secrets; status คืนเฉพาะ configured/source/public key
  โหมด drain ใช้ webhook secret หรือ admin JWT เท่านั้น
- ✅ Outbox claim แบบ atomic (`FOR UPDATE SKIP LOCKED`) พร้อม
  claimed/next-attempt, retry สูงสุด 5 ครั้งแบบ backoff และกู้แถว
  processing ที่ค้างเกิน 10 นาที trigger + cron ทุก 1 นาทีเรียก
  `send-push` ผ่าน `pg_net` โดยอ่าน URL/secret จาก private config
  ตอน runtime ไม่ฝัง secret ใน migration/repo (Vault เดิมเป็น fallback)
- ✅ Frontend ดึง VAPID public key จาก backend ตอนโหลดเว็บ/login/settings
  แสดงสถานะแยกสำหรับผู้เยี่ยมชม/ผู้ใช้ทั่วไป/admin มีปุ่ม bootstrap
  เฉพาะ admin เมื่อยังไม่ตั้งค่า และตรวจ subscription ที่ใช้คีย์เก่า
  เพื่อให้กดอัปเดตสมัครใหม่ได้
- ✅ `claim_push_subscription()` RPC ผูก endpoint เดิมบนเครื่องที่แชร์กัน
  ให้บัญชีปัจจุบันได้โดยไม่ชน RLS ของบัญชีเดิม
- ✅ Storage upload ทุกเส้นทาง (avatar `avatars/<uid>/avatar.*`,
  cover `covers/<uid>/cover.*`, โพสต์/ตั้งเวลา `media/<uid>/posts/<id>-<i>.*`,
  ข้อความ `media/<uid>/messages/<id>.*`) ตรง policy `<auth.uid()>/...`
  และ sanitize path segment/extension กัน `..` และอักขระแปลก
- ✅ Report แยก backend/local ชัดเจน: โพสต์จริงส่งเข้า
  `content_reports` อย่างเดียว ไม่ปนเข้า `state.reports`/`user_private_state`
  โพสต์จริง/local เก็บในเครื่องอย่างเดียว รายงานของตัวเองจาก backend
  ใช้ซ่อนโพสต์ข้ามเครื่อง และรายงานที่ส่งไม่สำเร็จจะค้างใน pending list
  ของบัญชีนั้นเพื่อลองส่งใหม่หลัง pull/sync ครั้งถัดไป
- ⚠️ ยังไม่ถือว่า Web Push live จนกว่าจะ deploy migration/functions,
  admin bootstrap บน production, เปิด subscription บนอุปกรณ์จริง และ
  ทดสอบส่งจากเซิร์ฟเวอร์ + notification จริงผ่าน
- ⚠️ Bucket `media` ยังเป็น public read ตามเดิม สื่อในข้อความจึงเข้าถึงได้
  ด้วย public URL หากรู้ลิงก์ ไม่ใช่การเข้ารหัสแบบ end-to-end
- ⚠️ AI ภายนอกยังต้องตั้งค่า provider ส่วน Premium ต้องตั้ง Stripe account/ราคา/webhook และทดสอบ test mode ก่อนเปิด live

## 14. รอบแก้ repo ให้ตรง production: service_role grants

- ✅ Production Web Push bootstrap สำเร็จและล็อกบนเซิร์ฟเวอร์แล้ว
  แต่ระหว่างทางพบว่า migration เดิมไม่ได้ grant สิทธิ์ให้ `service_role`
  ต้องรัน SQL เฉพาะหน้า (`select` บน `user_roles` และ
  `select/insert/update/delete` บน `push_subscriptions`/`push_outbox`)
  ใน SQL Editor ก่อน bootstrap จึงผ่าน
- ✅ Migration ใหม่ `20261230072700_service_role_grants.sql` บันทึกสิทธิ์
  ที่จำเป็นทั้งหมดลง repo โดยตรวจทุก caller แล้วให้แคบที่สุด:
  `select` บน `user_roles` (isAdmin), `select/update/delete` บน
  `push_subscriptions` (อ่าน/ประทับเวลา/ลบ endpoint หมดอายุ),
  `select/update` บน `push_outbox` (ประทับสถานะหลัง claim)
  และ re-assert execute RPC `get_push_private_config`,
  `store_push_bootstrap`, `claim_push_outbox` ให้ service role
- ✅ ไม่ grant เกินจำเป็น: ไม่มีโค้ด insert เข้า `push_subscriptions`/
  `push_outbox` ด้วย service role และไม่มีโค้ด delete จาก `push_outbox`
  จึงแคบกว่า grant ฉุกเฉินบน production และ migration มี revoke
  ตัดสิทธิ์ส่วนเกินนั้นออกเมื่อ apply ให้ live ตรงกับ audit ส่วน `ai-assistant`/
  `premium-checkout` ไม่ใช้ service role แตะตาราง moderation RPC
  เป็น security definer สำหรับ authenticated และ pg_cron/trigger
  รันด้วยเจ้าของ job ไม่ใช่ service role
- ✅ ต่อท้าย SQL ชุดเดียวกันลง `supabase/schema.sql` และอัปเดต README,
  checklist นี้, `supabase/README.md` และไฟล์ zip ให้ตรงกัน
- ⚠️ ยังไม่ยืนยัน Web Push ส่งถึงอุปกรณ์จริง (เบราว์เซอร์ทดสอบบล็อกสิทธิ์
  แจ้งเตือน) ต้องเปิด subscription บนอุปกรณ์จริงและทดสอบส่งก่อนอ้างว่า
  push ใช้งานได้ครบวงจร
- ⚠️ AI ยังรอ provider ส่วน Premium โค้ด Stripe พร้อมแต่รอผู้ดูแลตั้ง account/ราคา/secrets

## 15. รอบเปลี่ยนชื่อผู้ใช้ (@handle)

- ✅ ช่อง @handle ในฟอร์มแก้ไขโปรไฟล์ พร้อม validation 3–15 ตัว
  `A-Z a-z 0-9 _`, ตัด `@` นำหน้าให้อัตโนมัติ, ตรวจซ้ำแบบสด
  (case-insensitive) และข้อความ error ภาษาไทยใต้ช่องกรอก
  (`role="alert"`, `aria-invalid`) โหมด local ตรวจซ้ำกับบัญชีจริง
- ✅ Migration `20261230084001_change_handle.sql`: ตาราง
  `profile_handle_history` (อ่านสาธารณะ เขียนได้เฉพาะ RPC),
  RPC `change_handle` (authenticated เท่านั้น) และ
  `check_handle_availability`, `is_handle_available` นับ handle เดิม
  ที่ถูกจองว่าถูกใช้แล้ว
- ✅ `change_handle` อัปเดตใน transaction เดียว: `profiles.handle`,
  `posts.author_handle`, `replies.author_handle`,
  `follows.following_handle`, `notifications.actor_handle`,
  muted/blocked/list members ใน `user_private_state` ของทุกบัญชี
  และ `scheduled_posts.payload.handle` ของเจ้าของ เนื้อโพสต์เดิม
  ไม่ถูกเขียนทับ
- ✅ Guard trigger ปิดการแก้ `profiles.handle` ตรงจาก client
  (ต้องผ่าน RPC ที่ตั้ง transaction-local flag) และกันการ insert
  โปรไฟล์ด้วย handle เดิมของผู้อื่น ส่วน trigger สมัครสมาชิก
  fallback ไป handle อื่นแทนการทำให้ signup พัง
- ✅ ลิงก์ `#/profile/<handle-เดิม>` และ @mention เดิม resolve ไป
  handle ปัจจุบันผ่านประวัติ handle (รวมตัวพิมพ์เล็ก/ใหญ่ต่างกัน)
  เจ้าของเปลี่ยนกลับไป handle เดิมของตัวเองได้
- ⚠️ Production พบ error `column reference "old_handle" is ambiguous`
  เพราะตัวแปร PL/pgSQL ชื่อ `old_handle` ชนคอลัมน์
  `profile_handle_history.old_handle` จึงเพิ่ม migration
  `20261230084700_fix_change_handle_ambiguity.sql` replace
  `change_handle`, `check_handle_availability`, `is_handle_available`,
  guard insert trigger function และ signup trigger function ด้วยตัวแปร
  `v_old_handle`/`v_uid`/`v_candidate` พร้อม qualify alias ทุก query
  ต้อง deploy migration แก้นี้ก่อนลองเปลี่ยน handle บน production อีกครั้ง

## 16. รอบ Premium Stripe + เก็บกวาดข้อมูลตัวอย่าง

- ✅ ลบ seed posts/accounts/trends/lists/communities/conversations/notifications
  ออกจากสถานะเริ่มต้น และกรอง record seed เดิมออกจาก localStorage เมื่อโหลด
  โดยไม่ลบโพสต์จริงของผู้ใช้
- ✅ เทรนด์คำนวณจากแฮชแท็กในโพสต์จริง คำแนะนำติดตามใช้บัญชีจริง
  ข้อความไม่มีการตอบกลับอัตโนมัติ และทุกหน้าใช้ empty state ภาษาไทยเมื่อไม่มีข้อมูล
- ✅ ลบปุ่มเปิด/ปิด Premium จำลอง สิทธิ Premium มาจาก
  `premium_entitlements` ที่ยังไม่หมดอายุเท่านั้น localStorage/import ปลอมสิทธิไม่ได้
- ✅ Stripe Checkout บัตรรายเดือน recurring และ PromptPay 30 วันจ่ายครั้งเดียว
  ราคามาจาก Stripe Price IDs หรือ `STRIPE_PREMIUM_AMOUNT_SATANG` ฝั่งเซิร์ฟเวอร์
- ✅ Customer Portal สำหรับจัดการ/ยกเลิก subscription
- ✅ Webhook ตรวจ HMAC signature จาก raw body, เก็บ `payment_events`
  กันประมวลผลซ้ำ และอัปเดต entitlement/subscription/profile จาก event ที่ยืนยันแล้ว
- ✅ RLS: ผู้ใช้อ่าน billing state ของตัวเองเท่านั้น `payment_events`
  ไม่มี client policy และ service role ได้สิทธิ์เฉพาะตาราง/งานที่โค้ดใช้
- ⚠️ ยังไม่ถือว่าเก็บเงิน live จนกว่าผู้ดูแลจะยืนยัน Stripe account/ธนาคาร
  กำหนดราคา เปิด PromptPay ตั้ง webhook/secrets และทดสอบ test mode ครบ

## Premium ช่องทางหลักตามผู้ใช้เลือก

- [x] ราคา 99 บาท/เดือน แสดงเป็นค่าเริ่มต้นและ config ตัวอย่าง 9900 สตางค์ เซิร์ฟเวอร์ตรวจยอดเอง
- [x] TrueMoney ซองอั่งเปาเข้าบอร์ 0969732390 ผ่าน Edge Function เท่านั้น
- [x] โอน PromptPay/ธนาคารเข้าเบอร์เดียวกันและอัปโหลดสลิปตรวจผ่าน Edge Function
- [x] คำเตือนรูปสลิป ชื่อ และ IP อาจถูกเก็บ/ส่งให้ผู้ดูแลร้านโดยผู้ให้บริการตรวจ
- [x] กัน replay ด้วย hash ของ voucherCode/ref_no, ตรวจ duplicate, ยอด, ผู้รับลงท้าย และเวลาสลิป
- [x] เปิดหรือขยาย Premium 30 วันจาก entitlement ฝั่งเซิร์ฟเวอร์
- [x] Stripe เป็นช่องทางเสริมแบบพับเก็บเมื่อตั้งค่าแล้ว ไม่บังช่องทางหลัก
- [ ] ทดสอบจ่ายจริง production ด้วยซอง/สลิปของผู้ใช้หลัง deploy

## 17. รอบเก็บกวาด UI จากภาพหน้าจอผู้ใช้

- [x] ลบ “ดาวน์โหลด index.html”, “เกี่ยวกับเว็บนี้” และ “รีเซ็ตข้อมูลทั้งหมด” ออกจากเมนูเพิ่มเติมของผู้ใช้ทั่วไป รวมทั้งลิงก์ “เกี่ยวกับ” ในแถบขวา และลบฟังก์ชัน/handler ที่ไม่ใช้แล้ว
- [x] ย้ายการล้างข้อมูลไป Settings ส่วน “โซนอันตราย” เป็น “ล้างข้อมูลในเครื่องนี้” พร้อมคำเตือนว่าไม่ลบข้อมูลบนคลาวด์ ปิด cloud sync ระหว่างล้างแคช และดึงข้อมูลบัญชีกลับเมื่อยังเข้าสู่ระบบอยู่
- [x] เคลียร์ประวัติเริ่มต้นเดิมที่เขียนถึงเว็บฟีด standalone เป็นค่าว่างทั้งจาก local state และโปรไฟล์คลาวด์ โดยคงประวัติอื่นที่ผู้ใช้ตั้งเองไว้
- [x] เปลี่ยน placeholder เว็บไซต์จาก `example.com` และอีเมลจาก `you@example.com` เป็นข้อความไทย และเพิ่ม placeholder ประวัติ “เล่าเกี่ยวกับตัวคุณสั้น ๆ”
- [x] แก้ข้อความรูปโปรไฟล์/ภาพปกให้ตรงจริงว่า sync ผ่านบัญชีเมื่อเข้าสู่ระบบ และเก็บในเครื่องเมื่อยังไม่เข้าสู่ระบบ
- [x] ตรวจข้อความผู้ใช้เห็นที่พูดถึง standalone, simulation, ตัวอย่าง, ดาวน์โหลดไฟล์, reset และ about แล้วลบ/แก้จุดที่ไม่จำเป็นหรือทำให้เข้าใจผิด โดยคงคำว่าโหมดในเครื่องเฉพาะบริบทที่ยังไม่เข้าสู่ระบบหรือยังไม่ได้ตั้งค่า backend จริง
- [x] ปรับ popover มือถือให้อยู่ใน viewport เสมอ กว้างตามจอ เลื่อนภายในเมื่อจอเตี้ย และปิดเมื่อแตะนอกเมนู กด Esc เลื่อนหน้า หรือ resize

## 18. รอบใช้สกิลที่ติดตั้งตรวจเว็บ (2026-12-30)

สกิลที่ใช้: systematic-debugging, webapp-testing, security-review,
supabase-postgres-best-practices (references ของสกิลไม่ได้ติดตั้งมาด้วย),
verification-before-completion — ติดตั้งแบบ prompt-only ไม่รันสคริปต์ต้นทาง

- [x] Chromium headless ตรวจ Home/Explore/Notifications/Messages/Bookmarks/
  Profile/Premium/Settings/Moderation ที่ desktop/430/390/320px
  (36 route-viewport) ไม่พบ horizontal overflow, หน้าว่าง, ข้อความเก่า
  หรือ console/page error หลังแก้ (error เดียวคือ CDN ที่ชุดทดสอบบล็อกเอง)
- [x] แก้แท็บ Explore ล้นขอบจอ 320/390px (min-width 104px → 76px)
- [x] XSS probe: โพสต์ `<img onerror>` ไม่ execute ไม่สร้าง element จริง
  แสดงเป็นข้อความ escape ถูกต้อง
- [x] ปุ่มทุกหน้า desktop/mobile มีชื่อ accessible, route ผิด/โปรไฟล์ไม่มีจริง
  แสดงหน้าไม่พบ, auth modal, poll/schedule/emoji/GIF/location เปิดได้,
  ธีมสลับได้, โพสต์ยาวไม่ล้นจอ
- [x] ข้อความตั้งเวลาโพสต์แยกตามสถานะ login (server cron vs ในเครื่อง)
- [x] Realtime: โพสต์ subscribe เฉพาะ INSERT/DELETE กัน view-count update
  กระตุ้น full pull, debounce pull 1.5 วินาที, replies/messages ดึงล่าสุดก่อน
- [x] Scheduled upsert แยก batch แถวใหม่/แถวเดิม กัน published_at ถูกเติม null
- [x] Migration `20261230152000_skill_review_hardening.sql` และต่อเข้า
  `supabase/schema.sql` แล้ว: atomic Premium grant ทั้ง manual/Stripe
  PromptPay, atomic webhook claim, RLS InitPlan, คืนเงื่อนไขผู้รับข้อความ,
  guard trigger คอลัมน์สำคัญ 5 ตาราง, report race, push retry cap,
  scheduled attempts/backoff/dead-letter, index ชุดใหม่, realtime
  publication ครบ, ตัด service_role grant ที่ไม่ใช้
- [x] premium-manual: magic bytes สลิป, rate limit 10 ครั้ง/ชั่วโมง,
  receiver match เข้มขึ้น, กู้สลิปที่ grant พังกลางทางได้
- [x] stripe-webhook: claim/grant atomic, เช็กยอดขั้นต่ำ, ไม่ตัดสิทธิ์
  ช่องทางอื่นที่ยาวกว่า, timeout ให้ Stripe/AI fetch
- [ ] Deploy migration + Edge Functions ที่แก้ขึ้น production และตรวจ
  Database > Migrations / cron / Premium status หลัง deploy
- [ ] ทดสอบจ่ายจริง production (ซอง TrueMoney/สลิป 99 บาท) และลองส่งซ้ำ
  เพื่อยืนยันกัน replay บนระบบจริง
- [ ] เปลี่ยน client จาก bulk pull เป็น pagination/aggregate counts
  และ realtime merge เฉพาะแถว (งานโครงสร้าง ยังไม่ทำในรอบนี้)
- [ ] Rate limit ฝั่งเซิร์ฟเวอร์สำหรับ ai-assistant เมื่อเชื่อม provider จริง
- [x] Security follow-ups: บังคับ author/following/actor handle จากโปรไฟล์จริง
  กัน impersonation, moderator ห้ามตัดสินเคสตัวเอง/ปิดเคสซ้ำ/ระงับ admin,
  guard โปรไฟล์ insert, community role, รายงานผ่าน RPC เท่านั้น,
  โพสต์ใหม่ view=0 ไม่ future-date, Storage select เฉพาะโฟลเดอร์ตัวเอง,
  push endpoint allowlist, service worker navigate เฉพาะในเว็บตัวเอง
- [ ] ยังไม่แก้รอบนี้: rate limit interaction/AI ทั้งระบบ, quota Storage ต่อผู้ใช้,
  pin เวอร์ชัน + SRI ให้ supabase-js CDN, CORS allowlist, body-size cap
  ก่อน parse ใน Edge Functions, HMAC hash สำหรับสลิป/ซอง

## รอบปรับเลย์เอาต์ใกล้ X ต้นฉบับ (2026-12-30)

- [x] Edit Profile: ปุ่มบันทึกขาว/ดำ, ภาพปกเต็มกว้าง + กล้องกลางภาพ,
  อวตารซ้อนทับ + กล้อง, ฟิลด์แบบ label ในช่อง, สีสำรองยุบไว้และวงกลมสะอาด,
  ข้อความ sync ตามสถานะ login (mock login แสดง "รูปจะ sync ไปกับบัญชีของคุณ")
- [x] Home/Explore/Notifications/Messages/Bookmarks/Profile/Post detail/
  Composer/Premium/Settings/Lists/Communities/Moderation: header, tabs,
  bottom nav, FAB ขนนก, avatar, spacing, buttons, post actions, menus,
  empty states ปรับใกล้ต้นฉบับและตัดข้อความอธิบายเกิน
- [x] Chromium headless (บล็อก Supabase/CDN) ตรวจ 320/390/430px ทุก route
  ไม่มี horizontal overflow, สร้างโพสต์/ถูกใจ/เปิดรายละเอียด/แก้โปรไฟล์และบันทึก
  ในโหมด local ได้, เลือกสีสำรองแล้ว `aria-pressed=true`, ไม่มี console error,
  desktop 1280px ไม่ล้นและ composer อินไลน์ยังอยู่
- [ ] Deploy ไฟล์รอบนี้ขึ้น GitHub Pages แล้วตรวจบนอุปกรณ์จริงของผู้ใช้

## 19. รอบคุณภาพจริงตามคำสั่ง “ทำดีๆ” (2026-12-30)

สกิลที่ใช้: code-review-and-quality, web-perf, security-review,
supabase-postgres-best-practices, verification-before-completion

- [x] Pin `@supabase/supabase-js@2.121.0` exact พร้อม SRI
  `sha384-8iyj9fdzaHyaEbnrpV+/XO7DfQDpyCLUCXjvf8ZUSCdo2V6Tl2aFEkgp+PKsaN+p`
  คำนวณจากไฟล์ CDN จริง 223,499 bytes และทดสอบ browser enforcement
  บน localhost ว่า hash ตรงโหลดได้/hash ผิดถูกบล็อก
- [x] CSP ไม่มี `script-src 'unsafe-inline'` ใช้ sha256 hash ของ
  config script, main script และ style block ส่วน
  `style-src-attr 'unsafe-inline'` เหลือเฉพาะ style attribute จาก template
  แก้ inline script/style ทุกครั้งต้องคำนวณ hash ใหม่
- [x] ลด bulk pull จาก 21 query ทั้งชุดเป็น core + lazy ตามหน้า/สิทธิ์
  notifications/messages/moderation/handle history ไม่โหลดเต็มก่อนจำเป็น
  badge ใช้ lightweight count/query และ push ไม่ลบข้อมูลกลุ่มที่ยังไม่โหลด
- [x] Upload magic bytes: JPEG/PNG/GIF/WebP/MP4/WebM/Ogg-Theora
  ปฏิเสธ MOV/Matroska/Ogg audio/HTML ปลอมนามสกุล และสลิปปลอมไม่เรียก
  Edge Function; pixel-flood guard 40MP ตอนบีบรูป
- [x] Visual มือถือ: Premium input/file button, message list ellipsis,
  settings grid, empty state/modal spacing, input 16px กัน iOS zoom,
  post-head truncation และ profile avatar/cover ที่ 430px
- [x] Edge Functions ทุกตัว: CORS allowlist GitHub Pages/localhost/
  127.0.0.1/Origin null, ไม่มี wildcard, webhook/cron ไม่มี Origin ผ่านได้,
  body cap ก่อน parse จาก stream จริง, provider response cap,
  error response ไม่รั่ว `error.message`
- [x] Migration `20261230160000_backend_security_hardening.sql`
  ต่อเข้า `supabase/schema.sql` แบบ verbatim:
  AI rate limit 10/นาที + 200/วันผ่าน RPC service-role,
  interaction limits posts/replies/messages โดยไม่พัง bulk re-sync,
  reserved handles ชื่อระบบและ variant โดยไม่ reserve `maisonanurak`
  และ grandfather ผู้ถือเดิม, Storage quota 200MB + 2,000 objects/ผู้ใช้
- [x] หลักฐาน local: Chromium 20 route × 320/390/430px overflow 0
  console ว่างในชุด mock, actions like/post/search/edit profile/Premium/
  settings/auth mock ผ่าน, JS syntax ผ่าน, TS ทุก Edge Function parse ผ่าน,
  SQL static ผ่าน, secret scan ไม่พบ secret จริง
- [x] ขนาด `index.html` 349,338 → 369,097 bytes (+5.7%, gzip 89,006)
  ไฟล์ใหญ่ขึ้นจาก lazy/magic/CSS แต่ payload ต่อ pull ลดลง
  render local 390px FCP ประมาณ 296–628ms ในชุดที่บล็อก CDN/Supabase
- [ ] Deploy migration ก่อน Edge Functions แล้ว smoke test production:
  login/sync, core pull column names, AI rate limit, reserved handle,
  Storage upload/quota, Premium forms และ CORS จาก GitHub Pages จริง
- [ ] ข้อจำกัดคงเหลือ: Storage magic bytes ทำใน Postgres ไม่ได้,
  interaction limit หนีได้ด้วย backdate เกิน 1 ชั่วโมงเพื่อไม่พังประวัติเก่า,
  likes/follows ยังไม่มี rate limit, limit ใหม่ตัด count เมื่อเกินเพดาน
