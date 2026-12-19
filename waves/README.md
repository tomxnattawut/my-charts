# ผลนับคลื่น NEoWave (เขียนโดย Claude)

แอปแสดงไฟล์เหล่านี้เฉพาะในเลย์เอาต์ชื่อ **Claude NEoWave** ชื่อไฟล์ = ชื่อบน Yahoo (`^` `=` `.` เปลี่ยนเป็น `_`) เช่น `AAPL.json`, `GC_F.json`, `BTC-USD.json`

```json
{"sym":"AAPL","updated":"2026-12-19","summary":"[3] -> (5) -> 4",
 "labels":[{"t":"2003-04-17","p":0.23,"text":"[2]","pos":"below","link":"P","color":"#ffa726","size":15,"tfs":["3M","1M"]}],
 "zones":[{"p1":230,"p2":250,"from":"2026-12-19","text":"Buy zone wave 4"}],
 "lines":[{"p":169,"text":"Invalidation 169"}]}
```
- labels: t = วันที่ (YYYY-MM-DD), p = ราคา, pos = above/below, link = ชื่อกลุ่มที่ลากเส้นเชื่อม, tfs = แสดงเฉพาะ TF เหล่านี้ (ไม่ใส่ = ทุก TF)
- zones: กล่องโซน เริ่มที่ from (ไม่ใส่ = แท่งล่าสุด) ยาวไปขอบขวา
- lines: เส้นแนวนอน (เช่น จุด invalidation)
