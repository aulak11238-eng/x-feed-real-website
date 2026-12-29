// ตัวอย่าง public config สำหรับ Supabase
// วิธีใช้จริง: คัดลอกค่า url และ publishableKey ไปใส่ใน
// window.XFEED_SUPABASE_CONFIG ที่ต้นไฟล์ index.html
// ใช้เฉพาะ Project URL + publishable/anon key เท่านั้น
// ห้ามใส่ service_role key, secret key หรือรหัสผ่านฐานข้อมูลใน frontend/repo
window.XFEED_SUPABASE_CONFIG = {
  url: "https://YOUR_PROJECT_REF.supabase.co",
  publishableKey: "sb_publishable_REPLACE_ME"
};
