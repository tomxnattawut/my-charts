//+------------------------------------------------------------------+
//| ChartBridge.mq5                                                   |
//| ส่งราคาจาก MT5 (เช่น US30, USTEC บน Exness) ขึ้น Firebase          |
//| เพื่อให้หน้า "กราฟของฉัน" แสดงกราฟได้ทั้งบนคอมและมือถือ            |
//| EA นี้ไม่เปิดหรือปิดออเดอร์ใด ๆ ทั้งสิ้น อ่านราคาอย่างเดียว          |
//+------------------------------------------------------------------+
#property copyright "My Charts"
#property version   "1.02"
#property strict

input string DbUrl      = "https://YOUR-PROJECT-default-rtdb.asia-southeast1.firebasedatabase.app"; // Firebase Realtime Database URL
input string DbSecret   = "";                 // Database secret (เก็บไว้ในเครื่องนี้เท่านั้น)
input string Symbols    = "US30m,USTECm";     // ชื่อสัญลักษณ์ใน MT5 คั่นด้วย ,
input string Names      = "US30,USTEC";       // ชื่อที่จะแสดงในหน้าเว็บ เรียงตรงกับ Symbols
input int    BarsToSend = 2000;               // จำนวนแท่งย้อนหลังต่อ timeframe
input int    TickMs     = 1000;               // ส่งราคาทุกกี่มิลลิวินาที

string          g_sym[], g_name[];
int             g_dig[];
double          g_last[];
datetime        g_bar[][6];
ENUM_TIMEFRAMES g_tf[6]  = {PERIOD_M1, PERIOD_M5, PERIOD_M15, PERIOD_H1, PERIOD_H4, PERIOD_D1};
string          g_tfk[6] = {"1m", "5m", "15m", "1h", "4h", "1d"};
int             g_n = 0, g_beat = 0;
bool            g_warned = false;

//+------------------------------------------------------------------+
int OnInit()
{
   if(StringLen(DbSecret) < 10 || StringFind(DbUrl, "YOUR-PROJECT") >= 0)
   {
      Alert("ChartBridge: กรุณาใส่ DbUrl และ DbSecret ในหน้าตั้งค่า EA");
      return INIT_PARAMETERS_INCORRECT;
   }
   string a[], b[];
   int na = StringSplit(Symbols, ',', a), nb = StringSplit(Names, ',', b);
   if(na <= 0 || na != nb)
   {
      Alert("ChartBridge: จำนวน Symbols กับ Names ต้องเท่ากัน");
      return INIT_PARAMETERS_INCORRECT;
   }
   g_n = na;
   ArrayResize(g_sym, g_n); ArrayResize(g_name, g_n); ArrayResize(g_dig, g_n);
   ArrayResize(g_last, g_n); ArrayResize(g_bar, g_n);
   string list = "[";
   for(int i = 0; i < g_n; i++)
   {
      g_sym[i]  = Trim(a[i]);
      g_name[i] = SafeKey(Trim(b[i]));
      if(!SymbolSelect(g_sym[i], true))
         Print("ChartBridge: ไม่พบสัญลักษณ์ ", g_sym[i], " ใน Market Watch");
      g_dig[i]  = (int)SymbolInfoInteger(g_sym[i], SYMBOL_DIGITS);
      g_last[i] = 0;
      for(int k = 0; k < 6; k++) g_bar[i][k] = 0;
      list += (i ? "," : "") + "\"" + g_name[i] + "\"";
   }
   list += "]";
   Send("PUT", "mt5/list", list);
   EventSetMillisecondTimer(MathMax(TickMs, 250));
   Print("ChartBridge: เริ่มส่งราคา ", g_n, " สัญลักษณ์");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason) { EventKillTimer(); }
void OnTick() {}

//+------------------------------------------------------------------+
void OnTimer()
{
   long off = GmtOffset();

   // 1) ราคาล่าสุดของทุกสัญลักษณ์ ส่งรวมในครั้งเดียว
   string body = "{";
   bool any = false;
   for(int i = 0; i < g_n; i++)
   {
      MqlTick t;
      if(!SymbolInfoTick(g_sym[i], t) || t.bid <= 0) continue;
      if(t.bid == g_last[i]) continue;
      g_last[i] = t.bid;
      double o = iOpen(g_sym[i], PERIOD_D1, 0);
      body += (any ? "," : "") + "\"" + g_name[i] + "\":{\"p\":" + Num(t.bid, g_dig[i]) +
              ",\"o\":" + Num(o, g_dig[i]) + ",\"t\":" + IntegerToString((long)t.time + off) + "}";
      any = true;
   }
   body += "}";
   if(any) Send("PATCH", "mt5/ticks", body);

   // 2) ส่งแท่งเทียนย้อนหลังใหม่ทุกครั้งที่มีแท่งใหม่
   for(int i = 0; i < g_n; i++)
      for(int k = 0; k < 6; k++)
      {
         datetime bt = iTime(g_sym[i], g_tf[k], 0);
         if(bt == 0 || bt == g_bar[i][k]) continue;
         if(SendBars(i, k, off)) g_bar[i][k] = bt;
      }

   // 3) สัญญาณว่า EA ยังทำงานอยู่ ทุกประมาณ 30 วินาที
   if(g_beat++ % MathMax(1, 30000 / MathMax(TickMs, 250)) == 0)
      Send("PUT", "mt5/hb", IntegerToString((long)TimeGMT()));
}

//+------------------------------------------------------------------+
bool SendBars(int i, int k, long off)
{
   MqlRates r[];
   int n = CopyRates(g_sym[i], g_tf[k], 0, BarsToSend, r);
   if(n <= 0) return false;
   string b = "[";
   for(int j = 0; j < n; j++)
      b += (j ? "," : "") + "[" + IntegerToString((long)r[j].time + off) + "," + Num(r[j].open, g_dig[i]) + "," +
           Num(r[j].high, g_dig[i]) + "," + Num(r[j].low, g_dig[i]) + "," + Num(r[j].close, g_dig[i]) + "," +
           IntegerToString((long)r[j].tick_volume) + "]";
   b += "]";
   return Send("PUT", "mt5/bars/" + g_name[i] + "/" + g_tfk[k], b);
}

// เวลาเซิร์ฟเวอร์ -> UTC (ปัดเป็นช่วง 15 นาที)
long GmtOffset()
{
   double d = (double)(TimeGMT() - TimeTradeServer());
   return (long)(MathRound(d / 900.0) * 900.0);
}

string Num(double v, int dig) { return DoubleToString(v, dig); }

string Trim(string s) { StringTrimLeft(s); StringTrimRight(s); return s; }

string SafeKey(string s)
{
   string bad[] = {".", "#", "$", "[", "]", "/"};
   for(int i = 0; i < ArraySize(bad); i++) StringReplace(s, bad[i], "_");
   return s;
}

//+------------------------------------------------------------------+
bool Send(string method, string path, string body)
{
   string url = DbUrl + "/" + path + ".json?auth=" + DbSecret;
   string headers = "Content-Type: application/json\r\nX-HTTP-Method-Override: " + method + "\r\n";
   char data[], res[];
   string rh;
   StringToCharArray(body, data, 0, StringLen(body), CP_UTF8);
   ResetLastError();
   int code = WebRequest("POST", url, headers, 5000, data, res, rh);
   if(code == -1)
   {
      if(!g_warned)
      {
         Alert("ChartBridge: ส่งข้อมูลไม่ได้ (error ", GetLastError(),
               "). ไปที่ Tools > Options > Expert Advisors ติ๊ก Allow WebRequest แล้วเพิ่ม URL: ", DbUrl);
         g_warned = true;
      }
      return false;
   }
   if(code >= 300)
   {
      Print("ChartBridge: HTTP ", code, " ", CharArrayToString(res));
      return false;
   }
   return true;
}
//+------------------------------------------------------------------+
