#!/usr/bin/env python3
"""สร้างไฟล์ waves/<SYM>.json จากผลนับคลื่น NEoWave (รายงานประจำสัปดาห์)
หาวันที่ของแต่ละจุดคลื่นจากข้อมูลราคาจริง (branch data) ด้วยราคา + ช่วงเวลาโดยประมาณ
  python3 tools/make_waves.py <dir ของไฟล์ history> <out dir> <spec.py>
spec: SPECS = {file_stem: dict(date=, summary=, A=[...], B=[...], zones=[...], lines=[...], tfsA=, tfsB=)}
  A / B = รายการจุดคลื่นเรียงตามเวลา: (text, price, 'H'|'L', window)  window = 'YYYY', 'YYYY-MM', 'YYYY:YYYY', 'YYYY-MM-DD' หรือ None
  A = ระดับใหญ่ (สีส้ม, แสดงบน 3M / M)  B = ระดับล่าง (สีฟ้า, แสดงบน W / D)
"""
import json, sys, datetime as dt, runpy

ORANGE, BLUE = '#ffa726', '#4fc3f7'


def day(s):
    return (dt.date.fromisoformat(s) - dt.date(1970, 1, 1)).days


def win(w):
    if not w:
        return None
    if ':' in w:
        a, b = w.split(':')
        return win(a)[0], win(b)[1]
    if len(w) == 4:
        return day(w + '-01-01'), day(w + '-12-31')
    if len(w) == 7:
        y, m = map(int, w.split('-'))
        e = dt.date(y + (m == 12), m % 12 + 1, 1) - dt.timedelta(days=1)
        return day(w + '-01') - 10, day(e.isoformat()) + 10
    d = day(w)
    return d - 4, d + 4


def pivots(bars, th=0.04):
    """zigzag แบบ log บน high/low รายวัน -> [(index, 'H'|'L')]"""
    import math
    D, B = bars['d'], bars['b']
    out, dirn, ext = [], 0, 0
    for j in range(1, len(D)):
        h, l = B[j][1], B[j][2]
        if dirn >= 0 and h >= B[ext][1] and (dirn == 1 or True) and dirn != -1:
            if dirn == 0 and math.log(h / B[0][2]) < th and math.log(B[0][1] / l) < th:
                continue
        if dirn == 0:
            if math.log(h / B[0][2]) >= th: dirn, ext = 1, j; out.append((0, 'L'))
            elif math.log(B[0][1] / l) >= th: dirn, ext = -1, j; out.append((0, 'H'))
            continue
        if dirn == 1:
            if h >= B[ext][1]: ext = j
            elif math.log(B[ext][1] / l) >= th: out.append((ext, 'H')); dirn, ext = -1, j
        else:
            if l <= B[ext][2]: ext = j
            elif math.log(h / B[ext][2]) >= th: out.append((ext, 'L')); dirn, ext = 1, j
    out.append((ext, 'H' if dirn == 1 else 'L'))
    return out


def sig(B, j, hl):
    import math
    k, best = (1, B[j][2]) if hl == 'H' else (2, B[j][1])
    for m in range(j + 1, len(B)):
        if hl == 'H':
            if B[m][1] > B[j][1]: break
            best = min(best, B[m][2])
        else:
            if B[m][2] < B[j][2]: break
            best = max(best, B[m][1])
    return abs(math.log(B[j][k] / best))


def resolve(bars, pts, warn, fixed=None):
    D, B = bars['d'], bars['b']
    piv = pivots(bars)
    W = [win(p[3]) if p[3] else None for p in pts]
    out, prev = [None] * len(pts), -10**6
    fixed = fixed or {}
    for i, (txt, p, hl, w) in enumerate(pts):
        k = 1 if hl == 'H' else 2
        if (txt, p) in fixed:
            out[i] = prev = fixed[(txt, p)]
            continue
        hi = min([W[m][1] for m in range(i + 1, len(pts)) if W[m]], default=10**6)
        lo, hi2 = (W[i] if W[i] else (prev, hi))
        lo = max(lo, prev)
        ok = lambda d: lo <= d <= hi2
        cand = [j for j, t in piv if t == hl and ok(D[j]) and abs(B[j][k] / p - 1) <= 0.008]
        if cand:
            j = max(cand, key=lambda j: sig(B, j, hl))   # จุดกลับตัวที่มีนัยสำคัญที่สุด
        else:
            c2 = [(abs(B[j][k] / p - 1), j) for j in range(len(D)) if ok(D[j])]
            if not c2 or min(c2)[0] > 0.03:
                warn.append(f'{txt} {p}{hl}: ' + (f'closest {B[min(c2)[1]][k]} ({min(c2)[0]:.1%})' if c2 else 'no bars') + ' - skipped')
                continue
            j = min(c2)[1]
        out[i] = D[j]
        prev = D[j]
    return out


def iso(d):
    return (dt.date(1970, 1, 1) + dt.timedelta(days=d)).isoformat()


def build(stem, spec, hist):
    bars = json.load(open(f'{hist}/{stem}.json'))
    warn, labels, fixed = [], [], {}
    for key, color, link, tfs in (('A', ORANGE, 'A', spec.get('tfsA', ['3M', '1M'])),
                                  ('B', BLUE, 'B', spec.get('tfsB', ['1w', '1d']))):
        pts = spec.get(key, [])
        days = resolve(bars, pts, warn, fixed)
        if key == 'A':
            fixed = {(t, p): d for (t, p, h, w), d in zip(pts, days) if d is not None}
        for (txt, p, hl, w), d in zip(pts, days):
            if d is None:
                continue
            L = {'t': iso(d), 'p': p, 'text': txt, 'pos': 'above' if hl == 'H' else 'below', 'link': link, 'color': color, 'tfs': tfs}
            if key == 'A':
                L['size'] = 14
            labels.append(L)
    last = iso(bars['d'][-1])
    zones = [{'p1': lo, 'p2': hi, 'from': last, 'text': t} for lo, hi, t in spec.get('zones', [])]
    lines = [{'p': p, 'text': t, 'color': c} for p, t, c in
             [(x[0], x[1], x[2] if len(x) > 2 else '#ef5350') for x in spec.get('lines', [])]]
    return {'sym': bars['s'], 'updated': spec['date'], 'summary': spec['summary'], 'conf': spec.get('conf', ''),
            'source': spec.get('source', ''), 'labels': labels, 'zones': zones, 'lines': lines}, warn


def main():
    hist, out, specf = sys.argv[1:4]
    S = runpy.run_path(specf)['SPECS']
    for stem, spec in S.items():
        for target in spec.get('files', [stem]):
            data, warn = build(target, spec, hist)
            json.dump(data, open(f'{out}/{target}.json', 'w'), ensure_ascii=False, separators=(',', ':'))
            print(f'{target}: {len(data["labels"])} labels' + (f'  WARN {warn}' if warn else ''))


if __name__ == '__main__':
    main()
