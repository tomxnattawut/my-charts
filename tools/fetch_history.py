#!/usr/bin/env python3
"""ดึงกราฟรายวันย้อนหลังทั้งหมด (ตั้งแต่เข้าตลาด) จาก Yahoo Finance แล้วเก็บเป็น JSON
ใช้กับแอป "กราฟของฉัน" (timeframe D / W / M / 3M) และงานนับคลื่น NEoWave
รันบน GitHub Actions แล้ว push ไปที่ branch "data" (ไม่เก็บประวัติ ไม่ทำให้ repo ใหญ่ขึ้น)
  python3 tools/fetch_history.py out_dir
"""
import json, os, sys, time, urllib.request, urllib.parse

STOCKS = ('AAPL AMZN GOOGL GOOG META MSFT NVDA TSLA ABT AVGO CAT CCI CRM DUK ENPH FSLR INTC ISRG LLY MANH NEE NOW PLD PWR '
          'PLTR UNH ADBE AI AMD ARM ASML AXP BRK-B COIN COKE CRWD DIS DRUG ENTX FIX HIMS HOOD IREN KALA KO KRRO MA MARA MCD '
          'MLYS MSTR MU NBIS NFLX NKE NVO ONDS ORCL PG PYPL RKLB RR RZLV SBUX SMCI SNDK SPCX STRL TMDX TSM V UBER WVE '
          'QQQ VOO').split()
OTHER = ['^GSPC', '^NDX', '^DJI', '^VIX', '^HSI', 'DX-Y.NYB', 'THB=X', 'GC=F', 'SI=F', 'BTC-USD', 'ETH-USD']
UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36'


def fname(sym):
    return sym.replace('^', '_').replace('=', '_').replace('.', '_') + '.json'


def get(sym):
    q = urllib.parse.quote(sym)
    url = f'https://query2.finance.yahoo.com/v8/finance/chart/{q}?period1=0&period2={int(time.time()) + 86400}&interval=1d&events=split&includePrePost=false'
    for i in range(4):
        try:
            req = urllib.request.Request(url, headers={'User-Agent': UA, 'Accept': 'application/json'})
            with urllib.request.urlopen(req, timeout=30) as r:
                return json.load(r)['chart']['result'][0]
        except Exception as e:
            print(f'  {sym}: try {i + 1} failed: {e}', file=sys.stderr)
            time.sleep(3 + 5 * i)
    return None


def rnd(x):
    if x is None:
        return None
    a = abs(x)
    return round(x, 2 if a >= 100 else 3 if a >= 10 else 4 if a >= 1 else 6)


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else 'data'
    os.makedirs(out, exist_ok=True)
    index, failed = {}, []
    for sym in STOCKS + OTHER:
        r = get(sym)
        if not r or not r.get('timestamp'):
            failed.append(sym)
            continue
        q = r['indicators']['quote'][0]
        gmt = r['meta'].get('gmtoffset', 0)
        rows = {}
        for i, ts in enumerate(r['timestamp']):
            o, h, l, c = (q[k][i] for k in ('open', 'high', 'low', 'close'))
            if None in (o, h, l, c) or c <= 0:
                continue
            day = (ts + gmt) // 86400          # วันที่ตามเวลาตลาด
            rows[day] = [rnd(o), rnd(max(o, h, c)), rnd(min(o, l, c)), rnd(c), int(q['volume'][i] or 0)]
        days = sorted(rows)
        data = {'s': sym, 'n': r['meta'].get('longName') or r['meta'].get('shortName') or sym, 'cur': r['meta'].get('currency'),
                'd': days, 'b': [rows[d] for d in days]}
        with open(os.path.join(out, fname(sym)), 'w') as f:
            json.dump(data, f, separators=(',', ':'))
        index[sym] = {'f': fname(sym), 'first': days[0], 'last': days[-1], 'bars': len(days),
                      'c': rows[days[-1]][3], 'pc': rows[days[-2]][3] if len(days) > 1 else None}
        print(f'{sym}: {len(days)} bars', file=sys.stderr)
        time.sleep(0.5)
    with open(os.path.join(out, 'index.json'), 'w') as f:
        json.dump({'updated': int(time.time()), 'symbols': index, 'failed': failed}, f, separators=(',', ':'))
    print(f'done: {len(index)} ok, failed: {failed}', file=sys.stderr)
    if len(index) < len(STOCKS + OTHER) * 0.8:
        sys.exit('too many failures - not publishing')


if __name__ == '__main__':
    main()
