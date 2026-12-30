// ตัวอย่าง public config สำหรับ Supabase
// วิธีใช้จริง: คัดลอกค่าไปใส่ใน window.XFEED_SUPABASE_CONFIG ที่ต้น index.html
// ใช้เฉพาะ Project URL + publishable/anon key + VAPID public key เท่านั้น
// ห้ามใส่ service_role key, secret key, VAPID private key, AI/payment secret
// หรือรหัสผ่านฐานข้อมูลใน frontend/repo
window.XFEED_SUPABASE_CONFIG = {
  url: "https://YOUR_PROJECT_REF.supabase.co",
  publishableKey: "sb_publishable_REPLACE_ME",
  // เว้นว่างไว้จนกว่าจะสร้างคู่ VAPID key และตั้ง private key เป็น
  // Supabase Edge Function secret แล้วเท่านั้น
  vapidPublicKey: ""
};
