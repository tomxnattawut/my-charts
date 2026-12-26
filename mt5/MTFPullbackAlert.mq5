//+------------------------------------------------------------------+
//| MTFPullbackAlert.mq5                                              |
//| แจ้งเตือนเข้า Telegram เมื่อเกิด L-ZONE / S-ZONE / B / S / BUY / SELL |
//| ตามตรรกะ "MTF Pullback VWAP + TDI MACD PA V4.2 (Non-Repaint)"      |
//| คำนวณบนแท่ง M5 ที่ปิดแล้วเท่านั้น EA นี้ไม่เปิดหรือปิดออเดอร์ใด ๆ    |
//+------------------------------------------------------------------+
#property copyright "My Charts"
#property version   "1.30"
#property strict

enum ENUM_ZONE
{
   ZONE_VWAP = 0,    // VWAP / ±SD
   ZONE_EMA = 1,     // M15 EMA14
   ZONE_ANY = 2,     // อันไหนก็ได้
   ZONE_EMA60 = 3,   // M15 EMA60
   ZONE_EMA_OR = 4,  // M15 EMA14 หรือ EMA60
   ZONE_EMA_BTW = 5  // M15 ระหว่าง EMA14-60
};
enum ENUM_PVE  { PVE_FAST = 0, /*EMA Fast*/ PVE_SLOW = 1, /*EMA Slow*/ PVE_BOTH = 2 /*ทั้งสองเส้น*/ };
enum ENUM_SESS { SESS_NY18 = 0, /*นิวยอร์ก 18:00*/ SESS_NY17 = 1, /*นิวยอร์ก 17:00*/ SESS_UTC = 2, /*UTC 00:00 (07:00 ไทย)*/ SESS_THAI = 3 /*เวลาไทยที่กำหนด*/ };
enum ENUM_H1M  { H1_ZONE_KD = 0, /*Zone + K/D กลางโซน*/ H1_ZONE_ONLY = 1 /*Zone อย่างเดียว*/ };

input group "Telegram"
input string TgToken      = "";              // Bot token จาก @BotFather (เก็บไว้ในเครื่องนี้เท่านั้น)
input string TgChatId     = "";              // Chat ID ของคุณ (ดูจาก @userinfobot)
input bool   SendStartMsg = true;            // ส่งข้อความทดสอบตอนเริ่ม EA
input group "สัญลักษณ์"
input string Symbols      = "US30m,USTECm";  // ชื่อใน MT5 คั่นด้วย ,
input string Names        = "US30,USTEC";    // ชื่อที่แสดงในข้อความ เรียงตรงกับ Symbols
input group "เลือกการแจ้งเตือน"
input bool   AlertZone    = true;            // L-ZONE / S-ZONE
input bool   AlertMacd    = false;           // B / S (MACD อ่อนแรง)
input bool   AlertEntry   = true;            // BUY / SELL
input group "ตัวกรอง (ค่าเดียวกับอินดิเคเตอร์)"
input int    TdiRsi           = 14;          // H1 TDI: RSI Period
input int    TdiFast          = 1;           // H1 TDI: RSI Price Line (Fast)
input int    TdiSlow          = 9;           // H1 TDI: Trade Signal Line (Slow)
input bool   UseTdiFilter     = false;       // H1 TDI: Use TDI Crossover Filter
input int    H1K              = 9;           // H1 Stoch: %K Length
input bool   UseH1StochFilter = false;       // H1 Stochastic
input ENUM_H1M H1Mode         = H1_ZONE_KD;  // H1 Stoch: โหมดตัดสินเทรนด์
input bool   H1Realtime       = true;        // H1 Stoch: Realtime (ไม่รอ H1 ปิด)
input ENUM_TIMEFRAMES EmaTF   = PERIOD_M15;  // EMA Timeframe
input bool   UseEmaFilter     = true;        // EMA Fast > Slow
input bool   UseVwapBias      = false;       // VWAP Bias
input ENUM_SESS VwapSess      = SESS_NY18;   // VWAP เริ่มวันใหม่ตาม
input int    VwapResetThai    = 6;           // เวลาไทยที่กำหนด (ชั่วโมง)
input double BandMult         = 1.0;         // Band (SD)
input ENUM_PVE PriceVsEma     = PVE_BOTH;    // ราคาต้องอยู่เหนือ/ใต้ EMA
input ENUM_ZONE ZoneSource    = ZONE_EMA_BTW; // โซน Pullback
input bool   UseDowFilter     = false;       // Dow Structure Filter
input ENUM_TIMEFRAMES DowTF   = PERIOD_H1;   // Dow Filter TF #1
input bool   UseDowTF2        = true;        // Filter TF #2 (= M5)
input double VwTol            = 0.12;        // VWAP Touch Tolerance %
input double PbTol            = 0.05;        // EMA Touch Tolerance %
input int    StK              = 9;           // M5 Stoch: Length
input double StOS             = 20;          // M5 Stoch: Oversold
input double StOB             = 80;          // M5 Stoch: Overbought
input int    StValid          = 2;           // M5 Stoch: Stoch Valid M5 Bars

// ค่าคงที่ (ค่าเริ่มต้นของอินดิเคเตอร์)
#define NA EMPTY_VALUE
const int H1_KS = 3, H1_DS = 3;
const double H1_OB = 80, H1_OS = 20;
const int EMA_FAST = 14, EMA_SLOW = 60;
const int ST_KS = 3;
const int M_FAST = 12, M_SLOW = 26, M_SIG = 9;
const double STAR_RATIO = 0.35;
const int MAX_WAIT = 48;
const int DOW_K = 9, DOW_KS = 3, DOW_DS = 3;
const double DOW_OB = 80, DOW_OS = 20;
const int BARS_M5 = 1000, BARS_HTF = 500;

string   g_sym[], g_name[];
datetime g_last[];
int      g_n = 0;
bool     g_warned = false;

//+------------------------------------------------------------------+
bool isna(double x) { return x == NA; }
string Trim(string s) { StringTrimLeft(s); StringTrimRight(s); return s; }

void SMA(const double &a[], int n, double &o[])
{
   int N = ArraySize(a); ArrayResize(o, N); double s = 0; int c = 0;
   for(int i = 0; i < N; i++)
   {
      o[i] = NA; double v = a[i];
      if(isna(v)) { s = 0; c = 0; continue; }
      s += v; c++; if(c > n) { s -= a[i - n]; c = n; }
      if(c == n) o[i] = s / n;
   }
}
void EMAa(const double &a[], int n, double alpha, double &o[])
{
   int N = ArraySize(a); ArrayResize(o, N); double prev = NA, s = 0; int c = 0;
   for(int i = 0; i < N; i++)
   {
      o[i] = NA; double v = a[i]; if(isna(v)) continue;
      if(isna(prev)) { s += v; c++; if(c == n) { prev = s / n; o[i] = prev; } }
      else { prev = alpha * v + (1 - alpha) * prev; o[i] = prev; }
   }
}
void EMA(const double &a[], int n, double &o[]) { EMAa(a, n, 2.0 / (n + 1), o); }
void RMA(const double &a[], int n, double &o[]) { EMAa(a, n, 1.0 / n, o); }
void RSI(const double &s[], int n, double &o[])
{
   int N = ArraySize(s); double up[], dn[], u[], d[]; ArrayResize(up, N); ArrayResize(dn, N); ArrayResize(o, N);
   for(int i = 0; i < N; i++)
   {
      if(i == 0) { up[i] = NA; dn[i] = NA; continue; }
      up[i] = MathMax(s[i] - s[i - 1], 0); dn[i] = MathMax(s[i - 1] - s[i], 0);
   }
   RMA(up, n, u); RMA(dn, n, d);
   for(int i = 0; i < N; i++)
      o[i] = (isna(u[i]) || isna(d[i])) ? NA : d[i] == 0 ? 100 : u[i] == 0 ? 0 : 100 - 100 / (1 + u[i] / d[i]);
}
void STOCH(const double &C[], const double &H[], const double &L[], int n, double &o[])
{
   int N = ArraySize(C); ArrayResize(o, N);
   for(int i = 0; i < N; i++)
   {
      o[i] = NA; if(i < n - 1) continue;
      double hh = -DBL_MAX, ll = DBL_MAX;
      for(int k = i - n + 1; k <= i; k++) { hh = MathMax(hh, H[k]); ll = MathMin(ll, L[k]); }
      if(hh > ll) o[i] = 100 * (C[i] - ll) / (hh - ll);
   }
}
bool XOVER(const double &a[], int i, double l)  { return i > 0 && !isna(a[i]) && !isna(a[i - 1]) && a[i] > l && a[i - 1] <= l; }
bool XUNDER(const double &a[], int i, double l) { return i > 0 && !isna(a[i]) && !isna(a[i - 1]) && a[i] < l && a[i - 1] >= l; }

// ค่าจาก TF ใหญ่แบบไม่รีเพ้นท์: แท่งกราฟใช้ค่าของแท่ง TF ใหญ่ที่ปิดแล้วก่อนหน้า
void MapHTF(const datetime &ct[], const datetime &ht[], const double &arr[], double &o[])
{
   int N = ArraySize(ct), M = ArraySize(ht), j = -1; ArrayResize(o, N);
   for(int k = 0; k < N; k++)
   {
      while(j + 1 < M && ht[j + 1] <= ct[k]) j++;
      o[k] = (j >= 1) ? arr[j - 1] : NA;
   }
}

struct BarSet { datetime T[]; double O[], H[], L[], C[], V[]; int n; };
bool LoadBars(string sym, ENUM_TIMEFRAMES tf, int cnt, BarSet &b)
{
   MqlRates r[]; ArraySetAsSeries(r, false);
   int n = CopyRates(sym, tf, 0, cnt, r); if(n < 100) return false;
   b.n = n; ArrayResize(b.T, n); ArrayResize(b.O, n); ArrayResize(b.H, n); ArrayResize(b.L, n); ArrayResize(b.C, n); ArrayResize(b.V, n);
   for(int i = 0; i < n; i++) { b.T[i] = r[i].time; b.O[i] = r[i].open; b.H[i] = r[i].high; b.L[i] = r[i].low; b.C[i] = r[i].close; b.V[i] = (double)r[i].tick_volume; }
   return true;
}

// Dow Structure (STO Swing) — ต้องการแค่ทิศเทรนด์
void DowTrend(const BarSet &b, double &tro[])
{
   int n = b.n; ArrayResize(tro, n);
   double sk[], sd[], st[]; STOCH(b.C, b.H, b.L, DOW_K, st); SMA(st, DOW_KS, sk); SMA(sk, DOW_DS, sd);
   int obS = -1, osS = -1, lastP = 0, phb = -1, plb = -1, hT = 0, lT = 0, tr = 0;
   double ph = NA, pl = NA, prvH = NA, prvL = NA, prH = NA, prL = NA;
   bool hBrk = false, lBrk = false;
   for(int i = 0; i < n; i++)
   {
      if(XOVER(sk, i, DOW_OB)) obS = i;
      if(XUNDER(sk, i, DOW_OS)) osS = i;
      if(XUNDER(sk, i, DOW_OB))
      {
         int fb = lastP == -1 ? plb + 1 : lastP == 1 ? phb + 1 : (obS < 0 ? i : obS);
         double v = b.H[i]; int bb = i; int m = MathMin(i - fb, 4990);
         for(int k = 1; k <= m; k++) if(b.H[i - k] > v) { v = b.H[i - k]; bb = i - k; }
         if(lastP == 1) { if(!isna(ph) && v > ph) { ph = v; phb = bb; hT = isna(prvH) ? 1 : ph > prvH ? 2 : -2; hBrk = false; } }
         else { prvH = ph; ph = v; phb = bb; hT = isna(prvH) ? 1 : ph > prvH ? 2 : -2; hBrk = false; lastP = 1; }
      }
      if(XOVER(sk, i, DOW_OS))
      {
         int fb = lastP == 1 ? phb + 1 : lastP == -1 ? plb + 1 : (osS < 0 ? i : osS);
         double v = b.L[i]; int bb = i; int m = MathMin(i - fb, 4990);
         for(int k = 1; k <= m; k++) if(b.L[i - k] < v) { v = b.L[i - k]; bb = i - k; }
         if(lastP == -1) { if(!isna(pl) && v < pl) { pl = v; plb = bb; lT = isna(prvL) ? 1 : pl > prvL ? 2 : -2; lBrk = false; } }
         else { prvL = pl; pl = v; plb = bb; lT = isna(prvL) ? 1 : pl > prvL ? 2 : -2; lBrk = false; lastP = -1; }
      }
      double c = b.C[i];
      bool up = false;
      if(tr == 1) { if(!isna(ph) && !hBrk && c > ph) up = true; }
      else
      {
         double lv0 = NA;
         if(tr == -1)
         {
            if(lT == 2 && !hBrk && !isna(ph)) lv0 = ph;
            if(!isna(prH) && (isna(lv0) || prH < lv0)) lv0 = prH;
         }
         else if(!hBrk) lv0 = ph;
         if(!isna(lv0) && c > lv0) up = true;
      }
      if(up) { tr = 1; hBrk = !isna(ph) && c > ph; prL = pl; }
      bool dn = false;
      if(tr == -1) { if(!isna(pl) && !lBrk && c < pl) dn = true; }
      else if(!up)
      {
         double lv1 = NA;
         if(tr == 1)
         {
            if(hT == -2 && !lBrk && !isna(pl)) lv1 = pl;
            if(!isna(prL) && (isna(lv1) || prL > lv1)) lv1 = prL;
         }
         else if(!lBrk) lv1 = pl;
         if(!isna(lv1) && c < lv1) dn = true;
      }
      if(dn) { tr = -1; lBrk = !isna(pl) && c < pl; prH = ph; }
      tro[i] = tr;
   }
}

int H1State(int st, double z, double zP, double k, double kP, double d, double dP)
{
   int r = st;
   if(!isna(z) && !isna(zP))
   {
      bool upX = z > H1_OS && zP <= H1_OS, dnX = z < H1_OB && zP >= H1_OB;
      bool kdOk = !isna(k) && !isna(kP) && !isna(d) && !isna(dP);
      bool kdUp = kdOk && k > d && kP <= dP, kdDn = kdOk && k < d && kP >= dP;
      bool inMid = z > H1_OS && z < H1_OB, reOB = z > H1_OB && zP <= H1_OB, reOS = z < H1_OS && zP >= H1_OS;
      bool useKD = H1Mode == H1_ZONE_KD;
      if(upX) r = 1; else if(dnX) r = -1;
      else if(reOB && r == -1) r = 1; else if(reOS && r == 1) r = -1;
      else if(useKD && inMid && kdUp) r = 1; else if(useKD && inMid && kdDn) r = -1;
   }
   return r;
}

// เวลานิวยอร์ก (เลื่อนตามเวลาออมแสง)
int NyOff(long utc)
{
   MqlDateTime t; TimeToStruct((datetime)utc, t); int y = t.year;
   MqlDateTime a; a.year = y; a.mon = 3; a.day = 8; a.hour = 0; a.min = 0; a.sec = 0;
   datetime m8 = StructToTime(a); TimeToStruct(m8, a); long st = (long)m8 + ((7 - a.day_of_week) % 7) * 86400 + 7 * 3600;
   MqlDateTime b; b.year = y; b.mon = 11; b.day = 1; b.hour = 0; b.min = 0; b.sec = 0;
   datetime n1 = StructToTime(b); TimeToStruct(n1, b); long en = (long)n1 + ((7 - b.day_of_week) % 7) * 86400 + 6 * 3600;
   return (utc >= st && utc < en) ? -4 : -5;
}
long SessDay(long utc)
{
   double v;
   if(VwapSess == SESS_UTC) v = (double)utc;
   else if(VwapSess == SESS_NY18) v = (double)(utc + NyOff(utc) * 3600 + 6 * 3600);
   else if(VwapSess == SESS_NY17) v = (double)(utc + NyOff(utc) * 3600 + 7 * 3600);
   else v = (double)(utc + 7 * 3600 - VwapResetThai * 3600);
   return (long)MathFloor(v / 86400.0);
}
long GmtOffset() { double d = (double)(TimeGMT() - TimeTradeServer()); return (long)(MathRound(d / 900.0) * 900.0); }

//+------------------------------------------------------------------+
//| คำนวณสัญญาณของแท่ง M5 ที่เพิ่งปิด  flags: 1=L-ZONE 2=S-ZONE 4=B 8=S 16=BUY 32=SELL
int Evaluate(string sym, double &px)
{
   BarSet b, e, h;
   if(!LoadBars(sym, PERIOD_M5, BARS_M5, b) || !LoadBars(sym, EmaTF, BARS_HTF, e) || !LoadBars(sym, PERIOD_H1, BARS_HTF, h)) return -1;
   int n = b.n; long off = GmtOffset();
   // 1. HTF
   double t1[], t2[], m15a[], m15b[];
   EMA(e.C, EMA_FAST, t1); EMA(e.C, EMA_SLOW, t2); MapHTF(b.T, e.T, t1, m15a); MapHTF(b.T, e.T, t2, m15b);
   double r[], tf_[], ts_[], tdiF[], tdiS[];
   RSI(h.C, TdiRsi, r); SMA(r, TdiFast, tf_); SMA(r, TdiSlow, ts_); MapHTF(b.T, h.T, tf_, tdiF); MapHTF(b.T, h.T, ts_, tdiS);
   double hst[], hk[], hd[], hz[], hS[], h1c[];
   STOCH(h.C, h.H, h.L, H1K, hst); SMA(hst, H1_KS, hk); SMA(hk, H1_DS, hd);
   ArrayResize(hS, h.n); int s0 = 0;
   for(int j = 0; j < h.n; j++) { s0 = H1State(s0, hk[j], j ? hk[j - 1] : NA, hk[j], j ? hk[j - 1] : NA, hd[j], j ? hd[j - 1] : NA); hS[j] = s0; }
   MapHTF(b.T, h.T, hS, h1c);
   // H1 Stoch Realtime จากแท่ง M5
   double rtSt[]; ArrayResize(rtSt, n);
   {
      double hs[], ls[], raws[], ks[]; ArrayResize(hs, 0); ArrayResize(ls, 0); ArrayResize(raws, 0); ArrayResize(ks, 0);
      double curH = NA, curL = NA, zp = NA, kp = NA, dp = NA, lRaw = NA, lK = NA, lD = NA, lZ = NA; int st = 0, lSt = 0;
      for(int i = 0; i < n; i++)
      {
         long hr = ((long)b.T[i] + off) / 3600;
         bool newH = i > 0 && hr != ((long)b.T[i - 1] + off) / 3600;
         if(newH && !isna(curH))
         {
            Push(hs, curH, H1K - 1); Push(ls, curL, H1K - 1);
            if(!isna(lRaw)) Push(raws, lRaw, H1_KS - 1);
            if(!isna(lK)) Push(ks, lK, H1_DS - 1);
            st = lSt; zp = lZ; kp = lK; dp = lD; curH = b.H[i]; curL = b.L[i];
         }
         else { curH = isna(curH) ? b.H[i] : MathMax(curH, b.H[i]); curL = isna(curL) ? b.L[i] : MathMin(curL, b.L[i]); }
         double raw = NA, k = NA, d = NA;
         if(ArraySize(hs) >= H1K - 1)
         {
            double hh = curH, ll = curL;
            for(int q = 0; q < ArraySize(hs); q++) { hh = MathMax(hh, hs[q]); ll = MathMin(ll, ls[q]); }
            raw = hh > ll ? 100 * (b.C[i] - ll) / (hh - ll) : (isna(lRaw) ? 50 : lRaw);
            if(ArraySize(raws) >= H1_KS - 1)
            {
               double sm = raw; for(int q = 0; q < ArraySize(raws); q++) sm += raws[q]; k = sm / H1_KS;
               if(ArraySize(ks) >= H1_DS - 1) { double sd = k; for(int q = 0; q < ArraySize(ks); q++) sd += ks[q]; d = sd / H1_DS; }
            }
         }
         double z = k; int now = H1State(st, z, zp, k, kp, d, dp);
         lRaw = raw; lK = k; lD = d; lZ = z; lSt = now; rtSt[i] = now;
      }
   }
   bool h1RT = H1Realtime;
   // 2. VWAP + Bias
   double vw[], vu[], vd[]; ArrayResize(vw, n); ArrayResize(vu, n); ArrayResize(vd, n);
   {
      double sV = 0, sPV = 0, sP2V = 0; long key = -1;
      for(int i = 0; i < n; i++)
      {
         long k = SessDay((long)b.T[i] + off);
         if(k != key) { key = k; sV = 0; sPV = 0; sP2V = 0; }
         double src = (b.H[i] + b.L[i] + b.C[i]) / 3, vol = b.V[i] > 0 ? b.V[i] : 1;
         sV += vol; sPV += src * vol; sP2V += src * src * vol;
         double m = sPV / sV, sd = MathSqrt(MathMax(sP2V / sV - m * m, 0));
         vw[i] = m; vu[i] = m + BandMult * sd; vd[i] = m - BandMult * sd;
      }
   }
   int bias[]; ArrayResize(bias, n); int vb = 0;
   for(int i = 0; i < n; i++)
   {
      double a = m15a[i], bb = m15b[i], c = b.C[i];
      bool above = PriceVsEma == PVE_FAST ? (!isna(a) && c > a) : PriceVsEma == PVE_SLOW ? (!isna(bb) && c > bb) : (!isna(a) && !isna(bb) && c > a && c > bb);
      bool below = PriceVsEma == PVE_FAST ? (!isna(a) && c < a) : PriceVsEma == PVE_SLOW ? (!isna(bb) && c < bb) : (!isna(a) && !isna(bb) && c < a && c < bb);
      if(above && c > vw[i]) vb = 1; else if(below && c < vw[i]) vb = -1;
      else if(vb == 1 && c < vd[i]) vb = 0; else if(vb == -1 && c > vu[i]) vb = 0;
      bias[i] = vb;
   }
   // 2.5 Dow
   double cTr[], xTr[];
   DowTrend(b, cTr);
   if(PeriodSeconds(DowTF) > PeriodSeconds(PERIOD_M5))
   {
      BarSet x; if(!LoadBars(sym, DowTF, BARS_HTF, x)) return -1;
      double tt[]; DowTrend(x, tt); MapHTF(b.T, x.T, tt, xTr);
   }
   else ArrayCopy(xTr, cTr);
   // 3-5. M5
   double stt[], m5K[]; STOCH(b.C, b.H, b.L, StK, stt); SMA(stt, ST_KS, m5K);
   double ef[], es[], mac[], sig[], mh[]; EMA(b.C, M_FAST, ef); EMA(b.C, M_SLOW, es); ArrayResize(mac, n);
   for(int i = 0; i < n; i++) mac[i] = (isna(ef[i]) || isna(es[i])) ? NA : ef[i] - es[i];
   EMA(mac, M_SIG, sig); ArrayResize(mh, n);
   for(int i = 0; i < n; i++) mh[i] = (isna(mac[i]) || isna(sig[i])) ? NA : mac[i] - sig[i];

   int lastOS = -1, lastOB = -1, lS = 0, sS = 0, lSB = -1, sSB = -1;
   bool lz[], sz[], mwL[], mwS[], le[], se[];
   ArrayResize(lz, n); ArrayResize(sz, n); ArrayResize(mwL, n); ArrayResize(mwS, n); ArrayResize(le, n); ArrayResize(se, n);
   for(int i = 0; i < n; i++)
   {
      int h1s = (int)(h1RT ? rtSt[i] : (isna(h1c[i]) ? 0 : h1c[i]));
      bool tdiL = !UseTdiFilter || (!isna(tdiF[i]) && !isna(tdiS[i]) && tdiF[i] > tdiS[i]);
      bool tdiS_ = !UseTdiFilter || (!isna(tdiF[i]) && !isna(tdiS[i]) && tdiF[i] < tdiS[i]);
      bool stL = !UseH1StochFilter || h1s == 1, stS = !UseH1StochFilter || h1s == -1;
      bool emL = !UseEmaFilter || (!isna(m15a[i]) && !isna(m15b[i]) && m15a[i] > m15b[i]);
      bool emS = !UseEmaFilter || (!isna(m15a[i]) && !isna(m15b[i]) && m15a[i] < m15b[i]);
      bool vwL = !UseVwapBias || bias[i] == 1, vwS = !UseVwapBias || bias[i] == -1;
      bool dwL = !UseDowFilter || (xTr[i] == 1 && (!UseDowTF2 || cTr[i] == 1));
      bool dwS = !UseDowFilter || (xTr[i] == -1 && (!UseDowTF2 || cTr[i] == -1));
      bool longT = tdiL && stL && emL && vwL && dwL, shortT = tdiS_ && stS && emS && vwS && dwS;
      if(!isna(m5K[i]) && m5K[i] <= StOS) lastOS = i;
      if(!isna(m5K[i]) && m5K[i] >= StOB) lastOB = i;
      bool os = lastOS >= 0 && i - lastOS <= StValid, ob = lastOB >= 0 && i - lastOB <= StValid;
      bool wkL = i > 0 && !isna(mh[i]) && !isna(mh[i - 1]) && mh[i] < 0 && mh[i] > mh[i - 1];
      bool wkS = i > 0 && !isna(mh[i]) && !isna(mh[i - 1]) && mh[i] > 0 && mh[i] < mh[i - 1];
      bool tVW = Touch(b, i, vw[i], VwTol), tUp = Touch(b, i, vu[i], VwTol), tDn = Touch(b, i, vd[i], VwTol);
      bool zL = tUp || tVW || tDn, zS = tDn || tVW || tUp;
      bool t14 = Touch(b, i, m15a[i], PbTol), t60 = Touch(b, i, m15b[i], PbTol);
      bool btw = !isna(m15a[i]) && !isna(m15b[i]) && b.H[i] >= MathMin(m15a[i], m15b[i]) * (1 - PbTol / 100) && b.L[i] <= MathMax(m15a[i], m15b[i]) * (1 + PbTol / 100);
      bool tE = ZoneSource == ZONE_EMA_BTW ? btw : ZoneSource == ZONE_EMA ? t14 : ZoneSource == ZONE_EMA60 ? t60 : (t14 || t60);
      bool pbL = ZoneSource == ZONE_VWAP ? zL : ZoneSource == ZONE_ANY ? (zL || tE) : tE;
      bool pbS = ZoneSource == ZONE_VWAP ? zS : ZoneSource == ZONE_ANY ? (zS || tE) : tE;
      bool bPA = false, sPA = false;
      if(i >= 2)
      {
         double O0 = b.O[i], C0 = b.C[i], O1 = b.O[i - 1], C1 = b.C[i - 1], O2 = b.O[i - 2], C2 = b.C[i - 2];
         bool bE = C0 > O0 && C1 < O1 && O0 <= C1 && C0 >= O1, sE = C0 < O0 && C1 > O1 && O0 >= C1 && C0 <= O1;
         double rg = b.H[i - 1] - b.L[i - 1], bd = MathAbs(C1 - O1);
         bool ms = C2 < O2 && rg > 0 && bd <= rg * STAR_RATIO && C0 > O0 && C0 > (O2 + C2) / 2;
         bool es2 = C2 > O2 && rg > 0 && bd <= rg * STAR_RATIO && C0 < O0 && C0 < (O2 + C2) / 2;
         bPA = bE || ms; sPA = sE || es2;
      }
      bool lzz = longT && pbL && os, szz = shortT && pbS && ob;
      lz[i] = lzz; sz[i] = szz; mwL[i] = lzz && wkL; mwS[i] = szz && wkS;
      if(!longT) { lS = 0; lSB = -1; }
      if(lS == 0 && lzz) { lS = 1; lSB = i; }
      if(lS == 1 && wkL) { lS = 2; lSB = i; }
      if(!shortT) { sS = 0; sSB = -1; }
      if(sS == 0 && szz) { sS = 1; sSB = i; }
      if(sS == 1 && wkS) { sS = 2; sSB = i; }
      bool conf = i < n - 1;
      bool lE = conf && lS == 2 && bPA && longT, sE2 = conf && sS == 2 && sPA && shortT;
      le[i] = lE; se[i] = sE2;
      if(lE) { lS = 0; lSB = -1; }
      if(sE2) { sS = 0; sSB = -1; }
      if(lS > 0 && lSB >= 0 && i - lSB > MAX_WAIT) { lS = 0; lSB = -1; }
      if(sS > 0 && sSB >= 0 && i - sSB > MAX_WAIT) { sS = 0; sSB = -1; }
   }
   int i = n - 2, f = 0; px = b.C[i];
   if(lz[i] && !lz[i - 1]) f |= 1;
   if(sz[i] && !sz[i - 1]) f |= 2;
   if(mwL[i] && !mwL[i - 1]) f |= 4;
   if(mwS[i] && !mwS[i - 1]) f |= 8;
   if(le[i]) f |= 16;
   if(se[i]) f |= 32;
   return f;
}
bool Touch(const BarSet &b, int i, double lvl, double tol) { return !isna(lvl) && b.H[i] >= lvl * (1 - tol / 100) && b.L[i] <= lvl * (1 + tol / 100); }
void Push(double &a[], double v, int m)
{
   int s = ArraySize(a); ArrayResize(a, s + 1); a[s] = v;
   while(ArraySize(a) > MathMax(m, 0)) ArrayRemove(a, 0, 1);
}

//+------------------------------------------------------------------+
string JsonEsc(string s) { StringReplace(s, "\\", "\\\\"); StringReplace(s, "\"", "\\\""); StringReplace(s, "\n", "\\n"); return s; }
bool Tg(string text)
{
   if(StringLen(TgToken) < 20 || StringLen(TgChatId) < 3) return false;
   string url = "https://api.telegram.org/bot" + TgToken + "/sendMessage";
   string body = "{\"chat_id\":\"" + TgChatId + "\",\"text\":\"" + JsonEsc(text) + "\"}";
   char data[], res[]; string rh;
   StringToCharArray(body, data, 0, WHOLE_ARRAY, CP_UTF8);
   int sz = ArraySize(data); if(sz > 0 && data[sz - 1] == 0) ArrayResize(data, sz - 1);
   ResetLastError();
   int code = WebRequest("POST", url, "Content-Type: application/json\r\n", 8000, data, res, rh);
   if(code == -1)
   {
      if(!g_warned) { Alert("MTFPullbackAlert: ส่ง Telegram ไม่ได้ (error ", GetLastError(), "). ไปที่ Tools > Options > Expert Advisors แล้วเพิ่ม URL: https://api.telegram.org"); g_warned = true; }
      return false;
   }
   if(code >= 300) Print("MTFPullbackAlert: Telegram HTTP ", code, " ", CharArrayToString(res, 0, WHOLE_ARRAY, CP_UTF8));
   return code < 300;
}

int OnInit()
{
   if(StringLen(TgToken) < 20 || StringLen(TgChatId) < 3) { Alert("MTFPullbackAlert: กรุณาใส่ TgToken และ TgChatId"); return INIT_PARAMETERS_INCORRECT; }
   string a[], b[];
   int na = StringSplit(Symbols, ',', a), nb = StringSplit(Names, ',', b);
   if(na <= 0 || na != nb) { Alert("MTFPullbackAlert: จำนวน Symbols กับ Names ต้องเท่ากัน"); return INIT_PARAMETERS_INCORRECT; }
   g_n = na; ArrayResize(g_sym, g_n); ArrayResize(g_name, g_n); ArrayResize(g_last, g_n);
   string list = "";
   for(int i = 0; i < g_n; i++)
   {
      g_sym[i] = Trim(a[i]); g_name[i] = Trim(b[i]); g_last[i] = 0;
      if(!SymbolSelect(g_sym[i], true)) Print("MTFPullbackAlert: ไม่พบสัญลักษณ์ ", g_sym[i]);
      list += (i ? ", " : "") + g_name[i];
   }
   EventSetTimer(5);
   if(SendStartMsg) Tg("✅ MTF Pullback Alert เริ่มทำงานแล้ว\nเฝ้าดู M5: " + list);
   Print("MTFPullbackAlert: เริ่มทำงาน ", list);
   return INIT_SUCCEEDED;
}
void OnDeinit(const int reason) { EventKillTimer(); }
void OnTick() {}

void OnTimer()
{
   for(int i = 0; i < g_n; i++)
   {
      datetime t = iTime(g_sym[i], PERIOD_M5, 0);
      if(t == 0 || t == g_last[i]) continue;
      bool first = g_last[i] == 0;
      double px = 0; int f = Evaluate(g_sym[i], px);
      if(f < 0) continue;              // ข้อมูลยังไม่พร้อม ลองใหม่รอบหน้า
      g_last[i] = t;
      if(first) continue;              // รอบแรกหลังเปิด EA ไม่แจ้งของเก่า
      int dg = (int)SymbolInfoInteger(g_sym[i], SYMBOL_DIGITS);
      datetime bt = (datetime)((long)iTime(g_sym[i], PERIOD_M5, 1) + GmtOffset() + 7 * 3600);
      string tail = "\nราคาปิด " + DoubleToString(px, dg) + " · แท่ง " + TimeToString(bt, TIME_MINUTES) + " น. (เวลาไทย)";
      string h = g_name[i] + " M5 · ";
      if(AlertZone && (f & 1)) Tg("🟢 " + h + "เข้า L-ZONE (โซน Buy)" + tail);
      if(AlertZone && (f & 2)) Tg("🔴 " + h + "เข้า S-ZONE (โซน Sell)" + tail);
      if(AlertMacd && (f & 4)) Tg("🟩 " + h + "B: MACD อ่อนแรง รอ PA Buy" + tail);
      if(AlertMacd && (f & 8)) Tg("🟥 " + h + "S: MACD อ่อนแรง รอ PA Sell" + tail);
      if(AlertEntry && (f & 16)) Tg("🚀 " + h + "BUY (Pullback + PA ยืนยัน)" + tail);
      if(AlertEntry && (f & 32)) Tg("🔻 " + h + "SELL (Pullback + PA ยืนยัน)" + tail);
   }
}
//+------------------------------------------------------------------+
