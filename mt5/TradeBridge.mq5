//+------------------------------------------------------------------+
//| TradeBridge.mq5  (ขั้นที่ 1: อ่านอย่างเดียว)                         |
//| ส่งข้อมูลบัญชี ออเดอร์ที่เปิดอยู่ และ pending order ขึ้น Firebase       |
//| ให้หน้า "กราฟของฉัน" วาดเส้น Entry / SL / TP / BE บนกราฟ            |
//| EA เวอร์ชันนี้ไม่เปิด ไม่ปิด และไม่แก้ไขออเดอร์ใด ๆ ทั้งสิ้น            |
//| ข้อมูลเก็บที่ users/<UID>/trade ซึ่งอ่านได้เฉพาะบัญชี Google ของคุณ    |
//+------------------------------------------------------------------+
#property copyright "My Charts"
#property version   "1.00"
#property strict

enum ENUM_BE { BE_OFF = 0, BE_POINTS = 1, BE_RRR = 2 };

input string DbUrl     = "https://my-charts-22d62-default-rtdb.asia-southeast1.firebasedatabase.app"; // Firebase Realtime Database URL
input string DbSecret  = "";               // Database secret (เก็บไว้ในเครื่องนี้เท่านั้น)
input string Uid       = "";               // UID ของบัญชี Google (คัดลอกจากเว็บ: ปุ่ม ซิงก์)
input string Symbols   = "US30m,USTECm,XAUUSDm"; // ชื่อสัญลักษณ์ใน MT5 คั่นด้วย ,
input string Names     = "US30,USTEC,XAUUSD";    // ชื่อบนเว็บ เรียงตรงกับ Symbols
input int    SendMs    = 1000;             // ส่งข้อมูลทุกกี่มิลลิวินาที (เมื่อมีการเปลี่ยนแปลง)

input group "เส้น BE trigger (ตั้งให้ตรงกับ TM5 Trade Manager)"
input ENUM_BE BeMode   = BE_RRR;           // Auto Break Even ของ TM5
input double  BeRR     = 0.5;              // BE Risk Reward Ratio
input int     BePoints = 200;              // BE Points (not pips)

string g_sym[], g_name[];
string g_last = "";
uint   g_lastSend = 0;
bool   g_warned = false;

//+------------------------------------------------------------------+
int OnInit()
{
   if(StringLen(DbSecret) < 10)  { Alert("TradeBridge: กรุณาใส่ DbSecret"); return INIT_PARAMETERS_INCORRECT; }
   if(StringLen(Uid) < 10)       { Alert("TradeBridge: กรุณาใส่ Uid (ดูได้จากเว็บ ปุ่ม ซิงก์)"); return INIT_PARAMETERS_INCORRECT; }
   string a[], b[];
   int na = StringSplit(Symbols, ',', a), nb = StringSplit(Names, ',', b);
   if(na != nb) { Alert("TradeBridge: จำนวน Symbols กับ Names ต้องเท่ากัน"); return INIT_PARAMETERS_INCORRECT; }
   ArrayResize(g_sym, na); ArrayResize(g_name, na);
   for(int i = 0; i < na; i++) { g_sym[i] = Trim(a[i]); g_name[i] = Trim(b[i]); }
   EventSetMillisecondTimer(MathMax(SendMs, 500));
   Print("TradeBridge: เริ่มส่งข้อมูลบัญชี ", AccountInfoInteger(ACCOUNT_LOGIN), " (อ่านอย่างเดียว)");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   // บอกเว็บว่า EA หยุดแล้ว (เส้นออเดอร์จะซ่อน)
   Send("PATCH", "users/" + Uid + "/trade", "{\"off\":true}");
}

void OnTick() {}

//+------------------------------------------------------------------+
void OnTimer()
{
   string body = Build();
   uint now = GetTickCount();
   if(body == g_last && now - g_lastSend < 30000) return;     // ไม่เปลี่ยน -> ส่ง heartbeat ทุก 30 วิ
   string full = "{\"t\":" + IntegerToString((long)TimeGMT()) + ",\"off\":false," + StringSubstr(body, 1);
   if(Send("PUT", "users/" + Uid + "/trade", full)) { g_last = body; g_lastSend = now; }
}

//+------------------------------------------------------------------+
string NameOf(string sym)
{
   for(int i = 0; i < ArraySize(g_sym); i++) if(g_sym[i] == sym) return g_name[i];
   return sym;
}

string Q(string s) { StringReplace(s, "\\", "\\\\"); StringReplace(s, "\"", "\\\""); return "\"" + s + "\""; }
string D(double v, int dig) { return DoubleToString(v, dig); }
string Trim(string s) { StringTrimLeft(s); StringTrimRight(s); return s; }

double Money(ENUM_ORDER_TYPE t, string sym, double vol, double from, double to)
{
   if(to <= 0) return 0;
   double p = 0;
   if(!OrderCalcProfit(t, sym, vol, from, to, p)) return 0;
   return p;
}

double BeTrigger(bool buy, double open, double sl, string sym)
{
   if(BeMode == BE_OFF) return 0;
   bool behind = (sl == 0) || (buy ? sl < open : sl > open);
   if(!behind) return 0;
   double pt = SymbolInfoDouble(sym, SYMBOL_POINT);
   double trig = (BeMode == BE_POINTS) ? BePoints * pt : (sl > 0 ? BeRR * MathAbs(open - sl) : 0);
   if(trig <= 0) return 0;
   return buy ? open + trig : open - trig;
}

string Build()
{
   string cur = AccountInfoString(ACCOUNT_CURRENCY);
   string s = "{\"acct\":{\"bal\":" + D(AccountInfoDouble(ACCOUNT_BALANCE), 2) +
              ",\"eq\":" + D(AccountInfoDouble(ACCOUNT_EQUITY), 2) +
              ",\"mg\":" + D(AccountInfoDouble(ACCOUNT_MARGIN), 2) +
              ",\"free\":" + D(AccountInfoDouble(ACCOUNT_MARGIN_FREE), 2) +
              ",\"cur\":" + Q(cur) +
              ",\"srv\":" + Q(AccountInfoString(ACCOUNT_SERVER)) +
              ",\"demo\":" + (AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_REAL ? "false" : "true") + "},";

   // --- positions
   s += "\"pos\":[";
   int n = 0;
   for(int i = 0; i < PositionsTotal(); i++)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      string sym = PositionGetString(POSITION_SYMBOL);
      int    dig = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
      bool   buy = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
      double vol = PositionGetDouble(POSITION_VOLUME), op = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
      ENUM_ORDER_TYPE ot = buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
      s += (n++ ? "," : "") + "{\"k\":" + IntegerToString((long)tk) + ",\"s\":" + Q(NameOf(sym)) + ",\"b\":" + (buy ? "1" : "0") +
           ",\"v\":" + D(vol, 2) + ",\"o\":" + D(op, dig) + ",\"sl\":" + D(sl, dig) + ",\"tp\":" + D(tp, dig) +
           ",\"pl\":" + D(PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP), 2) +
           ",\"slm\":" + D(Money(ot, sym, vol, op, sl), 2) + ",\"tpm\":" + D(Money(ot, sym, vol, op, tp), 2) +
           ",\"be\":" + D(BeTrigger(buy, op, sl, sym), dig) +
           ",\"tm\":" + IntegerToString((long)PositionGetInteger(POSITION_TIME)) +
           ",\"mg\":" + IntegerToString(PositionGetInteger(POSITION_MAGIC)) + ",\"c\":" + Q(PositionGetString(POSITION_COMMENT)) + "}";
   }
   s += "],\"ord\":[";

   // --- pending orders
   n = 0;
   for(int i = 0; i < OrdersTotal(); i++)
   {
      ulong tk = OrderGetTicket(i);
      if(tk == 0) continue;
      string sym = OrderGetString(ORDER_SYMBOL);
      int    dig = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
      ENUM_ORDER_TYPE ty = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      bool   buy = (ty == ORDER_TYPE_BUY_LIMIT || ty == ORDER_TYPE_BUY_STOP || ty == ORDER_TYPE_BUY_STOP_LIMIT);
      string tn  = (ty == ORDER_TYPE_BUY_LIMIT) ? "BUY LIMIT" : (ty == ORDER_TYPE_BUY_STOP) ? "BUY STOP" :
                   (ty == ORDER_TYPE_SELL_LIMIT) ? "SELL LIMIT" : (ty == ORDER_TYPE_SELL_STOP) ? "SELL STOP" : "PENDING";
      double vol = OrderGetDouble(ORDER_VOLUME_CURRENT), op = OrderGetDouble(ORDER_PRICE_OPEN);
      double sl = OrderGetDouble(ORDER_SL), tp = OrderGetDouble(ORDER_TP);
      ENUM_ORDER_TYPE ot = buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
      s += (n++ ? "," : "") + "{\"k\":" + IntegerToString((long)tk) + ",\"s\":" + Q(NameOf(sym)) + ",\"b\":" + (buy ? "1" : "0") +
           ",\"ty\":" + Q(tn) + ",\"v\":" + D(vol, 2) + ",\"o\":" + D(op, dig) + ",\"sl\":" + D(sl, dig) + ",\"tp\":" + D(tp, dig) +
           ",\"slm\":" + D(Money(ot, sym, vol, op, sl), 2) + ",\"tpm\":" + D(Money(ot, sym, vol, op, tp), 2) + "}";
   }
   s += "]}";
   return s;
}

//+------------------------------------------------------------------+
bool Send(string method, string path, string body)
{
   string url = DbUrl + "/" + path + ".json?auth=" + DbSecret;
   string headers = "Content-Type: application/json\r\nX-HTTP-Method-Override: " + method + "\r\n";
   char data[], res[];
   string rh;
   int nb = StringToCharArray(body, data, 0, WHOLE_ARRAY, CP_UTF8);
   if(nb > 0 && data[nb - 1] == 0) ArrayResize(data, nb - 1);   // ตัด \0 ท้ายสตริง
   ResetLastError();
   int code = WebRequest("POST", url, headers, 5000, data, res, rh);
   if(code == -1)
   {
      if(!g_warned)
      {
         Alert("TradeBridge: ส่งข้อมูลไม่ได้ (error ", GetLastError(),
               "). ไปที่ Tools > Options > Expert Advisors ติ๊ก Allow WebRequest แล้วเพิ่ม URL: ", DbUrl);
         g_warned = true;
      }
      return false;
   }
   if(code >= 300) { Print("TradeBridge: HTTP ", code, " ", CharArrayToString(res)); return false; }
   return true;
}
//+------------------------------------------------------------------+
