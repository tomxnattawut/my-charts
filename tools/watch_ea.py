#!/usr/bin/env python3
"""เฝ้าดู EA TradeBridge: ถ้าหยุดส่งข้อมูลเกิน 5 นาที ส่งเตือนเข้า Telegram ครั้งเดียว
และส่งอีกครั้งเมื่อกลับมาออนไลน์

รันจาก GitHub Actions ทุก ~5 นาที (.github/workflows/watch.yml)
ต้องตั้ง Repository secrets: FB_SECRET, TRADE_UID, TG_TOKEN, TG_CHAT
ค่าลับทั้งหมดอยู่ใน GitHub Secrets เท่านั้น ห้ามใส่ในไฟล์นี้
"""
import json, os, sys, time, urllib.parse, urllib.request
from datetime import datetime, timezone, timedelta

DB = os.environ.get('FB_URL', 'https://my-charts-22d62-default-rtdb.asia-southeast1.firebasedatabase.app')
SECRET, UID = os.environ.get('FB_SECRET', ''), os.environ.get('TRADE_UID', '')
TG_TOKEN, TG_CHAT = os.environ.get('TG_TOKEN', ''), os.environ.get('TG_CHAT', '')
STALE = 300  # วินาทีที่ไม่มีสัญญาณ ถือว่าหลุด
TH = timezone(timedelta(hours=7))


def db(path, method='GET', body=None):
    url = f"{DB}/users/{UID}/{path}.json?auth={urllib.parse.quote(SECRET)}"
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers={'Content-Type': 'application/json'})
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.loads(r.read() or 'null')


def tg(text):
    data = urllib.parse.urlencode({'chat_id': TG_CHAT, 'text': text}).encode()
    urllib.request.urlopen(f"https://api.telegram.org/bot{TG_TOKEN}/sendMessage", data, timeout=20).read()


def n(x):
    return len(x) if isinstance(x, (list, dict)) else 0


def main():
    if not all([SECRET, UID, TG_TOKEN, TG_CHAT]):
        print('ยังไม่ได้ตั้ง secrets ครบ (FB_SECRET, TRADE_UID, TG_TOKEN, TG_CHAT) — ข้าม')
        return
    now = time.time()
    d = db('trade') or {}
    if os.environ.get('TEST') == 'true':
        t0 = float(d.get('t') or 0)
        tg(f"🧪 ทดสอบระบบเฝ้า EA: ต่อ Firebase ได้ · สัญญาณล่าสุดเมื่อ {int(now - t0) if t0 else '-'} วินาทีก่อน · ระบบพร้อมเตือนแล้ว")
        print('sent test');return
    w = db('watch') or {}
    t = float(d.get('t') or 0)
    age = now - t if t else 1e9
    off = bool(d.get('off')) or age > STALE
    npos, nord = n(d.get('pos')), n(d.get('ord'))
    th = datetime.now(TH)
    # เสาร์ 05:00 ถึง จันทร์ 05:00 (ตลาดปิด) ถ้าไม่มีออเดอร์ค้าง ไม่ต้องเตือน
    weekend = (th.weekday() == 5 and th.hour >= 5) or th.weekday() == 6 or (th.weekday() == 0 and th.hour < 5)
    last = datetime.fromtimestamp(t, TH).strftime('%d/%m %H:%M') if t else '-'
    print(f"off={off} age={int(age)}s pos={npos} ord={nord} weekend={weekend} down={w.get('down')}")

    if off and not w.get('down'):
        if weekend and npos + nord == 0:
            return
        if npos + nord:
            msg = (f"🚨 EA TradeBridge หลุด! (สัญญาณล่าสุด {last})\n"
                   f"มีออเดอร์ค้าง {npos} ไม้ + pending {nord}\n"
                   "เว็บสั่งเทรดไม่ได้ และ TM5 อาจไม่ได้ดูแล BE\n"
                   "เช็กคอม / เน็ต / MT5 หรือจัดการผ่านแอป MT5 บนมือถือ")
        else:
            msg = (f"⚠️ EA TradeBridge ออฟไลน์ (สัญญาณล่าสุด {last})\n"
                   "ไม่มีออเดอร์ค้าง · เว็บจะสั่งเทรดไม่ได้จนกว่าคอมจะกลับมา")
        tg(msg)
        db('watch', 'PUT', {'down': True, 't': int(now)})
    elif not off and w.get('down'):
        tg(f"✅ EA TradeBridge กลับมาออนไลน์แล้ว · ออเดอร์เปิดอยู่ {npos} ไม้")
        db('watch', 'PUT', {'down': False, 't': int(now)})


if __name__ == '__main__':
    try:
        main()
    except Exception as e:  # ไม่ให้ workflow ล้มจนส่งอีเมลรบกวน แค่พิมพ์ error
        print('error:', type(e).__name__, str(e)[:200].replace(SECRET, '***') if SECRET else str(e)[:200])
        sys.exit(0)
