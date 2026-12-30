// ตัวอย่าง public config สำหรับ Supabase
// วิธีใช้จริง: คัดลอกค่าไปใส่ใน window.XFEED_SUPABASE_CONFIG ที่ต้น index.html
// ใช้เฉพาะ Project URL + publishable/anon key เท่านั้น
// ห้ามใส่ service_role key, secret key, VAPID private key, AI/payment secret
// หรือรหัสผ่านฐานข้อมูลใน frontend/repo
window.XFEED_SUPABASE_CONFIG = {
  url: "https://YOUR_PROJECT_REF.supabase.co",
  publishableKey: "sb_publishable_REPLACE_ME",
  // ปกติเว้นว่างไว้: เว็บดึง VAPID public key จาก backend อัตโนมัติหลังผู้ดูแล
  // (admin) กดตั้งค่า Web Push อัตโนมัติใน Settings ครั้งแรก ค่านี้เป็นเพียง
  // legacy fallback สำหรับ deployment ที่ตั้ง VAPID ผ่าน Edge Function
  // secrets เองเท่านั้น และใส่ได้เฉพาะ public key
  vapidPublicKey: "",
  // Premium ราคาเริ่มต้น 99 บาท/เดือน (9900 สตางค์) และเบอร์รับเงิน
  // ตั้งจริงฝั่ง Edge Function env: PREMIUM_PRICE_SATANG=9900,
  // PREMIUM_RECEIVER_PHONE=0969732390 เซิร์ฟเวอร์เป็นผู้ตรวจยอดเสมอ
  premiumPriceSatang: 9900,
  premiumReceiverPhone: "0969732390"
};
