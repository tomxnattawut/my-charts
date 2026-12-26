# NOTES — บันทึกส่งต่องาน (อ่านก่อนแก้ทุกครั้ง)

เว็บกราฟส่วนตัวแทน TradingView ของ tomxnattawut · ใช้บนคอม, iPad, Samsung S24
URL: https://tomxnattawut.github.io/my-charts · repo นี้ (GitHub Pages จาก branch `main`)
เจ้าของเทรด US30 / USTEC (Exness MT5 บัญชี **Pro** ชื่อสัญลักษณ์ไม่มี suffix และอาจเป็นตัวเล็ก เช่น us30, ustec, btcusd)

## กฎความปลอดภัย (ห้ามละเมิด)
- **ห้าม** ใส่ Firebase Database secret, Telegram bot token หรือ UID ลงในเว็บ/ไฟล์ใน repo หรือขอให้ส่งในแชต
  ค่าลับอยู่ใน Inputs ของ EA บนเครื่องผู้ใช้ และใน GitHub Repository secrets เท่านั้น
  (`firebase-config.js` / `firebaseConfig` เป็นค่าสาธารณะ ใส่ได้)
- เทรดด้วยเงินจริง: TradeBridge ต้องมีตัวเดียว (มี lock), AllowTrading เริ่ม false, มี MaxLot / MaxRiskPercent / MaxOrdersPerDay / MaxAgeSec
- ผู้ใช้ขอ: กด EXEC, ลากเส้นออเดอร์ = ไม่มี confirm (มีกันกดซ้ำ 2.5 วิ) · Close All กลุ่ม = กดค้าง 0.6 วิ (`holdBtn`)
  · ปิดไม้เดี่ยว / 50% / 80% / BE / ลบ pending = มี confirm
- บนจอสัมผัส เส้น SL/TP/ราคารอเข้าของออเดอร์จริง ต้องกดค้าง 0.5 วิ ถึงลากได้

## ไฟล์
| ไฟล์ | หน้าที่ |
|---|---|
| `index.html` | แอปทั้งหมด (HTML+CSS+JS ไฟล์เดียว, Lightweight Charts v5.2.1) |
| `indicators.js` | อินดิเคเตอร์: STO, MACD (ตั้งค่าแบบ TV), RSI, EMA, SMA, VWAP, MTF Pullback V4.2, HTF-Fibo Flow · เปลี่ยนแล้วต้องเพิ่ม `?v=` ใน index.html |
| `firebase-config.js` | firebaseConfig (สาธารณะ) project `my-charts-22d62` RTDB asia-southeast1, Google sign-in |
| `mt5/ChartBridge.mq5` | ส่งแท่งเทียน/ราคา MT5 → Firebase `mt5/` (กราฟ "Exness MT5") |
| `mt5/MTFPullbackAlert.mq5` | เตือน L-ZONE/S-ZONE/BUY/SELL เข้า Telegram |
| `mt5/TradeBridge.mq5` (v2.06) | สะพานเทรด: ส่งพอร์ต → `users/{uid}/trade` ทุก 1 วิ (+heartbeat 30 วิ), รับคำสั่งจาก `users/{uid}/cmd`, ตอบที่ `users/{uid}/res` |
| `mt5/database.rules.json` | rules: `users/$uid` เฉพาะเจ้าของ, `mt5` อ่านได้เมื่อล็อกอิน เขียนไม่ได้ (EA เขียนด้วย secret) |
| `tools/fetch_history.py` + `.github/workflows/history.yml` | ดึงประวัติรายวัน Yahoo (~86 ตัว) → branch `data` (cron 08:30 ไทย อ.–ส.) ใช้กับ D/W/M/3M |
| `tools/watch_ea.py` + `.github/workflows/watch.yml` | เฝ้า TradeBridge ทุก ~5 นาที เตือน Telegram เมื่อหลุด>5 นาที / กลับมา (secrets: FB_SECRET, TRADE_UID, TG_TOKEN, TG_CHAT) · สถานะเก็บที่ `users/{uid}/watch` |
| `tools/make_waves.py`, `waves/*.json` | ผลนับคลื่น NEoWave → วาดบนกราฟเฉพาะเลย์เอาต์ชื่อ "Claude NEoWave" (รูปแบบใน `waves/README.md`) |

## TradeBridge คำสั่ง (`cmd` → EA)
`open` (ปกติ/แบ่ง TP/split entry แบบ TM5), `close`, `partial`, `be`, `mod` (sl/tp/e), `del`,
`closeall` (f=all/buy/sell/profit/loss), `partialall`, `beall` (ไม้เดียว = จุดเข้า, ≥2 ไม้ฝั่งเดียวกัน = SL ไปราคาเฉลี่ยถ่วง lot + BeExtra), `delall`
แบ่ง 2 เป้า: TP1 อยู่ที่ 1R (ไม่ใช่ครึ่งทาง) ต้องตรงกัน 3 ที่ = TM5 `InpTP1RR`, TradeBridge `TP1RR`, เว็บ `TP1_RR`
Magic 20261109 / comment "TM5" ให้ EA TM5 Trade Manager (ติด 1 ตัวต่อสัญลักษณ์) ทำ Auto BE RRR 0.7 ต่อ
EA inputs ที่ผู้ใช้ตั้ง: Symbols US30,USTEC · MaxLot 5 · MaxRisk 10% · 20 คำสั่ง/วัน

## ส่วนสำคัญใน index.html (ค้นด้วยชื่อ)
- `cells`, `act` (กราฟที่เลือก), `cfg` (เลย์เอาต์/ค่า), `sessionStorage tc_cur` (แต่ละแท็บเบราว์เซอร์เลย์เอาต์ของตัวเอง)
- `TradeLayer` (เส้นออเดอร์ + ลาก; ≥2 ไม้ฝั่งเดียวกัน = เส้น AVG รวม · BE trigger จากเฉลี่ยเฉพาะกลุ่ม split `TM5S|gid` เหมือน TM5, ไม้แยกกันแสดง BE ทีละไม้; ระยะเป็น point แบบ TM5), `Drawings` (Fibo, Long/Short — RR ล็อกตาม `cfg.tb.rr` เริ่ม 1.5)
- แถบเทรด: `updTbar`, `tbCalc`, `tbSend`, `renderMgr` (MANAGE), `renderPort` (แท็บพอร์ต), `#tside`
  คอม/iPad = อยู่บนสุดของแท็บพอร์ต · มือถือ (≤860px) = bottom sheet ครึ่งจอจากปุ่ม "เทรด"
- `cdTick` นับถอยหลังปิดแท่ง, `WaveLayer`, `yhQuotes`, เทมเพลตอินดิเคเตอร์ `TPL`
- ทดสอบ: เปิดไฟล์แบบ `file://` จะมี `window.__dbg` (trade, login, fakeDb, sent, y)

## ขั้นตอนแก้/ส่งขึ้นเว็บ
แก้ → `node --check` สคริปต์ → ทดสอบ Playwright → commit/push `main` → Pages ใช้ ~1–2 นาที (+cache ≤10 นาที; ผู้ใช้กด Ctrl+F5)
ถ้า Pages ไม่ build ให้ push empty commit

## ค้าง / ไอเดีย
- จำกัดขาดทุนต่อวันใน TradeBridge, แจ้ง Telegram เมื่อออเดอร์เปิด/โดน SL-TP, แท็บประวัติเทรด, คีย์ลัดบนคอม
- เพิ่ม BTCUSD ใน ChartBridge (ตอนนี้ BTC ใช้ราคา Binance)
- งานตั้งเวลา "NEoWave weekly report 26 tickers" (เสาร์ 08:57) ยังไม่ได้เขียนไฟล์ `waves/` อัตโนมัติ
