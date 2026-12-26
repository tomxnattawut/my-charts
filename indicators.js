/* indicators.js — คำนวณอินดิเคเตอร์ทั้งหมดของ "กราฟของฉัน"
 * ทุกฟังก์ชันรับแท่งเทียน b = [{time, open, high, low, close, volume}] (time = วินาที เวลาที่แสดงบนกราฟ)
 * แล้วคืนค่า output ที่หน้าเว็บเอาไปวาด:
 *   lines : [{key, name, color, width, style, data:[number|null], colors?:[string]}]
 *   hists : [{key, name, data:[number|null], colors:[string]}]
 *   hlines: [{price, color}]                     (เส้นระดับในหน้าต่างของตัวเอง)
 *   segs  : [{i1,p1,i2,p2,color,dash,width}]      (เส้นตรง ระบุตำแหน่งเป็นลำดับแท่ง)
 *   boxes : [{i1,p1,i2,p2,fill,border,text}]
 *   texts : [{i,p,text,color,bg,pos}]             pos: above / below / ur / dr / right
 *   fills : [{up:[], dn:[], color:[]}]             (ระบายสีระหว่างสองเส้น)
 *   panel : {title, sub, theme, rows:[[label, value, color, bg, detail]]}
 *   signals: [{i, text}]                          (ใช้ยิงแจ้งเตือนเมื่อแท่งปิด)
 *   legend: (i) => [{t, c}]                        (ค่าที่แสดงข้างชื่ออินดิเคเตอร์)
 */
(function () {
  'use strict';
  const N = null;
  const TFS = { '1m': 60, '5m': 300, '15m': 900, '1h': 3600, '4h': 14400, '1d': 86400, '1w': 604800, '1M': 2629800, '3M': 7889400 };
  const TFNAME = { '1m': 'M1', '5m': 'M5', '15m': 'M15', '1h': 'H1', '4h': 'H4', '1d': 'D1', '1w': 'W1', '1M': 'MN', '3M': '3M' };
  const API = { TFS, TZ: 0, types: {} };

  /* ---------------- เครื่องมือพื้นฐาน (เลียนแบบ ta.* ของ Pine) ---------------- */
  const nz = (x, y) => (x == N ? y : x);
  const mn = (a, b) => (a == N || b == N ? N : Math.min(a, b));
  const mx = (a, b) => (a == N || b == N ? N : Math.max(a, b));
  const col = (b, k) => b.map(x => x[k]);
  function sma(a, n) {
    const o = new Array(a.length).fill(N); let s = 0, c = 0;
    for (let i = 0; i < a.length; i++) {
      const v = a[i]; if (v == N) { s = 0; c = 0; continue; }
      s += v; c++; if (c > n) { s -= a[i - n]; c = n; }
      if (c === n) o[i] = s / n;
    }
    return o;
  }
  function emaA(a, n, alpha) {
    alpha = alpha == N ? 2 / (n + 1) : alpha;
    const o = new Array(a.length).fill(N); let prev = N, s = 0, c = 0;
    for (let i = 0; i < a.length; i++) {
      const v = a[i]; if (v == N) continue;
      if (prev == N) { s += v; c++; if (c === n) { prev = s / n; o[i] = prev; } }
      else { prev = alpha * v + (1 - alpha) * prev; o[i] = prev; }
    }
    return o;
  }
  const ema = (a, n) => emaA(a, n);
  const rma = (a, n) => emaA(a, n, 1 / n);
  function rsi(src, n) {
    const up = src.map((v, i) => (i && v != N && src[i - 1] != N ? Math.max(v - src[i - 1], 0) : N));
    const dn = src.map((v, i) => (i && v != N && src[i - 1] != N ? Math.max(src[i - 1] - v, 0) : N));
    const u = rma(up, n), d = rma(dn, n);
    return u.map((x, i) => (x == N || d[i] == N ? N : d[i] === 0 ? 100 : x === 0 ? 0 : 100 - 100 / (1 + x / d[i])));
  }
  function stoch(C, H, L, n) {
    const o = new Array(C.length).fill(N);
    for (let i = n - 1; i < C.length; i++) {
      let hh = -Infinity, ll = Infinity;
      for (let k = i - n + 1; k <= i; k++) { if (H[k] > hh) hh = H[k]; if (L[k] < ll) ll = L[k]; }
      o[i] = hh > ll ? (100 * (C[i] - ll)) / (hh - ll) : N;
    }
    return o;
  }
  const xover = (a, i, l) => i > 0 && a[i] != N && a[i - 1] != N && a[i] > l && a[i - 1] <= l;
  const xunder = (a, i, l) => i > 0 && a[i] != N && a[i - 1] != N && a[i] < l && a[i - 1] >= l;
  const chg = (a, i) => i > 0 && a[i] != N && a[i - 1] != N && a[i] !== a[i - 1];
  // ค่าจาก TF ใหญ่แบบไม่รีเพ้นท์ ([1] + lookahead_on) : แท่งกราฟใช้ค่าของแท่ง TF ใหญ่ที่ "ปิดแล้ว" ก่อนหน้า
  function mapHTF(cb, hb, arr, lag) {
    const o = new Array(cb.length).fill(N); let j = -1;
    for (let k = 0; k < cb.length; k++) {
      while (j + 1 < hb.length && hb[j + 1].time <= cb[k].time) j++;
      const q = j - lag; o[k] = j >= 0 && q >= 0 ? arr[q] : N;
    }
    return o;
  }
  const shift1 = a => a.map((_, i) => (i ? a[i - 1] : N));
  // เรียกค่าจาก TF อื่น: ถ้า TF นั้นใหญ่กว่ากราฟใช้ข้อมูล TF นั้น ไม่งั้นคำนวณบนกราฟ (ค่าแท่งก่อนหน้า)
  function sec(b, ctx, tf, fn) {
    const hb = TFS[tf] > TFS[ctx.tf] ? ctx.htf(tf) : N;
    const src = hb && hb.length ? hb : b;
    const r = fn(src); const out = {};
    for (const k in r) out[k] = hb && hb.length ? mapHTF(b, hb, r[k], 1) : shift1(r[k]);
    out.__htf = !!(hb && hb.length);
    return out;
  }
  function idxOf(b, t) { // แท่งสุดท้ายที่เวลา <= t
    if (t == N) return N; let lo = 0, hi = b.length - 1, r = N;
    while (lo <= hi) { const m = (lo + hi) >> 1; if (b[m].time <= t) { r = m; lo = m + 1; } else hi = m - 1; }
    return r;
  }
  const alpha = (hex, a) => { const v = parseInt(hex.slice(1, 7), 16); return `rgba(${v >> 16},${(v >> 8) & 255},${v & 255},${a})`; };

  /* ---------------- อินดิเคเตอร์มาตรฐาน ---------------- */
  API.types.ema = {
    name: 'EMA', pane: false,
    params: [['len', 'ความยาว', 'int', 14], ['color', 'สี', 'color', '#f7a21b'], ['width', 'ความหนา', 'int', 2]],
    label: p => `EMA ${p.len}`,
    compute(b, p) {
      const d = ema(col(b, 'close'), p.len);
      return { lines: [{ key: 'v', color: p.color, width: p.width, data: d }], legend: i => [{ t: f2(d[i]), c: p.color }] };
    }
  };
  API.types.sma = {
    name: 'SMA', pane: false,
    params: [['len', 'ความยาว', 'int', 50], ['color', 'สี', 'color', '#e91e63'], ['width', 'ความหนา', 'int', 2]],
    label: p => `SMA ${p.len}`,
    compute(b, p) {
      const d = sma(col(b, 'close'), p.len);
      return { lines: [{ key: 'v', color: p.color, width: p.width, data: d }], legend: i => [{ t: f2(d[i]), c: p.color }] };
    }
  };
  API.types.vwap = {
    name: 'VWAP', pane: false,
    params: [['anchor', 'เริ่มนับใหม่ทุก', 'select', 'Session', ['Session', 'Week', 'Month']], ['sess', 'VWAP เริ่มวันใหม่ตาม', 'select', 'อัตโนมัติ', ['อัตโนมัติ', 'UTC 00:00 (07:00 ไทย)', 'นิวยอร์ก 18:00', 'นิวยอร์ก 17:00', 'เวลาไทยที่กำหนด']], ['reset', 'เวลาไทยที่กำหนด (ชั่วโมง)', 'int', 6],
      ['mult', 'Band (SD)', 'float', 1], ['bands', 'แสดง ±SD', 'bool', true], ['color', 'สี', 'color', '#2962ff']],
    label: p => `VWAP ${p.anchor}`,
    compute(b, p, ctx) {
      const v = vwap(b, p, ctx);
      const lines = [{ key: 'v', color: p.color, width: 2, data: v.vw }];
      if (p.bands) lines.push({ key: 'u', color: alpha(p.color, 0.5), width: 1, data: v.up }, { key: 'd', color: alpha(p.color, 0.5), width: 1, data: v.dn });
      return { lines, legend: i => [{ t: f2(v.vw[i]), c: p.color }] };
    }
  };
  // เวลานิวยอร์ก (เลื่อนตามเวลาออมแสง: อาทิตย์ที่ 2 ของ มี.ค. ถึงอาทิตย์แรกของ พ.ย.)
  function nyOff(utc) {
    const y = new Date(utc * 1000).getUTCFullYear(), dow = (m, d) => new Date(Date.UTC(y, m, d)).getUTCDay();
    const st = Date.UTC(y, 2, 8 + ((7 - dow(2, 8)) % 7), 7) / 1000, en = Date.UTC(y, 10, 1 + ((7 - dow(10, 1)) % 7), 6) / 1000;
    return utc >= st && utc < en ? -4 : -5;
  }
  // เลขวันของ session: อัตโนมัติ = คริปโตเริ่ม 00:00 UTC, ตลาดอื่น (MT5 / หุ้น / ทอง) เริ่ม 18:00 นิวยอร์ก
  function sessDay(utc, p, kind) {
    let m = p.sess || 'เวลาไทยที่กำหนด';
    if (m === 'อัตโนมัติ') m = kind === 'crypto' ? 'UTC 00:00 (07:00 ไทย)' : 'นิวยอร์ก 18:00';
    if (m === 'UTC 00:00 (07:00 ไทย)') return Math.floor(utc / 86400);
    if (m === 'นิวยอร์ก 18:00') return Math.floor((utc + nyOff(utc) * 3600 + 6 * 3600) / 86400);
    if (m === 'นิวยอร์ก 17:00') return Math.floor((utc + nyOff(utc) * 3600 + 7 * 3600) / 86400);
    return Math.floor((utc + 7 * 3600 - (p.reset || 0) * 3600) / 86400);
  }
  API.sessDay = sessDay;
  function vwap(b, p, ctx) {
    const n = b.length, vw = new Array(n).fill(N), up = vw.slice(), dn = vw.slice();
    let sV = 0, sPV = 0, sP2V = 0, key = N;
    for (let i = 0; i < n; i++) {
      const utc = b[i].time - API.TZ, day = sessDay(utc, p, ctx && ctx.kind), u = utc;
      const k = p.anchor === 'Week' ? Math.floor((day + 3) / 7) : p.anchor === 'Month' ? (() => { const d = new Date(u * 1000); return d.getUTCFullYear() * 12 + d.getUTCMonth(); })() : day;
      if (k !== key) { key = k; sV = 0; sPV = 0; sP2V = 0; }
      const src = (b[i].high + b[i].low + b[i].close) / 3, vol = b[i].volume > 0 ? b[i].volume : 1;
      sV += vol; sPV += src * vol; sP2V += src * src * vol;
      const m = sPV / sV, sd = Math.sqrt(Math.max(sP2V / sV - m * m, 0));
      vw[i] = m; up[i] = m + p.mult * sd; dn[i] = m - p.mult * sd;
    }
    return { vw, up, dn };
  }
  API.types.rsi = {
    name: 'RSI', pane: true,
    params: [['len', 'ความยาว', 'int', 14], ['ob', 'Overbought', 'float', 70], ['os', 'Oversold', 'float', 30], ['color', 'สี', 'color', '#7e57c2']],
    label: p => `RSI ${p.len}`,
    compute(b, p) {
      const d = rsi(col(b, 'close'), p.len);
      return { lines: [{ key: 'v', color: p.color, width: 2, data: d }], hlines: [{ price: p.ob, color: '#787b86' }, { price: 50, color: '#787b8655' }, { price: p.os, color: '#787b86' }],
        legend: i => [{ t: f2(d[i]), c: p.color }] };
    }
  };
  API.types.sto = {
    name: 'Stoch', pane: true,
    params: [['k', '%K Length', 'int', 14], ['ks', '%K Smoothing', 'int', 3], ['d', '%D Smoothing', 'int', 3], ['ob', 'Overbought', 'float', 80], ['os', 'Oversold', 'float', 20],
      ['kc', 'สี %K', 'color', '#2962ff'], ['dc', 'สี %D', 'color', '#ff6d00']],
    label: p => `Stoch ${p.k} ${p.ks} ${p.d}`,
    compute(b, p) {
      const k = sma(stoch(col(b, 'close'), col(b, 'high'), col(b, 'low'), p.k), p.ks), d = sma(k, p.d);
      return { lines: [{ key: 'k', color: p.kc, width: 2, data: k }, { key: 'd', color: p.dc, width: 2, data: d }],
        hlines: [{ price: p.ob, color: '#787b86' }, { price: 50, color: '#787b8655' }, { price: p.os, color: '#787b86' }],
        legend: i => [{ t: f2(k[i]), c: p.kc }, { t: f2(d[i]), c: p.dc }] };
    }
  };
  API.types.macd = {
    name: 'MACD', pane: true,
    params: [['#', 'Inputs'], ['fast', 'Fast length', 'int', 12], ['slow', 'Slow length', 'int', 26], ['src', 'Source', 'select', 'close', ['close', 'open', 'high', 'low', 'hl2', 'hlc3', 'ohlc4']],
      ['sig', 'Signal smoothing', 'int', 9], ['oscMA', 'Oscillator MA type', 'select', 'EMA', ['EMA', 'SMA']], ['sigMA', 'Signal line MA type', 'select', 'EMA', ['EMA', 'SMA']],
      ['#', 'Histogram'], ['showH', 'แสดง Histogram', 'bool', true],
      ['hc0', 'Color 0 (บวก เพิ่มขึ้น)', 'color', '#26a69a'], ['hc1', 'Color 1 (บวก ลดลง)', 'color', '#b2dfdb'],
      ['hc2', 'Color 2 (ลบ ขึ้น)', 'color', '#ffcdd2'], ['hc3', 'Color 3 (ลบ ลงต่อ)', 'color', '#ff5252'],
      ['#', 'MACD'], ['showM', 'แสดงเส้น MACD', 'bool', true], ['mc', 'สี MACD', 'color', '#2962ff'], ['mw', 'ความหนา MACD', 'int', 2],
      ['#', 'Signal line'], ['showS', 'แสดงเส้น Signal', 'bool', true], ['sc', 'สี Signal', 'color', '#ff6d00'], ['sw', 'ความหนา Signal', 'int', 2],
      ['#', 'Zero'], ['showZ', 'แสดงเส้น Zero', 'bool', true], ['zc', 'สี Zero', 'color', '#787b86'], ['zv', 'ระดับ', 'float', 0]],
    label: p => `MACD ${p.fast} ${p.slow} ${p.src} ${p.sig}`,
    compute(b, p) {
      const S = b.map(x => p.src === 'hl2' ? (x.high + x.low) / 2 : p.src === 'hlc3' ? (x.high + x.low + x.close) / 3 : p.src === 'ohlc4' ? (x.open + x.high + x.low + x.close) / 4 : x[p.src] ?? x.close);
      const m = macd(S, p.fast, p.slow, p.sig, p.oscMA, p.sigMA);
      const hc = m.h.map((v, i) => { if (v == N) return N; const pv = i ? m.h[i - 1] : N;
        return v >= 0 ? (pv != N && v < pv ? p.hc1 : p.hc0) : (pv != N && v > pv ? p.hc2 : p.hc3); });
      const out = { hists: [], lines: [], hlines: [] }, lg = [];
      if (p.showH) { out.hists.push({ key: 'h', data: m.h, colors: hc }); lg.push(i => ({ t: f2(m.h[i]), c: hc[i] || '#787b86' })); }
      if (p.showM) { out.lines.push({ key: 'm', color: p.mc, width: p.mw, data: m.m }); lg.push(i => ({ t: f2(m.m[i]), c: p.mc })); }
      if (p.showS) { out.lines.push({ key: 's', color: p.sc, width: p.sw, data: m.s }); lg.push(i => ({ t: f2(m.s[i]), c: p.sc })); }
      if (p.showZ) out.hlines.push({ price: p.zv, color: p.zc });
      if (!out.hists.length && !out.lines.length) out.lines.push({ key: 'z', color: '#00000000', width: 1, data: m.m }); // กันหน้าต่างหาย
      out.legend = i => lg.map(f => f(i));
      return out;
    }
  };
  function macd(C, f, s, g, ot, st) {
    const MA = t => (t === 'SMA' ? sma : ema);
    const a = MA(ot)(C, f), b = MA(ot)(C, s), m = a.map((x, i) => (x == N || b[i] == N ? N : x - b[i]));
    const sg = MA(st)(m, g); return { m, s: sg, h: m.map((x, i) => (x == N || sg[i] == N ? N : x - sg[i])) };
  }
  const f2 = v => (v == N || isNaN(v) ? '–' : Math.abs(v) >= 1000 ? v.toFixed(2) : Math.abs(v) >= 1 ? v.toFixed(2) : v.toPrecision(4));

  /* ================================================================
   * MTF Pullback VWAP + TDI MACD PA V4.2 (Non-Repaint) — แปลงจาก Pine ของผู้ใช้
   * ================================================================ */
  // Dow Structure (STO Swing) — f_dow()
  function dowStruct(b, p) {
    const n = b.length, H = col(b, 'high'), L = col(b, 'low'), C = col(b, 'close'), T = col(b, 'time');
    const sk = sma(stoch(C, H, L, p.dowK), p.dowKs), sd = sma(sk, p.dowDs), sz = p.dowZoneBy === '%D' ? sd : sk;
    let obS = N, osS = N, lastP = 0, ph = N, phb = N, pht = N, pl = N, plb = N, plt = N, prvH = N, prvHt = N, prvL = N, prvLt = N;
    let hT = 0, lT = 0, tr = 0, hCnt = 0, lCnt = 0, hBrk = false, lBrk = false, prH = N, prHt = N, prL = N, prLt = N;
    let upCnt = 0, upLv = N, upT = N, dnCnt = 0, dnLv = N, dnT = N;
    const K = ['tr', 'ph', 'pht', 'pl', 'plt', 'hT', 'lT', 'hC', 'lC', 'uC', 'uL', 'uT', 'dC', 'dL', 'dT', 'keyH', 'keyL', 'prvH', 'prvHt', 'prvL', 'prvLt'];
    const o = {}; K.forEach(k => (o[k] = new Array(n)));
    for (let i = 0; i < n; i++) {
      if (xover(sz, i, p.dowOB)) obS = i;
      if (xunder(sz, i, p.dowOS)) osS = i;
      if (xunder(sz, i, p.dowOB)) { // STO หลุด OVB -> Swing High
        const fb = lastP === -1 ? plb + 1 : lastP === 1 ? phb + 1 : obS == N ? i : obS;
        let v = H[i], bb = i, tt = T[i]; const m = Math.min(i - fb, 4990);
        for (let k = 1; k <= m; k++) if (H[i - k] > v) { v = H[i - k]; bb = i - k; tt = T[i - k]; }
        if (lastP === 1) { if (ph != N && v > ph) { ph = v; phb = bb; pht = tt; hT = prvH == N ? 1 : ph > prvH ? 2 : -2; hBrk = false; } }
        else { prvH = ph; prvHt = pht; ph = v; phb = bb; pht = tt; hT = prvH == N ? 1 : ph > prvH ? 2 : -2; hBrk = false; hCnt++; lastP = 1; }
      }
      if (xover(sz, i, p.dowOS)) { // STO หลุด OVS -> Swing Low
        const fb = lastP === 1 ? phb + 1 : lastP === -1 ? plb + 1 : osS == N ? i : osS;
        let v = L[i], bb = i, tt = T[i]; const m = Math.min(i - fb, 4990);
        for (let k = 1; k <= m; k++) if (L[i - k] < v) { v = L[i - k]; bb = i - k; tt = T[i - k]; }
        if (lastP === -1) { if (pl != N && v < pl) { pl = v; plb = bb; plt = tt; lT = prvL == N ? 1 : pl > prvL ? 2 : -2; lBrk = false; } }
        else { prvL = pl; prvLt = plt; pl = v; plb = bb; plt = tt; lT = prvL == N ? 1 : pl > prvL ? 2 : -2; lBrk = false; lCnt++; lastP = -1; }
      }
      // ราคาปิดทะลุสวิง -> BOS / CHoCH
      let up = false, uLv = N, uT = N;
      if (tr === 1) { if (ph != N && !hBrk && C[i] > ph) { up = true; uLv = ph; uT = pht; } }
      else {
        let lv0 = N, t0 = N;
        if (tr === -1) {
          if (lT === 2 && !hBrk && ph != N) { lv0 = ph; t0 = pht; }
          if (prH != N && (lv0 == N || prH < lv0)) { lv0 = prH; t0 = prHt; }
        } else if (!hBrk) { lv0 = ph; t0 = pht; }
        if (lv0 != N && C[i] > lv0) { up = true; uLv = lv0; uT = t0; }
      }
      if (up) { tr = 1; hBrk = ph != N && C[i] > ph; prL = pl; prLt = plt; upCnt++; upLv = uLv; upT = uT; }
      let dn = false, dLv = N, dT = N;
      if (tr === -1) { if (pl != N && !lBrk && C[i] < pl) { dn = true; dLv = pl; dT = plt; } }
      else if (!up) {
        let lv1 = N, t1 = N;
        if (tr === 1) {
          if (hT === -2 && !lBrk && pl != N) { lv1 = pl; t1 = plt; }
          if (prL != N && (lv1 == N || prL > lv1)) { lv1 = prL; t1 = prLt; }
        } else if (!lBrk) { lv1 = pl; t1 = plt; }
        if (lv1 != N && C[i] < lv1) { dn = true; dLv = lv1; dT = t1; }
      }
      if (dn) { tr = -1; lBrk = pl != N && C[i] < pl; prH = ph; prHt = pht; dnCnt++; dnLv = dLv; dnT = dT; }
      const keyH = tr === -1 && lT === 2 && !hBrk ? mn(ph, nz(prH, ph)) : nz(prH, ph);
      const keyL = tr === 1 && hT === -2 && !lBrk ? mx(pl, nz(prL, pl)) : nz(prL, pl);
      const vals = [tr, ph, pht, pl, plt, hT, lT, hCnt, lCnt, upCnt, upLv, upT, dnCnt, dnLv, dnT, keyH, keyL, prvH, prvHt, prvL, prvLt];
      K.forEach((k, j) => (o[k][i] = vals[j]));
    }
    return o;
  }
  function h1State(st, z, zP, k, kP, d, dP, p) {
    let r = st;
    if (z != N && zP != N) {
      const upX = z > p.h1OS && zP <= p.h1OS, dnX = z < p.h1OB && zP >= p.h1OB;
      const kdOk = k != N && kP != N && d != N && dP != N, kdUp = kdOk && k > d && kP <= dP, kdDn = kdOk && k < d && kP >= dP;
      const inMid = z > p.h1OS && z < p.h1OB, reOB = z > p.h1OB && zP <= p.h1OB, reOS = z < p.h1OS && zP >= p.h1OS;
      const useKD = p.h1Mode === 'Zone + K/D กลางโซน';
      if (upX) r = 1; else if (dnX) r = -1;
      else if (reOB && r === -1) r = 1; else if (reOS && r === 1) r = -1;
      else if (useKD && inMid && kdUp) r = 1; else if (useKD && inMid && kdDn) r = -1;
    }
    return r;
  }
  const hiTxt = t => (t === 2 ? 'HH' : t === -2 ? 'LH' : 'H');
  const loTxt = t => (t === 2 ? 'HL' : t === -2 ? 'LL' : 'L');
  const PAL = {
    Minimal: { bg: '#0D1117E6', head: '#161B22', headTx: '#E6EDF3', sec: '#57606A', lab: '#8B949E', dim: '#6E7681', up: '#3FB950', dn: '#F85149', neu: '#6E7681', warn: '#D29922', upBg: '#3FB9501F', dnBg: '#F851491F', border: '#30363D66' },
    Space: { bg: '#070720F2', head: '#1B1450', headTx: '#C4B5FD', sec: '#7B6FD6', lab: '#A5B4FC', dim: '#5C5F8A', up: '#00F5D4', dn: '#FF4D8D', neu: '#7C83A8', warn: '#FFD166', upBg: '#00F5D42E', dnBg: '#FF4D8D2E', border: '#3B2F7AB3' }
  };

  API.types.mtfpb = {
    name: 'MTF Pullback VWAP + TDI MACD PA V4.2', short: 'MTF Pullback V4.2', pane: false, heavy: true,
    needs: p => [p.emaTF, '1h', p.dowTF],
    params: [
      ['#', 'H1 TDI'],
      ['tdiRsi', 'RSI Period', 'int', 14], ['tdiFast', 'RSI Price Line (Fast)', 'int', 1], ['tdiSlow', 'Trade Signal Line (Slow)', 'int', 9],
      ['useTdiFilter', 'Use TDI Crossover Filter', 'bool', false],
      ['#', 'H1 Stochastic Filter'],
      ['h1K', '%K Length', 'int', 9], ['h1Ks', '%K Smoothing', 'int', 3], ['h1Ds', '%D Smoothing', 'int', 3],
      ['useH1StochFilter', 'Use H1 Stochastic Filter', 'bool', false],
      ['h1OB', 'H1 Overbought', 'float', 80], ['h1OS', 'H1 Oversold', 'float', 20],
      ['h1ZoneBy', 'เส้นที่ใช้เช็คการตัดโซน', 'select', '%K', ['%K', '%D']],
      ['h1Mode', 'โหมดตัดสินเทรนด์', 'select', 'Zone + K/D กลางโซน', ['Zone + K/D กลางโซน', 'Zone อย่างเดียว']],
      ['h1Realtime', 'Realtime (ไม่รอ H1 ปิดแท่ง)', 'bool', true],
      ['#', 'EMA (TF ใหญ่)'],
      ['emaTF', 'EMA Timeframe', 'select', '15m', ['5m', '15m', '1h', '4h']], ['emaFast', 'EMA Fast', 'int', 14], ['emaSlow', 'EMA Slow', 'int', 60],
      ['useEmaFilter', 'Use EMA Fast > EMA Slow Filter', 'bool', true],
      ['#', 'VWAP Bias & Bands'],
      ['useVwapBias', 'Use VWAP Bias Filter', 'bool', false],
      ['vwAnchor', 'VWAP เริ่มนับใหม่ทุก', 'select', 'Session', ['Session', 'Week', 'Month']],
      ['sess', 'VWAP เริ่มวันใหม่ตาม', 'select', 'อัตโนมัติ', ['อัตโนมัติ', 'UTC 00:00 (07:00 ไทย)', 'นิวยอร์ก 18:00', 'นิวยอร์ก 17:00', 'เวลาไทยที่กำหนด']],
      ['vwReset', 'เวลาไทยที่กำหนด (ชั่วโมง)', 'int', 6],
      ['bandMult', 'Band (SD)', 'float', 1],
      ['priceVsEma', 'ราคาต้องอยู่เหนือ/ใต้ EMA', 'select', 'ทั้งสองเส้น', ['EMA Fast', 'EMA Slow', 'ทั้งสองเส้น']],
      ['cancelDeep', 'ยกเลิก Bias เมื่อปิดทะลุ band ฝั่งตรงข้าม', 'bool', true],
      ['#', 'Pullback Zone'],
      ['zoneSource', 'โซน Pullback', 'select', 'M15 ระหว่าง EMA14-60', ['VWAP / ±SD', 'M15 EMA14', 'M15 EMA60', 'M15 EMA14 หรือ EMA60', 'M15 ระหว่าง EMA14-60', 'อันไหนก็ได้']],
      ['useShallow', 'VWAP: ย่อตื้น แตะ band ฝั่งเทรนด์', 'bool', true], ['useMid', 'VWAP: แตะเส้น VWAP', 'bool', true],
      ['useDeep', 'VWAP: ย่อลึก แตะ band ฝั่งตรงข้าม', 'bool', true],
      ['vwTol', 'VWAP Touch Tolerance %', 'float', 0.12], ['pbTol', 'EMA Touch Tolerance %', 'float', 0.05],
      ['#', 'M5 Stochastic'],
      ['stK', 'Length', 'int', 9], ['stKs', 'K Smooth', 'int', 3], ['stDs', 'D Smooth', 'int', 3],
      ['stOS', 'Oversold Threshold', 'float', 20], ['stOB', 'Overbought Threshold', 'float', 80], ['stValid', 'Stoch Valid M5 Bars', 'int', 2],
      ['#', 'M5 MACD'],
      ['mFast', 'Fast', 'int', 12], ['mSlow', 'Slow', 'int', 26], ['mSig', 'Signal', 'int', 9],
      ['#', 'M5 Price Action'],
      ['useEngulf', 'Use Engulfing', 'bool', true], ['useStar', 'Use Morning / Evening Star', 'bool', true], ['starRatio', 'Small Body Ratio', 'float', 0.35],
      ['maxWait', 'Maximum M5 Waiting Bars', 'int', 48],
      ['#', 'Dow Structure (STO Swing)'],
      ['useDowFilter', 'Use Dow Structure Filter', 'bool', false],
      ['dowTF', 'Filter TF #1 (TF ใหญ่)', 'select', '1h', ['15m', '1h', '4h']],
      ['useDowTF2', 'ใช้ Filter TF #2 ร่วมด้วย (TF กราฟ)', 'bool', true],
      ['dowK', 'STO %K Length', 'int', 9], ['dowKs', 'STO %K Smoothing', 'int', 3], ['dowDs', 'STO %D Smoothing', 'int', 3],
      ['dowOB', 'STO Overbought', 'float', 80], ['dowOS', 'STO Oversold', 'float', 20],
      ['dowZoneBy', 'เส้นที่ใช้เช็คโซน', 'select', '%K', ['%K', '%D']],
      ['showDowPiv', 'Show HH / HL / LH / LL', 'bool', true], ['showDowZZ', 'Show Swing Lines', 'bool', true],
      ['showDowBOS', 'Show BOS / CHoCH', 'bool', false], ['showDowMark', 'มาร์ค 2 High / 2 Low ของ TF #2', 'bool', true],
      ['#', 'Fibonacci (จากสวิง Dow)'],
      ['showFib', 'แสดงฟิโบ', 'bool', true], ['fibTrendOnly', 'วาดฟิโบเฉพาะฝั่งตามเทรนด์', 'bool', true],
      ['fibTrendBy', 'เทรนด์ที่ใช้ตัดสิน', 'select', 'Filter #1 + #2', ['Filter #1 + #2', 'Filter #1', 'Display TF']],
      ['fibE1', 'Entry 1', 'float', 0.382], ['fibE2', 'Entry 2', 'float', 0.5], ['fibE3', 'Entry 3', 'float', 0.618],
      ['fibSL', 'SL level', 'float', 1], ['fibTP', 'TP level', 'float', 0], ['fibExt', 'ยื่นเส้นไปทางขวา (แท่ง)', 'int', 15],
      ['#', 'Display'],
      ['showVWAP', 'Show VWAP (สีตาม Bias)', 'bool', true], ['showBands', 'Show ±SD (เฉพาะตอนมี Bias)', 'bool', true],
      ['showEMA', 'Show EMA Fast / Slow', 'bool', true], ['showH1EMA', 'Show H1 EMA60', 'bool', true],
      ['showLabels', 'Show Signal Labels', 'bool', true], ['showState', 'Show Setup State Icons (Zone/MACD)', 'bool', true],
      ['showDash', 'Show Dashboard', 'bool', true], ['dashTheme', 'Dashboard Theme', 'select', 'Space', ['Minimal', 'Space']],
      ['#', 'แจ้งเตือน (ตอนเปิดหน้าเว็บ)'],
      ['alZone', 'L-ZONE / S-ZONE (เฉพาะ M5)', 'bool', true], ['alMacd', 'B / S (MACD อ่อนแรง, เฉพาะ M5)', 'bool', false], ['alEntry', 'BUY / SELL', 'bool', true]
    ],
    hidden: {},
    label: () => 'MTF Pullback V4.2',
    compute: mtfPullback
  };

  function mtfPullback(b, p, ctx) {
    p = Object.assign({}, API.types.mtfpb.hidden, p);
    const n = b.length, O = col(b, 'open'), H = col(b, 'high'), L = col(b, 'low'), C = col(b, 'close'), T = col(b, 'time');
    const out = { lines: [], segs: [], boxes: [], texts: [], fills: [], signals: [] };
    if (n < 30) return out;
    const tfS = TFS[ctx.tf], fmt = ctx.fmt;

    // 1. HTF DATA (Non-Repaint)
    const m15 = sec(b, ctx, p.emaTF, x => { const c = col(x, 'close'); return { a: ema(c, p.emaFast), b: ema(c, p.emaSlow) }; });
    const h1E = sec(b, ctx, '1h', x => ({ e: ema(col(x, 'close'), 60) }));
    const tdi = sec(b, ctx, '1h', x => { const r = rsi(col(x, 'close'), p.tdiRsi); return { f: sma(r, p.tdiFast), s: sma(r, p.tdiSlow) }; });
    const h1c = sec(b, ctx, '1h', x => {
      const k = sma(stoch(col(x, 'close'), col(x, 'high'), col(x, 'low'), p.h1K), p.h1Ks), d = sma(k, p.h1Ds), z = p.h1ZoneBy === '%K' ? k : d;
      const st = new Array(x.length); let s = 0;
      for (let j = 0; j < x.length; j++) { s = h1State(s, z[j], j ? z[j - 1] : N, k[j], j ? k[j - 1] : N, d[j], j ? d[j - 1] : N, p); st[j] = s; }
      return { st };
    });
    // H1 Stoch แบบ Realtime: สร้างแท่ง H1 เองจากแท่งกราฟ
    const rtSt = new Array(n).fill(0);
    {
      let hs = [], ls = [], raws = [], ks = [], curH = N, curL = N, st = 0, zp = N, kp = N, dp = N, lRaw = N, lK = N, lD = N, lZ = N, lSt = 0;
      const trim = (a, m) => { while (a.length > Math.max(m, 0)) a.shift(); };
      for (let i = 0; i < n; i++) {
        const hr = Math.floor((T[i] - API.TZ) / 3600), newH = i > 0 && hr !== Math.floor((T[i - 1] - API.TZ) / 3600);
        if (newH && curH != N) {
          hs.push(curH); ls.push(curL); trim(hs, p.h1K - 1); trim(ls, p.h1K - 1);
          if (lRaw != N) { raws.push(lRaw); trim(raws, p.h1Ks - 1); }
          if (lK != N) { ks.push(lK); trim(ks, p.h1Ds - 1); }
          st = lSt; zp = lZ; kp = lK; dp = lD; curH = H[i]; curL = L[i];
        } else { curH = curH == N ? H[i] : Math.max(curH, H[i]); curL = curL == N ? L[i] : Math.min(curL, L[i]); }
        let raw = N, k = N, d = N;
        if (hs.length >= p.h1K - 1) {
          const hh = hs.length ? Math.max(curH, ...hs) : curH, ll = ls.length ? Math.min(curL, ...ls) : curL;
          raw = hh > ll ? (100 * (C[i] - ll)) / (hh - ll) : nz(lRaw, 50);
          if (raws.length >= p.h1Ks - 1) {
            k = (raw + raws.reduce((a, c) => a + c, 0)) / p.h1Ks;
            if (ks.length >= p.h1Ds - 1) d = (k + ks.reduce((a, c) => a + c, 0)) / p.h1Ds;
          }
        }
        const z = p.h1ZoneBy === '%K' ? k : d, now = h1State(st, z, zp, k, kp, d, dp, p);
        lRaw = raw; lK = k; lD = d; lZ = z; lSt = now; rtSt[i] = now;
      }
    }
    const h1RT = p.h1Realtime && tfS < 3600;
    const h1St = h1RT ? rtSt : h1c.st;

    // 2. VWAP BIAS
    const vw = vwap(b, { anchor: p.vwAnchor, sess: p.sess, reset: p.vwReset, mult: p.bandMult }, ctx);
    const bias = new Array(n).fill(0); let vb = 0;
    for (let i = 0; i < n; i++) {
      const ea = m15.a[i], eb = m15.b[i], c = C[i];
      const above = p.priceVsEma === 'EMA Fast' ? ea != N && c > ea : p.priceVsEma === 'EMA Slow' ? eb != N && c > eb : ea != N && eb != N && c > ea && c > eb;
      const below = p.priceVsEma === 'EMA Fast' ? ea != N && c < ea : p.priceVsEma === 'EMA Slow' ? eb != N && c < eb : ea != N && eb != N && c < ea && c < eb;
      if (above && c > vw.vw[i]) vb = 1; else if (below && c < vw.vw[i]) vb = -1;
      else if (p.cancelDeep && vb === 1 && c < vw.dn[i]) vb = 0; else if (p.cancelDeep && vb === -1 && c > vw.up[i]) vb = 0;
      bias[i] = vb;
    }

    // 2.5 DOW STRUCTURE
    const c = dowStruct(b, p);
    const dowOnChart = TFS[p.dowTF] <= tfS;
    const x = dowOnChart ? c : sec(b, ctx, p.dowTF, hb => dowStruct(hb, p));
    const dowTrend = x.tr, dow2Trend = c.tr;

    // 3-5. M5 STOCH / MACD / ZONES / PA
    const m5K = sma(stoch(C, H, L, p.stK), p.stKs);
    const mh = macd(C, p.mFast, p.mSlow, p.mSig).h;
    const touch = (i, lvl, tol) => lvl != N && H[i] >= lvl * (1 - tol / 100) && L[i] <= lvl * (1 + tol / 100);
    const isM5 = ctx.tf === '5m';
    let lastOS = N, lastOB = N, lS = 0, sS = 0, lSB = N, sSB = N;
    const longZ = new Array(n).fill(false), shortZ = longZ.slice(), mwL = longZ.slice(), mwS = longZ.slice(), lEnt = longZ.slice(), sEnt = longZ.slice();
    for (let i = 0; i < n; i++) {
      const tdiL = !p.useTdiFilter || (tdi.f[i] != N && tdi.s[i] != N && tdi.f[i] > tdi.s[i]);
      const tdiS = !p.useTdiFilter || (tdi.f[i] != N && tdi.s[i] != N && tdi.f[i] < tdi.s[i]);
      const stL = !p.useH1StochFilter || h1St[i] === 1, stS = !p.useH1StochFilter || h1St[i] === -1;
      const emL = !p.useEmaFilter || (m15.a[i] != N && m15.b[i] != N && m15.a[i] > m15.b[i]);
      const emS = !p.useEmaFilter || (m15.a[i] != N && m15.b[i] != N && m15.a[i] < m15.b[i]);
      const vwL = !p.useVwapBias || bias[i] === 1, vwS = !p.useVwapBias || bias[i] === -1;
      const dwL = !p.useDowFilter || (dowTrend[i] === 1 && (!p.useDowTF2 || dow2Trend[i] === 1));
      const dwS = !p.useDowFilter || (dowTrend[i] === -1 && (!p.useDowTF2 || dow2Trend[i] === -1));
      const longT = tdiL && stL && emL && vwL && dwL, shortT = tdiS && stS && emS && vwS && dwS;
      if (m5K[i] != N && m5K[i] <= p.stOS) lastOS = i;
      if (m5K[i] != N && m5K[i] >= p.stOB) lastOB = i;
      const os = lastOS != N && i - lastOS <= p.stValid, ob = lastOB != N && i - lastOB <= p.stValid;
      const wkL = mh[i] != N && i && mh[i - 1] != N && mh[i] < 0 && mh[i] > mh[i - 1];
      const wkS = mh[i] != N && i && mh[i - 1] != N && mh[i] > 0 && mh[i] < mh[i - 1];
      const tVW = touch(i, vw.vw[i], p.vwTol), tUp = touch(i, vw.up[i], p.vwTol), tDn = touch(i, vw.dn[i], p.vwTol);
      const zL = (p.useShallow && tUp) || (p.useMid && tVW) || (p.useDeep && tDn);
      const zS = (p.useShallow && tDn) || (p.useMid && tVW) || (p.useDeep && tUp);
      const eA = m15.a[i], eB = m15.b[i], t14 = touch(i, eA, p.pbTol), t60 = touch(i, eB, p.pbTol);
      const btw = eA != N && eB != N && H[i] >= Math.min(eA, eB) * (1 - p.pbTol / 100) && L[i] <= Math.max(eA, eB) * (1 + p.pbTol / 100);
      const zs = p.zoneSource, tE = zs === 'M15 ระหว่าง EMA14-60' ? btw : zs === 'M15 EMA14' ? t14 : zs === 'M15 EMA60' ? t60 : t14 || t60;
      const pbL = zs === 'VWAP / ±SD' ? zL : zs === 'อันไหนก็ได้' ? zL || tE : tE;
      const pbS = zs === 'VWAP / ±SD' ? zS : zs === 'อันไหนก็ได้' ? zS || tE : tE;
      let bPA = false, sPA = false;
      if (i >= 2) {
        const bE = C[i] > O[i] && C[i - 1] < O[i - 1] && O[i] <= C[i - 1] && C[i] >= O[i - 1];
        const sE = C[i] < O[i] && C[i - 1] > O[i - 1] && O[i] >= C[i - 1] && C[i] <= O[i - 1];
        const rg = H[i - 1] - L[i - 1], bd = Math.abs(C[i - 1] - O[i - 1]);
        const ms = C[i - 2] < O[i - 2] && rg > 0 && bd <= rg * p.starRatio && C[i] > O[i] && C[i] > (O[i - 2] + C[i - 2]) / 2;
        const es = C[i - 2] > O[i - 2] && rg > 0 && bd <= rg * p.starRatio && C[i] < O[i] && C[i] < (O[i - 2] + C[i - 2]) / 2;
        bPA = (p.useEngulf && bE) || (p.useStar && ms); sPA = (p.useEngulf && sE) || (p.useStar && es);
      }
      const lz = longT && pbL && os, sz = shortT && pbS && ob;
      longZ[i] = lz; shortZ[i] = sz; mwL[i] = lz && wkL; mwS[i] = sz && wkS;
      if (!longT) { lS = 0; lSB = N; }
      if (lS === 0 && lz) { lS = 1; lSB = i; }
      if (lS === 1 && wkL) { lS = 2; lSB = i; }
      if (!shortT) { sS = 0; sSB = N; }
      if (sS === 0 && sz) { sS = 1; sSB = i; }
      if (sS === 1 && wkS) { sS = 2; sSB = i; }
      const conf = i < n - 1;
      const le = isM5 && conf && lS === 2 && bPA && longT, se = isM5 && conf && sS === 2 && sPA && shortT;
      lEnt[i] = le; sEnt[i] = se;
      if (le) { lS = 0; lSB = N; }
      if (se) { sS = 0; sSB = N; }
      if (lS > 0 && lSB != N && i - lSB > p.maxWait) { lS = 0; lSB = N; }
      if (sS > 0 && sSB != N && i - sSB > p.maxWait) { sS = 0; sSB = N; }
    }

    // PLOTS
    if (p.showEMA) out.lines.push({ key: 'ef', name: 'EMA Fast (HTF)', color: '#ffeb3b', width: 1, step: 1, data: m15.a },
      { key: 'es', name: 'EMA Slow (HTF)', color: '#2196f3', width: 1, step: 1, data: m15.b });
    if (p.showH1EMA) out.lines.push({ key: 'e1h', name: 'H1 EMA60', color: '#9c27b0', width: 1, step: 1, data: h1E.e });
    if (p.showVWAP) out.lines.push({ key: 'vw', name: 'VWAP', width: 2, color: '#808080', data: vw.vw, colors: bias.map(v => (v === 1 ? '#00e676' : v === -1 ? '#ff5252' : '#808080')) });
    if (p.showBands) {
      const bc = bias.map(v => (v === 1 ? 'rgba(0,230,118,.6)' : 'rgba(255,82,82,.6)'));
      out.lines.push({ key: 'up', width: 1, color: '#808080', data: vw.up.map((v, i) => (bias[i] ? v : N)), colors: bc },
        { key: 'dn', width: 1, color: '#808080', data: vw.dn.map((v, i) => (bias[i] ? v : N)), colors: bc });
      out.fills.push({ up: vw.up, dn: vw.dn, color: bias.map(v => (v === 1 ? 'rgba(0,230,118,.08)' : v === -1 ? 'rgba(255,82,82,.08)' : N)) });
    }
    for (let i = 0; i < n; i++) {
      const conf = i < n - 1;
      const lzS = conf && longZ[i] && !(i && longZ[i - 1]), szS = conf && shortZ[i] && !(i && shortZ[i - 1]);
      const lmS = conf && mwL[i] && !(i && mwL[i - 1]), smS = conf && mwS[i] && !(i && mwS[i - 1]);
      if (isM5 && p.alZone && lzS) out.signals.push({ i, text: 'เข้า L-ZONE (โซน Buy) — MTF Pullback' });
      if (isM5 && p.alZone && szS) out.signals.push({ i, text: 'เข้า S-ZONE (โซน Sell) — MTF Pullback' });
      if (isM5 && p.alMacd && lmS) out.signals.push({ i, text: 'B: MACD อ่อนแรง รอ PA Buy — MTF Pullback' });
      if (isM5 && p.alMacd && smS) out.signals.push({ i, text: 'S: MACD อ่อนแรง รอ PA Sell — MTF Pullback' });
      if (p.showState && conf && longZ[i] && !(i && longZ[i - 1])) out.texts.push({ i, p: L[i], text: 'L-ZONE', color: '#26a69a', pos: 'below', sm: 1 });
      if (p.showState && conf && shortZ[i] && !(i && shortZ[i - 1])) out.texts.push({ i, p: H[i], text: 'S-ZONE', color: '#ce93d8', pos: 'above', sm: 1 });
      if (p.showState && conf && mwL[i] && !(i && mwL[i - 1])) out.texts.push({ i, p: L[i], text: 'B', color: '#000', bg: '#00e676', pos: 'below', sm: 1 });
      if (p.showState && conf && mwS[i] && !(i && mwS[i - 1])) out.texts.push({ i, p: H[i], text: 'S', color: '#000', bg: '#ff9800', pos: 'above', sm: 1 });
      if (lEnt[i]) { if (p.showLabels) out.texts.push({ i, p: L[i], text: 'BUY', color: '#fff', bg: '#4caf50', pos: 'below' }); if (p.alEntry) out.signals.push({ i, text: 'BUY (MTF Pullback)' }); }
      if (sEnt[i]) { if (p.showLabels) out.texts.push({ i, p: H[i], text: 'SELL', color: '#fff', bg: '#f44336', pos: 'above' }); if (p.alEntry) out.signals.push({ i, text: 'SELL (MTF Pullback)' }); }
    }

    // DOW STRUCTURE DRAWING (TF กราฟ)
    let zz = N, lbl = N;
    const ix = t => idxOf(b, t);
    for (let i = 1; i < n; i++) {
      const newHi = c.hC[i] !== nz(c.hC[i - 1], 0) && c.ph[i] != N;
      const updHi = !newHi && c.hC[i] > 0 && (c.ph[i] !== c.ph[i - 1] || c.pht[i] !== c.pht[i - 1]);
      const newLo = c.lC[i] !== nz(c.lC[i - 1], 0) && c.pl[i] != N;
      const updLo = !newLo && c.lC[i] > 0 && (c.pl[i] !== c.pl[i - 1] || c.plt[i] !== c.plt[i - 1]);
      const brkHi = c.uC[i] !== nz(c.uC[i - 1], 0) && c.uL[i] != N, brkLo = c.dC[i] !== nz(c.dC[i - 1], 0) && c.dL[i] != N;
      if (newHi) {
        if (p.showDowZZ && c.pl[i] != N) { zz = { i1: ix(c.plt[i]), p1: c.pl[i], i2: ix(c.pht[i]), p2: c.ph[i], color: 'rgba(192,192,192,.7)', dash: 1 }; out.segs.push(zz); }
        if (p.showDowPiv) { lbl = { i: ix(c.pht[i]), p: c.ph[i], text: hiTxt(c.hT[i]), color: '#f44336', pos: 'above' }; out.texts.push(lbl); }
      }
      if (updHi) {
        if (p.showDowZZ && zz) { zz.i2 = ix(c.pht[i]); zz.p2 = c.ph[i]; }
        if (p.showDowPiv && lbl) { lbl.i = ix(c.pht[i]); lbl.p = c.ph[i]; lbl.text = hiTxt(c.hT[i]); }
      }
      if (newLo) {
        if (p.showDowZZ && c.ph[i] != N) { zz = { i1: ix(c.pht[i]), p1: c.ph[i], i2: ix(c.plt[i]), p2: c.pl[i], color: 'rgba(192,192,192,.7)', dash: 1 }; out.segs.push(zz); }
        if (p.showDowPiv) { lbl = { i: ix(c.plt[i]), p: c.pl[i], text: loTxt(c.lT[i]), color: '#4caf50', pos: 'below' }; out.texts.push(lbl); }
      }
      if (updLo) {
        if (p.showDowZZ && zz) { zz.i2 = ix(c.plt[i]); zz.p2 = c.pl[i]; }
        if (p.showDowPiv && lbl) { lbl.i = ix(c.plt[i]); lbl.p = c.pl[i]; lbl.text = loTxt(c.lT[i]); }
      }
      if (p.showDowBOS && brkHi) {
        out.segs.push({ i1: ix(c.uT[i]), p1: c.uL[i], i2: i, p2: c.uL[i], color: '#4caf50', dash: 2 });
        out.texts.push({ i, p: c.uL[i], text: nz(c.tr[i - 1], 0) !== 1 ? 'CHoCH' : 'BOS', color: '#4caf50', pos: 'ur', sm: 1 });
      }
      if (p.showDowBOS && brkLo) {
        out.segs.push({ i1: ix(c.dT[i]), p1: c.dL[i], i2: i, p2: c.dL[i], color: '#f44336', dash: 2 });
        out.texts.push({ i, p: c.dL[i], text: nz(c.tr[i - 1], 0) !== -1 ? 'CHoCH' : 'BOS', color: '#f44336', pos: 'dr', sm: 1 });
      }
    }
    const last = n - 1;
    if (p.showDowMark && p.useDowTF2) {
      const mk = (px, t, txt, hi) => { if (px == N || t == N) return; const i0 = ix(t);
        out.texts.push({ i: i0, p: px, text: txt, color: '#4FC3F7', pos: hi ? 'above' : 'below', sm: 1, off: 16 });
        out.segs.push({ i1: i0, p1: px, i2: last, p2: px, color: '#4FC3F7', dash: 2 }); };
      mk(c.ph[last], c.pht[last], '②H', true); mk(c.prvH[last], c.prvHt[last], '②H-1', true);
      mk(c.pl[last], c.plt[last], '②L', false); mk(c.prvL[last], c.prvLt[last], '②L-1', false);
    }

    // FIBONACCI (จากสวิง Dow ของ TF กราฟ)
    if (p.showFib) {
      let fibDir = 0, fibOn = false, fA = N, fB = N, fAi = N, touched = false, h1 = false, h2 = false, h3 = false, eBar = N, set = N;
      const fx = (a, bb, r) => bb + (a - bb) * r, hit = (px, lvl, d) => (d === 1 ? px <= lvl : px >= lvl);
      for (let i = 1; i < n; i++) {
        const fibTrend = p.fibTrendBy === 'Display TF' ? c.tr[i] : p.fibTrendBy === 'Filter #1' ? dowTrend[i] : dowTrend[i] === (p.useDowTF2 ? dow2Trend[i] : dowTrend[i]) ? dowTrend[i] : 0;
        const newHi = c.hC[i] !== nz(c.hC[i - 1], 0) && c.ph[i] != N, updHi = !newHi && c.hC[i] > 0 && (c.ph[i] !== c.ph[i - 1] || c.pht[i] !== c.pht[i - 1]);
        const newLo = c.lC[i] !== nz(c.lC[i - 1], 0) && c.pl[i] != N, updLo = !newLo && c.lC[i] > 0 && (c.pl[i] !== c.pl[i - 1] || c.plt[i] !== c.plt[i - 1]);
        let nd = 0;
        if ((newHi || updHi) && c.pl[i] != N && c.plt[i] < c.pht[i] && !(fibDir === 1 && fibOn && touched)) nd = 1;
        if ((newLo || updLo) && c.ph[i] != N && c.pht[i] < c.plt[i] && !(fibDir === -1 && fibOn && touched)) nd = -1;
        if (nd !== 0) {
          fibDir = nd; fA = nd === 1 ? c.pl[i] : c.ph[i]; fB = nd === 1 ? c.ph[i] : c.pl[i]; fAi = ix(nd === 1 ? c.plt[i] : c.pht[i]);
          touched = h1 = h2 = h3 = false; eBar = N;
          fibOn = !p.fibTrendOnly || fibTrend === nd;
          set = fibOn ? { a: fA, b: fB, i1: fAi, i2: i + p.fibExt } : N;
        }
        if (fibOn) {
          const slPx = fx(fA, fB, p.fibSL), tpPx = fx(fA, fB, p.fibTP), pxT = fibDir === 1 ? L[i] : H[i];
          let hitSL = false, hitTP = false;
          if (touched && i > eBar) { if (hit(pxT, slPx, fibDir)) hitSL = true; else if (fibDir === 1 ? H[i] >= tpPx : L[i] <= tpPx) hitTP = true; }
          const missed = !touched && (fibDir === 1 ? H[i] > fB : L[i] < fB);
          if (!hitSL && !hitTP && !missed) {
            let any = false;
            if (!h1 && hit(pxT, fx(fA, fB, p.fibE1), fibDir)) { h1 = true; any = true; }
            if (!h2 && hit(pxT, fx(fA, fB, p.fibE2), fibDir)) { h2 = true; any = true; }
            if (!h3 && hit(pxT, fx(fA, fB, p.fibE3), fibDir)) { h3 = true; any = true; }
            if (any && !touched) { touched = true; eBar = i; }
            if (touched && i === eBar && hit(pxT, slPx, fibDir)) hitSL = true;
          }
          const dead = !touched && hit(pxT, slPx, fibDir);
          if (hitSL || hitTP || missed || dead) fibOn = false; else if (set) set.i2 = i + p.fibExt;
        }
      }
      if (set) {
        const lv = [0, p.fibE1, p.fibE2, p.fibE3, 1]; if (!lv.includes(p.fibSL)) lv.push(p.fibSL); if (!lv.includes(p.fibTP)) lv.push(p.fibTP);
        for (const r of lv) {
          const px = fx(set.a, set.b, r), ent = r === p.fibE1 || r === p.fibE2 || r === p.fibE3, isSL = r === p.fibSL, isTP = r === p.fibTP;
          const cc = isSL ? '#f44336' : isTP ? '#00bcd4' : ent ? '#ff9800' : '#787b86';
          out.segs.push({ i1: set.i1, p1: px, i2: set.i2, p2: px, color: cc, width: ent ? 2 : 1, dash: isSL || isTP ? 1 : 0 });
          out.texts.push({ i: set.i2, p: px, text: String(+r.toFixed(3)), color: cc, pos: 'right' });
        }
      }
    }

    // DASHBOARD — เทรนด์เปลี่ยนฝั่งเมื่อโครงสร้างเสียครบทั้ง High และ Low
    //   HH + HL = ขาขึ้น / LH + LL = ขาลง / เสียฝั่งเดียว (HH+LL หรือ LH+HL) = คงเทรนด์เดิม
    const dashTr = new Array(n).fill(0); let dashBase = 0;
    for (let i = 0; i < n; i++) {
      if (i && (c.hC[i] !== c.hC[i - 1] || c.lC[i] !== c.lC[i - 1])) dashBase = dashTr[i - 1];
      dashTr[i] = c.hT[i] === 2 && c.lT[i] === 2 ? 1 : c.hT[i] === -2 && c.lT[i] === -2 ? -1 : dashBase;
    }
    if (p.showDash) {
      const P = PAL[p.dashTheme] || PAL.Minimal, tfn = TFNAME[ctx.tf] || ctx.tf, tr = dashTr[last], ht = c.hT[last], lt = c.lT[last];
      const dcol = d => (d === 1 ? P.up : d === -1 ? P.dn : P.neu), dbg = d => (d === 1 ? P.upBg : d === -1 ? P.dnBg : 'transparent');
      const det = tr === 1 ? (lt === -2 ? 'เสีย Low · รอ LH' : ht === -2 ? 'เสีย High · รอ LL' : 'โครงสร้างครบ')
        : tr === -1 ? (ht === 2 ? 'เสีย High · รอ HL' : lt === 2 ? 'เสีย Low · รอ HH' : 'โครงสร้างครบ') : 'ยังไม่ชัด';
      out.panel = { theme: P, title: (p.dashTheme === 'Space' ? '✦ ' : '') + 'Structure ' + tfn, sub: ctx.sym, rows: [
        ['Dow ' + tfn, (tr === 1 ? '▲ ขาขึ้น ' : tr === -1 ? '▼ ขาลง ' : '• รอ ') + hiTxt(ht) + '/' + loTxt(lt), dcol(tr), dbg(tr), det],
        ['   H', fmt(c.ph[last]), c.hT[last] === 2 ? P.up : c.hT[last] === -2 ? P.dn : P.neu, 'transparent', hiTxt(c.hT[last]) + ' · ก่อน ' + fmt(c.prvH[last])],
        ['   L', fmt(c.pl[last]), c.lT[last] === 2 ? P.up : c.lT[last] === -2 ? P.dn : P.neu, 'transparent', loTxt(c.lT[last]) + ' · ก่อน ' + fmt(c.prvL[last])]
      ] };
    }
    const tLeg = h1St.map(v => v), bLeg = bias;
    out.legend = i => [{ t: 'VWAP ' + f2(vw.vw[i]), c: bLeg[i] === 1 ? '#00e676' : bLeg[i] === -1 ? '#ff5252' : '#808080' },
      { t: 'H1 STO ' + (tLeg[i] === 1 ? '▲' : tLeg[i] === -1 ? '▼' : '•'), c: tLeg[i] === 1 ? '#00e676' : tLeg[i] === -1 ? '#ff5252' : '#808080' },
      { t: 'Dow ' + (dashTr[i] === 1 ? '▲' : dashTr[i] === -1 ? '▼' : '•'), c: dashTr[i] === 1 ? '#00e676' : dashTr[i] === -1 ? '#ff5252' : '#808080' }];
    if (!isM5) out.note = 'สัญญาณ BUY / SELL ขึ้นเฉพาะกราฟ 5m';
    return out;
  }

  /* ================================================================
   * HTF-Fibo Flow v2 — แปลงจาก Pine ของผู้ใช้
   * ================================================================ */
  function fSwing(b, p) {
    const n = b.length, H = col(b, 'high'), L = col(b, 'low'), C = col(b, 'close'), T = col(b, 'time');
    const k = sma(stoch(C, H, L, p.kLen), p.kSm), d = sma(k, p.dSm), z = p.zoneBy === '%D' ? d : k;
    const K = ['trend', 'legHi', 'legLo', 'legHiT', 'legLoT', 'pHi', 'pLo', 'pHiT', 'pLoT', 'k', 'd', 'gotH', 'gotL', 'lastPiv'];
    const o = {}; K.forEach(x => (o[x] = new Array(n)));
    let obStart = N, osStart = N, lastPiv = 0, pHi = N, pHiB = N, pHiT = N, pLo = N, pLoB = N, pLoT = N;
    let trend = 0, legHi = N, legLo = N, legHiT = N, legLoT = N;
    for (let i = 0; i < n; i++) {
      if (xover(z, i, p.obLv)) obStart = i;
      if (xunder(z, i, p.osLv)) osStart = i;
      let gotH = false, gotL = false;
      if (xunder(z, i, p.obLv)) {
        const fb = lastPiv === -1 ? pLoB + 1 : lastPiv === 1 ? pHiB + 1 : obStart == N ? i : obStart;
        let hv = H[i], hb = i; const m = Math.min(i - fb, 4990);
        for (let j = 1; j <= m; j++) if (H[i - j] > hv) { hv = H[i - j]; hb = i - j; }
        if (lastPiv !== 1 || (pHi != N && hv > pHi)) { pHi = hv; pHiB = hb; pHiT = T[hb]; gotH = true; }
        lastPiv = 1;
      }
      if (xover(z, i, p.osLv)) {
        const fb = lastPiv === 1 ? pHiB + 1 : lastPiv === -1 ? pLoB + 1 : osStart == N ? i : osStart;
        let lv = L[i], lb = i; const m = Math.min(i - fb, 4990);
        for (let j = 1; j <= m; j++) if (L[i - j] < lv) { lv = L[i - j]; lb = i - j; }
        if (lastPiv !== -1 || (pLo != N && lv < pLo)) { pLo = lv; pLoB = lb; pLoT = T[lb]; gotL = true; }
        lastPiv = -1;
      }
      if (trend !== 1 && pHi != N && C[i] > pHi) {
        if (trend !== -1) { legLo = pLo; legLoT = pLoT; }
        trend = 1; legHi = H[i]; legHiT = T[i];
      } else if (trend !== -1 && pLo != N && C[i] < pLo) {
        if (trend !== 1) { legHi = pHi; legHiT = pHiT; }
        trend = -1; legLo = L[i]; legLoT = T[i];
      } else if (trend === 1 && legHi != N && H[i] > legHi) {
        legHi = H[i]; legHiT = T[i];
        if (pLo != N && legLo != N && pLo > legLo && pLoT > legLoT) { legLo = pLo; legLoT = pLoT; }
      } else if (trend === -1 && legLo != N && L[i] < legLo) {
        legLo = L[i]; legLoT = T[i];
        if (pHi != N && legHi != N && pHi < legHi && pHiT > legHiT) { legHi = pHi; legHiT = pHiT; }
      }
      const v = [trend, legHi, legLo, legHiT, legLoT, pHi, pLo, pHiT, pLoT, k[i], d[i], gotH, gotL, lastPiv];
      K.forEach((x, j) => (o[x][i] = v[j]));
    }
    return o;
  }
  API.types.htffibo = {
    name: 'HTF-Fibo Flow', pane: false, heavy: true,
    needs: p => [p.htf],
    params: [
      ['kLen', 'STO %K Length', 'int', 9], ['kSm', 'STO %K Smoothing', 'int', 3], ['dSm', 'STO %D Smoothing', 'int', 3],
      ['obLv', 'Overbought (OVB)', 'float', 80], ['osLv', 'Oversold (OVS)', 'float', 20], ['zoneBy', 'เส้นที่ใช้เช็คโซน', 'select', '%K', ['%K', '%D']],
      ['htf', 'TF ใหญ่', 'select', '1h', ['15m', '1h', '4h', '1d']],
      ['zLo', 'โซนรีเทรซ เริ่ม', 'float', 0.382], ['zHi', 'โซนรีเทรซ สิ้นสุด', 'float', 0.618], ['zInv', 'เส้นเตือน', 'float', 0.786],
      ['useSto', 'ต้องให้ STO TF ใหญ่ยืนยัน', 'bool', true],
      ['eLo', 'จุดเข้า: ฟิโบขาเบรค เริ่ม', 'float', 0.5], ['eHi', 'จุดเข้า: ฟิโบขาเบรค สิ้นสุด', 'float', 0.618],
      ['showFibo', 'แสดงฟิโบ TF ใหญ่', 'bool', true], ['showHPiv', 'แสดงจุด swing TF ใหญ่', 'bool', true], ['showLPiv', 'แสดงจุด swing TF กราฟ', 'bool', true],
      ['showPanel', 'แสดงแผงสถานะ', 'bool', true], ['showTPSL', 'แสดง TP / SL ในป้าย', 'bool', false], ['theme', 'ธีมตาราง', 'select', 'Space', ['Minimal', 'Space']]
    ],
    label: p => `HTF-Fibo Flow · ${TFNAME[p.htf] || p.htf}`,
    compute: htfFibo
  };
  function htfFibo(b, p, ctx) {
    const n = b.length, H = col(b, 'high'), L = col(b, 'low'), C = col(b, 'close');
    const out = { lines: [], segs: [], boxes: [], texts: [], signals: [] };
    if (n < 30) return out;
    const fmt = ctx.fmt, P = PAL[p.theme] || PAL.Space;
    const h = sec(b, ctx, p.htf, x => fSwing(x, p));
    const l = fSwing(b, p);
    const hasLeg = i => h.legHi[i] != N && h.legLo[i] != N && h.trend[i] !== 0 && h.legHi[i] > h.legLo[i];
    const fib = (i, r) => (h.trend[i] === -1 ? h.legLo[i] + (h.legHi[i] - h.legLo[i]) * r : h.legHi[i] - (h.legHi[i] - h.legLo[i]) * r);
    const ix = t => idxOf(b, t), tfLbl = TFNAME[p.htf] || p.htf;
    let lLbl = N, hLbl = N, hKind = 0;
    let sState = 0, sTop = N, sBot = N, sBreak = N, sSto = false, sDone = N;
    let bState = 0, bBot = N, bTop = N, bBreak = N, bSto = false, bDone = N;
    let lPrevH = N, lPrevL = N;
    for (let i = 0; i < n; i++) {
      // จุด swing TF กราฟ
      if (p.showLPiv) {
        if (l.gotH[i]) {
          if (i && l.lastPiv[i - 1] === 1 && lLbl) { lLbl.i = ix(l.pHiT[i]); lLbl.p = l.pHi[i]; }
          else { lLbl = { i: ix(l.pHiT[i]), p: l.pHi[i], text: 'H', color: '#f44336', pos: 'above' }; out.texts.push(lLbl); }
        }
        if (l.gotL[i]) {
          if (i && l.lastPiv[i - 1] === -1 && lLbl) { lLbl.i = ix(l.pLoT[i]); lLbl.p = l.pLo[i]; }
          else { lLbl = { i: ix(l.pLoT[i]), p: l.pLo[i], text: 'L', color: '#00e676', pos: 'below' }; out.texts.push(lLbl); }
        }
      }
      if (l.gotH[i] && !(i && l.lastPiv[i - 1] === 1) && i) lPrevH = l.pHi[i - 1];
      if (l.gotL[i] && !(i && l.lastPiv[i - 1] === -1) && i) lPrevL = l.pLo[i - 1];
      // จุด swing TF ใหญ่
      if (p.showHPiv) {
        if (chg(h.pHiT, i)) {
          if (hKind === 1 && hLbl) { hLbl.i = ix(h.pHiT[i]); hLbl.p = h.pHi[i]; }
          else { hLbl = { i: ix(h.pHiT[i]), p: h.pHi[i], text: 'H ' + tfLbl, color: '#fff', bg: 'rgba(244,67,54,.8)', pos: 'above' }; out.texts.push(hLbl); }
          hKind = 1;
        }
        if (chg(h.pLoT, i)) {
          if (hKind === -1 && hLbl) { hLbl.i = ix(h.pLoT[i]); hLbl.p = h.pLo[i]; }
          else { hLbl = { i: ix(h.pLoT[i]), p: h.pLo[i], text: 'L ' + tfLbl, color: '#fff', bg: 'rgba(0,150,136,.8)', pos: 'below' }; out.texts.push(hLbl); }
          hKind = -1;
        }
      }
      const has = hasLeg(i), hT = h.trend[i], hHi = h.legHi[i], hLo = h.legLo[i], hK = h.k[i], hD = h.d[i];
      const loChg = chg(h.legLo, i), hiChg = chg(h.legHi, i);
      const prevS = sState, prevB = bState;
      // SELL
      if (!has || hT !== -1 || (sState === 1 && loChg)) sState = 0;
      if (sState === 0 && has && hT === -1 && H[i] >= fib(i, p.zLo) && C[i] < hHi && (sDone == N || hLo !== sDone)) { sState = 1; sTop = H[i]; sSto = false; }
      if (sState === 1) {
        sTop = Math.max(sTop, H[i]);
        if ((hK != N && hK >= p.obLv) || (hD != N && hD >= p.obLv)) sSto = true;
        if (C[i] > hHi) sState = 0;
        else if (l.pLo[i] != N && C[i] < l.pLo[i] && (sSto || !p.useSto)) { sState = 2; sBot = L[i]; sBreak = i; }
        else if (L[i] <= hLo || (C[i] < fib(i, p.zLo) && p.useSto && !sSto)) sState = 0;
      } else if (sState === 2) {
        const se1 = sBot + (sTop - sBot) * p.eLo;
        if (H[i] > sTop) sState = 0;
        else if (i > sBreak && H[i] >= se1) {
          out.texts.push({ i, p: H[i], text: 'SELL\nเข้า ' + fmt(se1) + (p.showTPSL ? '\nSL ' + fmt(sTop) + '\nTP ' + fmt(hLo) : ''), color: '#070720', bg: P.dn, pos: 'above' });
          out.signals.push({ i, text: 'SELL เข้า ' + fmt(se1) + ' (HTF-Fibo)' });
          sDone = hLo; sState = 0;
        } else { sBot = Math.min(sBot, L[i]); if (L[i] <= hLo) sState = 0; }
      }
      // BUY
      if (!has || hT !== 1 || (bState === 1 && hiChg)) bState = 0;
      if (bState === 0 && has && hT === 1 && L[i] <= fib(i, p.zLo) && C[i] > hLo && (bDone == N || hHi !== bDone)) { bState = 1; bBot = L[i]; bSto = false; }
      if (bState === 1) {
        bBot = Math.min(bBot, L[i]);
        if ((hK != N && hK <= p.osLv) || (hD != N && hD <= p.osLv)) bSto = true;
        if (C[i] < hLo) bState = 0;
        else if (l.pHi[i] != N && C[i] > l.pHi[i] && (bSto || !p.useSto)) { bState = 2; bTop = H[i]; bBreak = i; }
        else if (H[i] >= hHi || (C[i] > fib(i, p.zLo) && p.useSto && !bSto)) bState = 0;
      } else if (bState === 2) {
        const be1 = bTop - (bTop - bBot) * p.eLo;
        if (L[i] < bBot) bState = 0;
        else if (i > bBreak && L[i] <= be1) {
          out.texts.push({ i, p: L[i], text: 'BUY\nเข้า ' + fmt(be1) + (p.showTPSL ? '\nSL ' + fmt(bBot) + '\nTP ' + fmt(hHi) : ''), color: '#070720', bg: P.up, pos: 'below' });
          out.signals.push({ i, text: 'BUY เข้า ' + fmt(be1) + ' (HTF-Fibo)' });
          bDone = hHi; bState = 0;
        } else { bTop = Math.max(bTop, H[i]); if (H[i] >= hHi) bState = 0; }
      }
      if (sState === 1 && prevS !== 1) out.texts.push({ i, p: H[i], text: '●', color: '#ff9800', pos: 'above', sm: 1 });
      if (bState === 1 && prevB !== 1) out.texts.push({ i, p: L[i], text: '●', color: '#ff9800', pos: 'below', sm: 1 });
      if (sState === 2 && prevS !== 2) out.texts.push({ i, p: H[i], text: '✕', color: '#f44336', pos: 'above', sm: 1 });
      if (bState === 2 && prevB !== 2) out.texts.push({ i, p: L[i], text: '✕', color: '#009688', pos: 'below', sm: 1 });
    }
    const last = n - 1, hT = h.trend[last], hHi = h.legHi[last], hLo = h.legLo[last];
    // ฟิโบ TF ใหญ่ + กล่องจุดเข้า (วาดที่แท่งล่าสุด)
    const iR = last + 20;
    if (p.showFibo && hasLeg(last) && h.legHiT[last] != N && h.legLoT[last] != N) {
      const iL = ix(Math.min(h.legHiT[last], h.legLoT[last]));
      for (const r of [0, p.zLo, 0.5, p.zHi, p.zInv, 1]) {
        const y = fib(last, r), cc = r === 0 || r === 1 ? P.neu : r === p.zInv ? P.dn : P.warn;
        out.segs.push({ i1: iL, p1: y, i2: iR, p2: y, color: cc, dash: 1 });
        out.texts.push({ i: iR, p: y, text: r + ' (' + fmt(y) + ')', color: cc, pos: 'right' });
      }
      out.segs.push({ i1: ix(hT === -1 ? h.legHiT[last] : h.legLoT[last]), p1: hT === -1 ? hHi : hLo, i2: ix(hT === -1 ? h.legLoT[last] : h.legHiT[last]), p2: hT === -1 ? hLo : hHi, color: alpha(P.headTx, 0.6), dash: 2 });
      const zA = fib(last, p.zLo), zB = fib(last, p.zHi);
      out.boxes.push({ i1: iL, p1: Math.max(zA, zB), i2: iR, p2: Math.min(zA, zB), fill: hT === -1 ? alpha(P.dn, 0.12) : alpha(P.up, 0.1) });
    }
    if (sState === 2) {
      const a = sBot + (sTop - sBot) * p.eLo, c2 = sBot + (sTop - sBot) * p.eHi;
      out.boxes.push({ i1: sBreak, p1: Math.max(a, c2), i2: last + 20, p2: Math.min(a, c2), fill: alpha(P.dn, 0.2), border: P.dn, text: 'รอ Sell' });
    } else if (bState === 2) {
      const a = bTop - (bTop - bBot) * p.eLo, c2 = bTop - (bTop - bBot) * p.eHi;
      out.boxes.push({ i1: bBreak, p1: Math.max(a, c2), i2: last + 20, p2: Math.min(a, c2), fill: alpha(P.up, 0.18), border: P.up, text: 'รอ Buy' });
    }
    // แผงสถานะ
    if (p.showPanel) {
      const lT = l.trend[last], lH = l.pHi[last], lL = l.pLo[last];
      const hiTag = lH == N ? '-' : lPrevH == N ? 'H' : lH > lPrevH ? 'HH' : 'LH', loTag = lL == N ? '-' : lPrevL == N ? 'L' : lL > lPrevL ? 'HL' : 'LL';
      const weak = (lT === 1 && hiTag === 'LH') || (lT === -1 && loTag === 'HL');
      const sp = p.theme === 'Space', dc = d => (d === 1 ? P.up : d === -1 ? P.dn : P.neu), db = d => (d === 1 ? P.upBg : d === -1 ? P.dnBg : 'transparent');
      const k = l.k[last], d = l.d[last], kp = l.k[last - 1];
      const zD = k != N && k <= p.osLv ? 1 : k != N && k >= p.obLv ? -1 : 0;
      const sd = k != N && d != N ? (k > d ? 1 : k < d ? -1 : kp != N ? (k > kp ? 1 : k < kp ? -1 : 0) : 0) : 0;
      const xu = k != N && d != N && l.k[last - 1] != N && l.d[last - 1] != N && k > d && l.k[last - 1] <= l.d[last - 1];
      const xd = k != N && d != N && l.k[last - 1] != N && l.d[last - 1] != N && k < d && l.k[last - 1] >= l.d[last - 1];
      const tTxt = (lT === 1 ? (sp ? '🚀 ขาขึ้น' : '▲ ขาขึ้น') : lT === -1 ? (sp ? '☄ ขาลง' : '▼ ขาลง') : sp ? '🛰 รอยืนยัน' : '• รอยืนยัน') + (weak ? '  (อ่อนแรง)' : '');
      out.panel = { theme: P, title: (sp ? '✦ ' : '') + 'HTF-Fibo', sub: ctx.sym + ' · ' + (TFNAME[ctx.tf] || ctx.tf), banner: [tTxt, weak ? P.warn : dc(lT), db(lT)], rows: [
        ['STRUCTURE'],
        ['High / Low', hiTag + ' / ' + loTag, dc(lT), 'transparent', ''],
        ['   H', fmt(lH), hiTag === 'HH' ? P.up : hiTag === 'LH' ? P.dn : P.neu, 'transparent', hiTag + ' · H-1 ' + fmt(lPrevH)],
        ['   L', fmt(lL), loTag === 'HL' ? P.up : loTag === 'LL' ? P.dn : P.neu, 'transparent', loTag + ' · L-1 ' + fmt(lPrevL)],
        ['เปลี่ยนเทรนด์ถ้าปิด', lT === 1 ? '↓ ' + fmt(lL) : lT === -1 ? '↑ ' + fmt(lH) : '—', lT === 0 ? P.neu : P.warn, 'transparent', ''],
        ['STOCHASTIC'],
        ['%K / %D', (k == N ? '–' : k.toFixed(1)) + ' / ' + (d == N ? '–' : d.toFixed(1)), dc(zD), db(zD), zD === 1 ? 'OVS' : zD === -1 ? 'OVB' : ''],
        ['ทิศ STO', sd === 1 ? '▲ UP' : sd === -1 ? '▼ DOWN' : '• FLAT', dc(sd), db(sd), xu ? 'เพิ่งตัดขึ้น' : xd ? 'เพิ่งตัดลง' : '']
      ] };
    }
    out.legend = i => [{ t: (h.trend[i] === 1 ? '▲ ' : h.trend[i] === -1 ? '▼ ' : '• ') + tfLbl, c: h.trend[i] === 1 ? P.up : h.trend[i] === -1 ? P.dn : P.neu }];
    return out;
  }

  API.defaults = type => { const t = API.types[type], o = {}; t.params.forEach(x => { if (x[0] !== '#') o[x[0]] = x[3]; }); return o; };
  API.ema = ema;
  window.IND = API;
})();
