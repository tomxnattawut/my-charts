//+------------------------------------------------------------------+
//| TradeBridge.mq5  v2.00                                            |
//| 1) ส่งข้อมูลบัญชี / ออเดอร์ / pending ขึ้น Firebase ให้เว็บวาดบนกราฟ   |
//| 2) รับคำสั่งเทรดจากเว็บ "กราฟของฉัน" (เฉพาะเมื่อ AllowTrading = true)  |
//|    เปิดออเดอร์ด้วยสูตรเดียวกับ TM5 Trade Manager (magic / comment เดิม) |
//|    แล้วให้ TM5 ดูแล Auto BE / Trailing / Split group ต่อ                |
//| คำสั่งอยู่ที่ users/<UID>/cmd ซึ่งเขียนได้เฉพาะบัญชี Google ของคุณ       |
//+------------------------------------------------------------------+
#property copyright "My Charts"
#property version   "2.06"
#property strict

#include <Trade\Trade.mqh>

enum ENUM_BE    { BE_OFF = 0, BE_POINTS = 1, BE_RRR = 2 };
enum ENUM_RBASE { RB_BALANCE = 0, RB_EQUITY = 1, RB_FREEMARGIN = 2 };

input group "====== การเชื่อมต่อ ======"
input string DbUrl     = "https://my-charts-22d62-default-rtdb.asia-southeast1.firebasedatabase.app"; // Firebase Realtime Database URL
input string DbSecret  = "";               // Database secret (เก็บไว้ในเครื่องนี้เท่านั้น)
input string Uid       = "";               // UID ของบัญชี Google (คัดลอกจากเว็บ: ปุ่ม ซิงก์)
input string Symbols   = "US30,USTEC,XAUUSD"; // ชื่อสัญลักษณ์ใน MT5 คั่นด้วย ,
input string Names     = "US30,USTEC,XAUUSD"; // ชื่อบนเว็บ เรียงตรงกับ Symbols
input int    SendMs    = 1000;             // รอบส่งข้อมูล / อ่านคำสั่ง (มิลลิวินาที)

input group "====== รับคำสั่งเทรดจากเว็บ (ด่านกันพลาด) ======"
input bool   AllowTrading   = false;       // อนุญาตให้เว็บส่งคำสั่งเทรด (false = อ่านอย่างเดียว)
input double MaxLot         = 1.0;         // lot สูงสุดต่อคำสั่ง (รวมทุกไม้ของคำสั่งนั้น)
input int    MaxOrdersPerDay= 20;          // จำนวนคำสั่งเปิดออเดอร์สูงสุดต่อวัน
input int    MaxAgeSec      = 15;          // ทิ้งคำสั่งที่เก่ากว่า N วินาที
input double MaxRiskPercent = 10.0;        // ความเสี่ยงสูงสุดต่อคำสั่ง (% ของฐานคำนวณ)

input group "====== ค่าแบบ TM5 Trade Manager (ตั้งให้ตรงกับ TM5) ======"
input long       Magic       = 20261109;   // Magic Number (เดียวกับ TM5)
input int        Slippage    = 3;          // Slippage Points
input ENUM_RBASE RiskBase    = RB_BALANCE; // Calculate Risk by
input double     TP1RR       = 1.0;        // 2 Targets: TP1 Risk Reward Ratio (0 = ครึ่งทางไป TP2) ให้ตรงกับ TM5
input double     TP2_1       = 50.0;       // 2 Targets: TP1 Lot Percent
input double     TP2_2       = 50.0;       // 2 Targets: TP2 Lot Percent
input double     TP3_1       = 33.0;       // 3 Targets: TP1 Lot Percent
input double     TP3_2       = 33.0;       // 3 Targets: TP2 Lot Percent
input double     TP3_3       = 34.0;       // 3 Targets: TP3 Lot Percent
input double     S2_P1       = 50;         // Split 2: Part 1 % of RISK
input double     S2_P2       = 50;         // Split 2: Part 2 % of RISK
input double     S2_Ret2     = 40;         // Split 2: Part 2 entry = pullback % of SL distance
input double     S3_P1       = 30;         // Split 3: Part 1 % of RISK
input double     S3_P2       = 35;         // Split 3: Part 2 % of RISK
input double     S3_P3       = 35;         // Split 3: Part 3 % of RISK
input double     S3_Ret2     = 30;         // Split 3: Part 2 pullback % of SL distance
input double     S3_Ret3     = 60;         // Split 3: Part 3 pullback % of SL distance
input ENUM_BE    BeMode      = BE_RRR;     // Auto Break Even ของ TM5 (ใช้วาดเส้น BE trigger)
input double     BeRR        = 0.7;        // BE Risk Reward Ratio
input int        BePoints    = 200;        // BE Points (not pips)
input int        BeExtra     = 2;          // Stop Loss Additional Points (ปุ่ม BE)

CTrade trade;
string g_sym[], g_name[];
string g_last = "";
uint   g_lastSend = 0;
bool   g_warned = false;
string g_done[];                 // id คำสั่งที่ทำไปแล้ว (กันทำซ้ำ)
int    g_dayCount = 0;
int    g_day = 0;
bool   g_quiet = false;
double g_inst = 0;                // รหัสของตัวที่ทำงานอยู่ (กันติด EA ซ้ำหลายกราฟ)
#define TB_LOCK "TradeBridge_active"

//+------------------------------------------------------------------+
int OnInit()
{
   if(StringLen(DbSecret) < 10)  { Alert("TradeBridge: กรุณาใส่ DbSecret"); return INIT_PARAMETERS_INCORRECT; }
   if(StringLen(Uid) < 10)       { Alert("TradeBridge: กรุณาใส่ Uid (ดูได้จากเว็บ ปุ่ม ซิงก์)"); return INIT_PARAMETERS_INCORRECT; }
   string a[], b[];
   int na = StringSplit(Symbols, ',', a), nb = StringSplit(Names, ',', b);
   if(na != nb || na <= 0) { Alert("TradeBridge: จำนวน Symbols กับ Names ต้องเท่ากัน"); return INIT_PARAMETERS_INCORRECT; }
   ArrayResize(g_sym, na); ArrayResize(g_name, na);
   for(int i = 0; i < na; i++) { g_sym[i] = RealName(Trim(a[i])); g_name[i] = Trim(b[i]); SymbolSelect(g_sym[i], true); }
   // ติดได้ตัวเดียวต่อ MT5: ถ้ามีตัวอื่นทำงานอยู่ (อัปเดตภายใน 10 วินาที) ตัวนี้จะไม่ทำงาน กันคำสั่งถูกทำซ้ำ
   if(GlobalVariableCheck(TB_LOCK) && TimeLocal() - GlobalVariableTime(TB_LOCK) < 10)
   { Alert("TradeBridge: ติดอยู่แล้วบนกราฟอื่น ใช้ได้ตัวเดียวต่อ MT5 — ตัวนี้ (", _Symbol, ") จะไม่ทำงาน"); return INIT_FAILED; }
   g_inst = (double)(GetTickCount() % 1000000 + 1);
   GlobalVariableSet(TB_LOCK, g_inst);
   trade.SetExpertMagicNumber(Magic);
   trade.SetDeviationInPoints(Slippage);
   EventSetMillisecondTimer(MathMax(SendMs, 500));
   Print("TradeBridge v2: บัญชี ", AccountInfoInteger(ACCOUNT_LOGIN), AllowTrading ? " | รับคำสั่งเทรดจากเว็บ: เปิด" : " | อ่านอย่างเดียว");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   if(g_inst > 0 && GlobalVariableCheck(TB_LOCK) && GlobalVariableGet(TB_LOCK) == g_inst)
   {
      GlobalVariableDel(TB_LOCK);
      g_quiet = true;                                    // ตอนปิด MT5 การส่งอาจล้มเหลว (HTTP 1003) ไม่ต้องแจ้ง
      Send("PATCH", "users/" + Uid + "/trade", "{\"off\":true}");
   }
}

void OnTick() {}

void OnTimer()
{
   if(GlobalVariableCheck(TB_LOCK) && GlobalVariableGet(TB_LOCK) != g_inst) return;   // มีตัวอื่นรับช่วงแล้ว
   GlobalVariableSet(TB_LOCK, g_inst);
   if(AllowTrading) ProcessCommands();
   string body = Build();
   uint now = GetTickCount();
   if(body == g_last && now - g_lastSend < 30000) return;
   string full = "{\"t\":" + IntegerToString((long)TimeGMT()) + ",\"off\":false," + StringSubstr(body, 1);
   if(Send("PUT", "users/" + Uid + "/trade", full)) { g_last = body; g_lastSend = now; }
}

//+------------------------------------------------------------------+
//| helpers                                                          |
//+------------------------------------------------------------------+
string Trim(string s) { StringTrimLeft(s); StringTrimRight(s); return s; }
string Q(string s) { StringReplace(s, "\\", "\\\\"); StringReplace(s, "\"", "\\\""); return "\"" + s + "\""; }
string D(double v, int dig) { return DoubleToString(v, dig); }

bool Same(string a, string b) { return StringCompare(a, b, false) == 0; }   // ไม่สนตัวพิมพ์เล็ก/ใหญ่ (ustec = USTEC)
// หาชื่อจริงของสัญลักษณ์ในบัญชีนี้ (บางบัญชีใช้ตัวพิมพ์เล็ก เช่น ustec)
string RealName(string want)
{
   for(int i = 0; i < SymbolsTotal(false); i++) { string n = SymbolName(i, false); if(Same(n, want)) return n; }
   return want;
}
string NameOf(string sym)
{
   for(int i = 0; i < ArraySize(g_sym); i++) if(Same(g_sym[i], sym)) return g_name[i];
   return sym;
}
string SymOf(string name)
{
   for(int i = 0; i < ArraySize(g_name); i++) if(Same(g_name[i], name)) return g_sym[i];
   return "";
}
bool Allowed(string sym)
{
   for(int i = 0; i < ArraySize(g_sym); i++) if(Same(g_sym[i], sym)) return true;
   return false;
}

double NormP(string sym, double p)
{
   double ts = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   if(ts > 0) p = MathRound(p / ts) * ts;
   return NormalizeDouble(p, (int)SymbolInfoInteger(sym, SYMBOL_DIGITS));
}
int LotDig(string sym)
{
   double st = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);
   if(st <= 0) return 2;
   return (int)MathMax(0, -MathFloor(MathLog10(st) + 1e-9));
}
double NormLot(string sym, double v)
{
   double st = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP), mx = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
   if(st <= 0) st = 0.01;
   v = MathFloor(v / st + 1e-7) * st;
   if(v > mx) v = mx;
   return NormalizeDouble(v, LotDig(sym));
}
double BaseValue()
{
   if(RiskBase == RB_EQUITY)     return AccountInfoDouble(ACCOUNT_EQUITY);
   if(RiskBase == RB_FREEMARGIN) return AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   return AccountInfoDouble(ACCOUNT_BALANCE);
}
double LossPerLot(string sym, double entry, double sl)      // สูตรเดียวกับ TM5
{
   if(entry == sl) return 0;
   ENUM_ORDER_TYPE t = (sl < entry) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   double p = 0;
   if(OrderCalcProfit(t, sym, 1.0, entry, sl, p) && p < 0) return -p;
   double ts = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   double tv = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tv <= 0) tv = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE);
   if(ts <= 0) return 0;
   return MathAbs(entry - sl) / ts * tv;
}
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
bool IsHedging() { return AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING; }

//+------------------------------------------------------------------+
//| ข้อมูลที่ส่งให้เว็บ                                                  |
//+------------------------------------------------------------------+
string Build()
{
   string s = "{\"acct\":{\"bal\":" + D(AccountInfoDouble(ACCOUNT_BALANCE), 2) +
              ",\"eq\":" + D(AccountInfoDouble(ACCOUNT_EQUITY), 2) +
              ",\"mg\":" + D(AccountInfoDouble(ACCOUNT_MARGIN), 2) +
              ",\"free\":" + D(AccountInfoDouble(ACCOUNT_MARGIN_FREE), 2) +
              ",\"rb\":" + D(BaseValue(), 2) +
              ",\"cur\":" + Q(AccountInfoString(ACCOUNT_CURRENCY)) +
              ",\"srv\":" + Q(AccountInfoString(ACCOUNT_SERVER)) +
              ",\"demo\":" + (AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_REAL ? "false" : "true") +
              ",\"hedge\":" + (IsHedging() ? "true" : "false") +
              ",\"trade\":" + ((AllowTrading && TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) && MQLInfoInteger(MQL_TRADE_ALLOWED)) ? "true" : "false") +
              ",\"allow\":" + (AllowTrading ? "true" : "false") +
              ",\"maxLot\":" + D(MaxLot, 2) + ",\"maxRisk\":" + D(MaxRiskPercent, 2) +
              ",\"left\":" + IntegerToString(MaxOrdersPerDay - DayCount()) + "},";

   // --- สเปกของสัญลักษณ์ (ให้เว็บคำนวณ lot ล่วงหน้า)
   s += "\"syms\":{";
   for(int i = 0; i < ArraySize(g_sym); i++)
   {
      string sym = g_sym[i];
      double tv = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE_LOSS);
      if(tv <= 0) tv = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE);
      s += (i ? "," : "") + Q(g_name[i]) + ":{\"ts\":" + D(SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE), 8) +
           ",\"tv\":" + D(tv, 6) + ",\"vmin\":" + D(SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN), 2) +
           ",\"vstep\":" + D(SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP), 2) +
           ",\"dig\":" + IntegerToString(SymbolInfoInteger(sym, SYMBOL_DIGITS)) +
           ",\"stp\":" + D(SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL) * SymbolInfoDouble(sym, SYMBOL_POINT), 8) +
           ",\"bid\":" + D(SymbolInfoDouble(sym, SYMBOL_BID), (int)SymbolInfoInteger(sym, SYMBOL_DIGITS)) +
           ",\"ask\":" + D(SymbolInfoDouble(sym, SYMBOL_ASK), (int)SymbolInfoInteger(sym, SYMBOL_DIGITS)) + "}";
   }
   s += "},\"pos\":[";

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
//| JSON parser เล็ก ๆ สำหรับคำสั่ง {"<id>":{"a":"open","s":"US30",...}} |
//+------------------------------------------------------------------+
struct Cmd { string id; string k[]; string v[]; };
int g_p = 0;

ushort Ch(const string &s) { return (g_p < StringLen(s)) ? StringGetCharacter(s, g_p) : 0; }
void SkipWs(const string &s)
{
   while(g_p < StringLen(s))
   {
      ushort c = StringGetCharacter(s, g_p);
      if(c == ' ' || c == '\n' || c == '\r' || c == '\t') g_p++; else break;
   }
}
string PStr(const string &s)
{
   string out = "";
   if(Ch(s) != '"') return out;
   g_p++;
   int n = StringLen(s);
   while(g_p < n)
   {
      ushort c = StringGetCharacter(s, g_p++);
      if(c == '"') break;
      if(c == '\\' && g_p < n)
      {
         ushort e = StringGetCharacter(s, g_p++);
         if(e == 'n') out += "\n"; else if(e == 't') out += "\t";
         else if(e == 'u' && g_p + 4 <= n) { out += ShortToString((ushort)StringToInteger("0x" + StringSubstr(s, g_p, 4))); g_p += 4; }
         else out += ShortToString(e);
      }
      else out += ShortToString(c);
   }
   return out;
}
void SkipVal(const string &s)
{
   int depth = 0, n = StringLen(s);
   bool inStr = false;
   while(g_p < n)
   {
      ushort c = StringGetCharacter(s, g_p++);
      if(inStr) { if(c == '\\') g_p++; else if(c == '"') inStr = false; continue; }
      if(c == '"') inStr = true;
      else if(c == '{' || c == '[') depth++;
      else if(c == '}' || c == ']') { depth--; if(depth <= 0) return; }
   }
}
string PScalar(const string &s)
{
   ushort c = Ch(s);
   if(c == '"') return PStr(s);
   if(c == '{' || c == '[') { SkipVal(s); return ""; }
   int st = g_p, n = StringLen(s);
   while(g_p < n) { c = StringGetCharacter(s, g_p); if(c == ',' || c == '}' || c == ']' || c == ' ' || c == '\n' || c == '\r') break; g_p++; }
   return StringSubstr(s, st, g_p - st);
}
int ParseCmds(const string &s, Cmd &out[])
{
   ArrayResize(out, 0);
   g_p = 0; SkipWs(s);
   if(Ch(s) != '{') return 0;
   g_p++;
   while(g_p < StringLen(s))
   {
      SkipWs(s);
      if(Ch(s) == '}') break;
      if(Ch(s) == ',') { g_p++; continue; }
      string id = PStr(s); SkipWs(s);
      if(Ch(s) != ':') break;
      g_p++; SkipWs(s);
      int m = ArraySize(out); ArrayResize(out, m + 1); out[m].id = id;
      if(Ch(s) != '{') { PScalar(s); continue; }
      g_p++;
      while(g_p < StringLen(s))
      {
         SkipWs(s);
         if(Ch(s) == '}') { g_p++; break; }
         if(Ch(s) == ',') { g_p++; continue; }
         string k = PStr(s); SkipWs(s);
         if(Ch(s) != ':') break;
         g_p++; SkipWs(s);
         string v = PScalar(s);
         int q = ArraySize(out[m].k); ArrayResize(out[m].k, q + 1); ArrayResize(out[m].v, q + 1);
         out[m].k[q] = k; out[m].v[q] = v;
      }
   }
   return ArraySize(out);
}
string G(Cmd &c, string key, string def = "")
{
   for(int i = 0; i < ArraySize(c.k); i++) if(c.k[i] == key) return c.v[i];
   return def;
}
double GD(Cmd &c, string key, double def = 0) { string v = G(c, key, ""); return (v == "" || v == "null") ? def : StringToDouble(v); }

//+------------------------------------------------------------------+
//| อ่าน / ทำคำสั่ง                                                     |
//+------------------------------------------------------------------+
int DayCount()
{
   MqlDateTime t; TimeToStruct(TimeCurrent(), t);
   int d = t.year * 1000 + t.day_of_year;
   if(d != g_day) { g_day = d; g_dayCount = 0; }
   return g_dayCount;
}
bool Done(string id)
{
   for(int i = 0; i < ArraySize(g_done); i++) if(g_done[i] == id) return true;
   return false;
}
void MarkDone(string id)
{
   int n = ArraySize(g_done);
   if(n > 200) { ArrayRemove(g_done, 0, 100); n = ArraySize(g_done); }
   ArrayResize(g_done, n + 1); g_done[n] = id;
}

void ProcessCommands()
{
   string body;
   if(!Get("users/" + Uid + "/cmd", body)) return;
   if(body == "" || body == "null") return;
   Cmd cm[];
   int n = ParseCmds(body, cm);
   for(int i = 0; i < n; i++)
   {
      string id = cm[i].id;
      if(id == "") continue;
      if(!Done(id))
      {
         MarkDone(id);
         string msg = "";
         bool ok = Exec(cm[i], msg);
         Print("TradeBridge: ", ok ? "สำเร็จ " : "ไม่สำเร็จ ", msg);
         Send("PUT", "users/" + Uid + "/res/" + id,
              "{\"ok\":" + (ok ? "true" : "false") + ",\"m\":" + Q(msg) + ",\"a\":" + Q(G(cm[i], "a")) +
              ",\"ref\":" + Q(G(cm[i], "ref")) + ",\"t\":" + IntegerToString((long)TimeGMT()) + "}");
      }
      Send("DELETE", "users/" + Uid + "/cmd/" + id, "");
   }
}

bool Exec(Cmd &c, string &msg)
{
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED))
   { msg = "ปุ่ม Algo Trading ใน MT5 ปิดอยู่"; return false; }
   double ts = GD(c, "t") / 1000.0;
   if(ts <= 0 || MathAbs((double)TimeGMT() - ts) > MaxAgeSec)
   { msg = "คำสั่งเก่าเกิน " + IntegerToString(MaxAgeSec) + " วินาที (ไม่ได้ทำ) ตรวจนาฬิกาคอมให้ตรงด้วย"; return false; }
   string a = G(c, "a");
   if(a == "open")     return DoOpen(c, msg);
   if(a == "close")    return DoClose((ulong)StringToInteger(G(c, "k")), 100, msg);
   if(a == "partial")  return DoClose((ulong)StringToInteger(G(c, "k")), GD(c, "pct", 50), msg);
   if(a == "be")       return DoBE((ulong)StringToInteger(G(c, "k")), msg);
   if(a == "mod")      return DoMod(c, msg);
   if(a == "del")      return DoDel((ulong)StringToInteger(G(c, "k")), msg);
   if(a == "closeall") return DoCloseAll(G(c, "s"), G(c, "f", "all"), msg);
   if(a == "partialall" || a == "beall" || a == "delall") return DoAll(a, G(c, "s"), GD(c, "pct", 50), msg);
   msg = "ไม่รู้จักคำสั่ง " + a;
   return false;
}

//--- ส่งออเดอร์ (ลองชนิด filling อื่นถ้าโบรกเกอร์ไม่รับ) แบบเดียวกับ TM5
bool SendOnce(ENUM_ORDER_TYPE type, string sym, double lot, double price, double sl, double tp, string cmt)
{
   bool r = false;
   switch(type)
   {
      case ORDER_TYPE_BUY:        r = trade.Buy(lot, sym, 0, sl, tp, cmt); break;
      case ORDER_TYPE_SELL:       r = trade.Sell(lot, sym, 0, sl, tp, cmt); break;
      case ORDER_TYPE_BUY_LIMIT:  r = trade.BuyLimit(lot, price, sym, sl, tp, ORDER_TIME_GTC, 0, cmt); break;
      case ORDER_TYPE_BUY_STOP:   r = trade.BuyStop(lot, price, sym, sl, tp, ORDER_TIME_GTC, 0, cmt); break;
      case ORDER_TYPE_SELL_LIMIT: r = trade.SellLimit(lot, price, sym, sl, tp, ORDER_TIME_GTC, 0, cmt); break;
      case ORDER_TYPE_SELL_STOP:  r = trade.SellStop(lot, price, sym, sl, tp, ORDER_TIME_GTC, 0, cmt); break;
      default: break;
   }
   uint rc = trade.ResultRetcode();
   return r && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED || rc == TRADE_RETCODE_DONE_PARTIAL);
}
bool SendOrder(ENUM_ORDER_TYPE type, string sym, double lot, double price, double sl, double tp, string cmt, string &err)
{
   trade.SetTypeFillingBySymbol(sym);
   sl = NormP(sym, sl); tp = NormP(sym, tp); price = NormP(sym, price);
   ENUM_ORDER_TYPE_FILLING fills[3] = {ORDER_FILLING_FOK, ORDER_FILLING_IOC, ORDER_FILLING_RETURN};
   bool ok = SendOnce(type, sym, lot, price, sl, tp, cmt);
   for(int i = 0; !ok && i < 3 && trade.ResultRetcode() == TRADE_RETCODE_INVALID_FILL; i++)
   {
      trade.SetTypeFilling(fills[i]);
      ok = SendOnce(type, sym, lot, price, sl, tp, cmt);
   }
   if(!ok) err = trade.ResultRetcodeDescription() + " (" + IntegerToString(trade.ResultRetcode()) + ")";
   return ok;
}

bool DoOpen(Cmd &c, string &msg)
{
   string name = G(c, "s"), sym = SymOf(name);
   if(sym == "") { msg = "สัญลักษณ์ " + name + " ไม่อยู่ในรายการที่อนุญาต"; return false; }
   if(DayCount() >= MaxOrdersPerDay) { msg = "ครบจำนวนคำสั่งต่อวันแล้ว (" + IntegerToString(MaxOrdersPerDay) + ")"; return false; }
   bool   buy  = G(c, "b") == "1";
   bool   mkt  = G(c, "m") != "pend";
   double sl   = GD(c, "sl"), rr = GD(c, "rr", 1.5);
   int    nTP  = (int)MathMax(1, MathMin(3, GD(c, "n", 1)));
   int    sp   = (int)GD(c, "sp", 0);
   double rk   = GD(c, "rk"), lotWeb = GD(c, "lot");
   bool   pct  = G(c, "rm") == "pct";
   if(sl <= 0) { msg = "ไม่มี SL (ไม่เปิดออเดอร์)"; return false; }
   if(rk <= 0 || rr <= 0) { msg = "ค่าความเสี่ยงหรือ RR ไม่ถูกต้อง"; return false; }
   MqlTick tk;
   if(!SymbolInfoTick(sym, tk) || tk.bid <= 0) { msg = "ไม่มีราคาของ " + sym + " (ตลาดปิด?)"; return false; }
   int    dig   = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   double pt    = SymbolInfoDouble(sym, SYMBOL_POINT);
   double minD  = SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL) * pt;
   double entry = mkt ? (buy ? tk.ask : tk.bid) : NormP(sym, GD(c, "e"));
   sl = NormP(sym, sl);
   if(buy ? sl >= entry : sl <= entry) { msg = "SL อยู่ผิดฝั่งของราคาเข้า (ราคาตอนนี้ " + D(entry, dig) + ")"; return false; }
   if(MathAbs(entry - sl) < minD) { msg = "SL ใกล้ราคาเข้าเกินไป"; return false; }
   double riskMoney = pct ? BaseValue() * rk / 100.0 : rk;
   if(riskMoney > BaseValue() * MaxRiskPercent / 100.0 + 0.01)
   { msg = "ความเสี่ยง " + D(riskMoney, 2) + " เกินเพดาน " + D(MaxRiskPercent, 1) + "% ของบัญชี"; return false; }

   ENUM_ORDER_TYPE type;
   if(mkt) type = buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   else
   {
      if(buy) type = (entry < tk.ask) ? ORDER_TYPE_BUY_LIMIT : ORDER_TYPE_BUY_STOP;
      else    type = (entry > tk.bid) ? ORDER_TYPE_SELL_LIMIT : ORDER_TYPE_SELL_STOP;
      if(MathAbs(entry - (buy ? tk.ask : tk.bid)) < minD) { msg = "ราคารอเข้าใกล้ราคาตลาดเกินไป"; return false; }
   }
   double vmin = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN), vstep = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);

   //--- Split entry (ทยอยเข้าเมื่อราคาย่อ) แบบ TM5: part 1 ตอนนี้, part 2/3 = limit, TP จากราคาเฉลี่ย
   if(sp >= 2)
   {
      if(!IsHedging()) { msg = "Split entry ต้องใช้บัญชีแบบ Hedging"; return false; }
      double pc[3] = {0, 0, 0}, rt[3] = {0, 0, 0}, pe[3], w[3], lot[3];
      if(sp == 2) { pc[0] = S2_P1; pc[1] = S2_P2; rt[1] = S2_Ret2; }
      else        { pc[0] = S3_P1; pc[1] = S3_P2; pc[2] = S3_P3; rt[1] = S3_Ret2; rt[2] = S3_Ret3; }
      double size = MathAbs(entry - sl), sum = pc[0];
      pe[0] = entry; w[0] = pc[0];
      for(int i = 1; i < 3; i++)
      {
         w[i] = 0;
         pe[i] = NormP(sym, buy ? entry - size * rt[i] / 100.0 : entry + size * rt[i] / 100.0);
         if(i >= sp || pc[i] <= 0) continue;
         bool okp = buy ? (pe[i] < entry - minD && pe[i] > sl) : (pe[i] > entry + minD && pe[i] < sl);
         if(okp) { w[i] = pc[i]; sum += pc[i]; }
      }
      double tot = 0, pv = 0;
      for(int i = 0; i < 3; i++)
      {
         lot[i] = 0;
         if(w[i] <= 0 || sum <= 0) continue;
         double loss = LossPerLot(sym, pe[i], sl);
         if(loss <= 0) continue;
         double v = NormLot(sym, riskMoney * (w[i] / sum) / loss);
         lot[i] = (v < vmin) ? vmin : v;
         tot += lot[i]; pv += lot[i] * pe[i];
      }
      if(lot[0] <= 0) { msg = "คำนวณ lot ไม่ได้"; return false; }
      if(tot > MaxLot + 1e-9) { msg = "lot รวม " + D(tot, 2) + " เกิน MaxLot " + D(MaxLot, 2); return false; }
      if(lotWeb > 0 && tot > lotWeb * 1.15 + vstep)
      { msg = "lot เปลี่ยนจากที่เห็นบนเว็บ (" + D(lotWeb, 2) + " → " + D(tot, 2) + ") กรุณาส่งใหม่"; return false; }
      double avg = pv / tot, d = MathAbs(avg - sl);
      double tp = NormP(sym, buy ? avg + d * rr : avg - d * rr);
      string cmt = "TM5S|" + IntegerToString((long)TimeCurrent()) + "|" + IntegerToString((int)MathRound(rr * 100));
      string err = "";
      if(!SendOrder(type, sym, lot[0], entry, sl, tp, cmt, err)) { msg = "เปิดไม่สำเร็จ: " + err; return false; }
      g_dayCount++;
      string parts = D(lot[0], 2);
      for(int i = 1; i < 3; i++)
      {
         if(lot[i] <= 0) continue;
         MqlTick t2; SymbolInfoTick(sym, t2);
         ENUM_ORDER_TYPE ty2 = buy ? ((pe[i] < t2.ask) ? ORDER_TYPE_BUY_LIMIT : ORDER_TYPE_BUY_STOP)
                                   : ((pe[i] > t2.bid) ? ORDER_TYPE_SELL_LIMIT : ORDER_TYPE_SELL_STOP);
         if(SendOrder(ty2, sym, lot[i], pe[i], sl, tp, cmt, err)) parts += "+" + D(lot[i], 2) + "@" + D(pe[i], dig);
      }
      msg = (buy ? "BUY " : "SELL ") + name + " แยก " + IntegerToString(sp) + " ไม้: " + parts + " | SL " + D(sl, dig) + " | TP " + D(tp, dig) + " (จากราคาเฉลี่ย)";
      return true;
   }

   //--- ปกติ: lot จากความเสี่ยง แบ่งตาม TP 1-3
   double loss = LossPerLot(sym, entry, sl);
   if(loss <= 0) { msg = "คำนวณ lot ไม่ได้"; return false; }
   double total = NormLot(sym, riskMoney / loss);
   if(total < vmin) total = vmin;
   if(total > MaxLot + 1e-9) { msg = "lot " + D(total, 2) + " เกิน MaxLot " + D(MaxLot, 2); return false; }
   if(lotWeb > 0 && total > lotWeb * 1.15 + vstep)
   { msg = "lot เปลี่ยนจากที่เห็นบนเว็บ (" + D(lotWeb, 2) + " → " + D(total, 2) + ") กรุณาส่งใหม่"; return false; }
   double d = MathAbs(entry - sl), tps[3];
   for(int i = 0; i < 3; i++) { double k = rr * (i + 1) / nTP; if(nTP == 2 && i == 0 && TP1RR > 0 && TP1RR < rr) k = TP1RR; tps[i] = NormP(sym, buy ? entry + d * k : entry - d * k); }

   string err = "";
   int ok = 0;
   string lots = "";
   if(!IsHedging() || nTP == 1)
   {
      if(SendOrder(type, sym, total, entry, sl, tps[nTP - 1], "TM5", err)) { ok++; lots = D(total, 2); }
   }
   else
   {
      double pc[3] = {100, 0, 0};
      if(nTP == 2) { pc[0] = TP2_1; pc[1] = TP2_2; }
      if(nTP == 3) { pc[0] = TP3_1; pc[1] = TP3_2; pc[2] = TP3_3; }
      double l[3] = {0, 0, 0}, rem = total;
      for(int i = 0; i < nTP - 1; i++)
      {
         double v = NormLot(sym, total * pc[i] / 100.0);
         if(v < vmin || v > rem) v = 0;
         l[i] = v; rem -= v;
      }
      double last = NormLot(sym, rem + 1e-9);
      if(last >= vmin) l[nTP - 1] = last;
      else for(int j = nTP - 2; j >= 0; j--) if(l[j] > 0) { l[j] = NormLot(sym, l[j] + rem + 1e-9); break; }
      for(int i = 0; i < nTP; i++)
      {
         if(l[i] <= 0) continue;
         if(SendOrder(type, sym, l[i], entry, sl, tps[i], "TM5 TP" + IntegerToString(i + 1), err))
         { ok++; lots += (lots == "" ? "" : "+") + D(l[i], 2); }
      }
   }
   if(ok == 0) { msg = "เปิดไม่สำเร็จ: " + err; return false; }
   g_dayCount++;
   string tpTxt = D(tps[0], dig);
   for(int i = 1; i < nTP; i++) tpTxt += "/" + D(tps[i], dig);
   msg = (buy ? "BUY " : "SELL ") + name + " " + lots + " lot " + (mkt ? "ราคาตลาด" : "@ " + D(entry, dig)) +
         " | SL " + D(sl, dig) + " | TP " + tpTxt;
   return true;
}

bool DoClose(ulong tk, double pct, string &msg)
{
   if(!PositionSelectByTicket(tk)) { msg = "ไม่พบออเดอร์ #" + IntegerToString((long)tk); return false; }
   string sym = PositionGetString(POSITION_SYMBOL);
   if(!Allowed(sym)) { msg = sym + " ไม่อยู่ในรายการที่อนุญาต"; return false; }
   double v = PositionGetDouble(POSITION_VOLUME), mn = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN);
   bool ok;
   if(pct >= 100) ok = trade.PositionClose(tk, Slippage);
   else
   {
      double c = NormLot(sym, v * pct / 100.0);
      if(c < mn) { msg = "lot " + D(v, 2) + " เล็กเกินกว่าจะปิด " + D(pct, 0) + "%"; return false; }
      if(c >= v || v - c < mn) ok = trade.PositionClose(tk, Slippage);
      else ok = trade.PositionClosePartial(tk, c, Slippage);
   }
   msg = (ok ? "ปิด " : "ปิดไม่สำเร็จ ") + (pct >= 100 ? "" : D(pct, 0) + "% ") + NameOf(sym) + " #" + IntegerToString((long)tk) +
         (ok ? "" : ": " + trade.ResultRetcodeDescription());
   return ok;
}

bool DoBE(ulong tk, string &msg)
{
   if(!PositionSelectByTicket(tk)) { msg = "ไม่พบออเดอร์ #" + IntegerToString((long)tk); return false; }
   string sym = PositionGetString(POSITION_SYMBOL);
   if(!Allowed(sym)) { msg = sym + " ไม่อยู่ในรายการที่อนุญาต"; return false; }
   bool   buy = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
   double op = PositionGetDouble(POSITION_PRICE_OPEN), sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
   double pt = SymbolInfoDouble(sym, SYMBOL_POINT), minD = SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL) * pt;
   double be = NormP(sym, buy ? op + BeExtra * pt : op - BeExtra * pt);
   double cur = buy ? SymbolInfoDouble(sym, SYMBOL_BID) : SymbolInfoDouble(sym, SYMBOL_ASK);
   if(buy ? (cur - be < minD) : (be - cur < minD)) { msg = "ราคายังไม่พ้นจุดคุ้มทุน ย้าย SL ไป BE ไม่ได้"; return false; }
   if(buy ? (sl >= be) : (sl > 0 && sl <= be)) { msg = "SL อยู่ที่ BE หรือดีกว่าแล้ว"; return false; }
   bool ok = trade.PositionModify(tk, be, tp);
   msg = ok ? "ย้าย SL ไป BE " + D(be, (int)SymbolInfoInteger(sym, SYMBOL_DIGITS)) + " (" + NameOf(sym) + ")" : "ย้าย BE ไม่สำเร็จ: " + trade.ResultRetcodeDescription();
   return ok;
}

bool DoMod(Cmd &c, string &msg)
{
   ulong tk = (ulong)StringToInteger(G(c, "k"));
   if(PositionSelectByTicket(tk))
   {
      string sym = PositionGetString(POSITION_SYMBOL);
      if(!Allowed(sym)) { msg = sym + " ไม่อยู่ในรายการที่อนุญาต"; return false; }
      bool   buy = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
      double sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
      double nsl = GD(c, "sl", -1), ntp = GD(c, "tp", -1);
      double cur = buy ? SymbolInfoDouble(sym, SYMBOL_BID) : SymbolInfoDouble(sym, SYMBOL_ASK);
      double minD = SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL) * SymbolInfoDouble(sym, SYMBOL_POINT);
      if(nsl > 0) { nsl = NormP(sym, nsl); if(buy ? nsl > cur - minD : nsl < cur + minD) { msg = "SL ใหม่อยู่ผิดฝั่งหรือใกล้ราคาเกินไป"; return false; } sl = nsl; }
      if(ntp > 0) { ntp = NormP(sym, ntp); if(buy ? ntp < cur + minD : ntp > cur - minD) { msg = "TP ใหม่อยู่ผิดฝั่งหรือใกล้ราคาเกินไป"; return false; } tp = ntp; }
      bool ok = trade.PositionModify(tk, sl, tp);
      int dig = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
      msg = ok ? "แก้ " + NameOf(sym) + " #" + IntegerToString((long)tk) + " SL " + D(sl, dig) + " TP " + D(tp, dig) : "แก้ไม่สำเร็จ: " + trade.ResultRetcodeDescription();
      return ok;
   }
   if(OrderSelect(tk))
   {
      string sym = OrderGetString(ORDER_SYMBOL);
      if(!Allowed(sym)) { msg = sym + " ไม่อยู่ในรายการที่อนุญาต"; return false; }
      double price = OrderGetDouble(ORDER_PRICE_OPEN), sl = OrderGetDouble(ORDER_SL), tp = OrderGetDouble(ORDER_TP);
      double ne = GD(c, "e", -1), nsl = GD(c, "sl", -1), ntp = GD(c, "tp", -1);
      if(ne > 0) { double d = NormP(sym, ne) - price; price = NormP(sym, ne); if(sl > 0) sl = NormP(sym, sl + d); if(tp > 0) tp = NormP(sym, tp + d); }
      if(nsl > 0) sl = NormP(sym, nsl);
      if(ntp > 0) tp = NormP(sym, ntp);
      bool ok = trade.OrderModify(tk, price, sl, tp, (ENUM_ORDER_TYPE_TIME)OrderGetInteger(ORDER_TYPE_TIME), (datetime)OrderGetInteger(ORDER_TIME_EXPIRATION));
      int dig = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
      msg = ok ? "แก้ pending " + NameOf(sym) + " @" + D(price, dig) + " SL " + D(sl, dig) + " TP " + D(tp, dig) : "แก้ไม่สำเร็จ: " + trade.ResultRetcodeDescription();
      return ok;
   }
   msg = "ไม่พบออเดอร์ #" + IntegerToString((long)tk);
   return false;
}

bool DoDel(ulong tk, string &msg)
{
   if(!OrderSelect(tk)) { msg = "ไม่พบ pending #" + IntegerToString((long)tk); return false; }
   string sym = OrderGetString(ORDER_SYMBOL);
   if(!Allowed(sym)) { msg = sym + " ไม่อยู่ในรายการที่อนุญาต"; return false; }
   bool ok = trade.OrderDelete(tk);
   msg = ok ? "ลบ pending " + NameOf(sym) + " #" + IntegerToString((long)tk) : "ลบไม่สำเร็จ: " + trade.ResultRetcodeDescription();
   return ok;
}

bool DoCloseAll(string name, string f, string &msg)
{
   string only = (name == "" ? "" : SymOf(name));
   if(name != "" && only == "") { msg = "สัญลักษณ์ " + name + " ไม่อยู่ในรายการที่อนุญาต"; return false; }
   ulong tks[];
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      string sym = PositionGetString(POSITION_SYMBOL);
      if(!Allowed(sym) || (only != "" && !Same(sym, only))) continue;
      bool   buy = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
      double pr = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      if(f == "buy" && !buy) continue;
      if(f == "sell" && buy) continue;
      if(f == "profit" && pr <= 0) continue;
      if(f == "loss" && pr >= 0) continue;
      int n = ArraySize(tks); ArrayResize(tks, n + 1); tks[n] = t;
   }
   int ok = 0;
   for(int i = 0; i < ArraySize(tks); i++) if(trade.PositionClose(tks[i], Slippage)) ok++;
   msg = "ปิด " + IntegerToString(ok) + "/" + IntegerToString(ArraySize(tks)) + " ออเดอร์" + (name != "" ? " ของ " + name : "");
   return ok == ArraySize(tks);
}

// Break Even ของทั้งสัญลักษณ์: ฝั่งไหนมีไม้เดียว = BE ที่จุดเข้าของไม้นั้น
// ฝั่งไหนมี 2 ไม้ขึ้นไป = ย้าย SL ทุกไม้ไปที่ราคาเฉลี่ย (ถ่วงตาม lot) + BeExtra
bool DoBEAvg(ulong &tks[], string name, string &msg)
{
   int ok = 0, tot = 0; string out = "";
   for(int side = 0; side < 2; side++)
   {
      bool buy = (side == 0);
      ulong g[]; double sv = 0, svp = 0; string sym = "";
      for(int i = 0; i < ArraySize(tks); i++)
      {
         if(!PositionSelectByTicket(tks[i])) continue;
         if((PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) != buy) continue;
         double v = PositionGetDouble(POSITION_VOLUME);
         sv += v; svp += v * PositionGetDouble(POSITION_PRICE_OPEN); sym = PositionGetString(POSITION_SYMBOL);
         int n = ArraySize(g); ArrayResize(g, n + 1); g[n] = tks[i];
      }
      int n = ArraySize(g); if(n == 0) continue;
      tot += n;
      string m1 = "";
      if(n == 1) { if(DoBE(g[0], m1)) ok++; out += (out != "" ? " · " : "") + m1; continue; }
      double pt = SymbolInfoDouble(sym, SYMBOL_POINT), minD = SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL) * pt;
      int dg = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
      double avg = svp / sv, be = NormP(sym, buy ? avg + BeExtra * pt : avg - BeExtra * pt);
      double cur = buy ? SymbolInfoDouble(sym, SYMBOL_BID) : SymbolInfoDouble(sym, SYMBOL_ASK);
      string sd = buy ? "BUY" : "SELL";
      if(buy ? (cur - be < minD) : (be - cur < minD))
      { out += (out != "" ? " · " : "") + sd + " " + IntegerToString(n) + " ไม้: ราคายังไม่พ้นจุดเฉลี่ย " + D(avg, dg); continue; }
      int k = 0;
      for(int i = 0; i < n; i++)
      {
         if(!PositionSelectByTicket(g[i])) continue;
         double sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
         if(buy ? (sl >= be) : (sl > 0 && sl <= be)) { k++; continue; }   // SL ดีกว่าจุดเฉลี่ยอยู่แล้ว
         if(trade.PositionModify(g[i], be, tp)) k++;
      }
      ok += k;
      out += (out != "" ? " · " : "") + sd + " " + IntegerToString(n) + " ไม้ → SL เฉลี่ย " + D(be, dg) + " (" + IntegerToString(k) + "/" + IntegerToString(n) + ")";
   }
   msg = "Break Even " + name + ": " + out;
   return ok > 0;
}

// ปุ่ม Close 50% / 80%, Break Even, Del Pending ของทั้งสัญลักษณ์ (แบบหน้าต่าง Manage ของ TM5)
bool DoAll(string a, string name, double pct, string &msg)
{
   string only = SymOf(name);
   if(only == "") { msg = "สัญลักษณ์ " + name + " ไม่อยู่ในรายการที่อนุญาต"; return false; }
   ulong tks[];
   if(a == "delall")
   {
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      { ulong t = OrderGetTicket(i); if(t == 0 || !Same(OrderGetString(ORDER_SYMBOL), only)) continue; int n = ArraySize(tks); ArrayResize(tks, n + 1); tks[n] = t; }
      int ok = 0;
      for(int i = 0; i < ArraySize(tks); i++) if(trade.OrderDelete(tks[i])) ok++;
      msg = "ลบ pending " + IntegerToString(ok) + "/" + IntegerToString(ArraySize(tks)) + " ของ " + name;
      return ok == ArraySize(tks);
   }
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   { ulong t = PositionGetTicket(i); if(t == 0 || !Same(PositionGetString(POSITION_SYMBOL), only)) continue; int n = ArraySize(tks); ArrayResize(tks, n + 1); tks[n] = t; }
   if(ArraySize(tks) == 0) { msg = "ไม่มีออเดอร์ " + name; return false; }
   if(a == "beall") return DoBEAvg(tks, name, msg);
   int ok = 0;
   string m1 = "";
   for(int i = 0; i < ArraySize(tks); i++)
   {
      bool r = (a == "beall") ? DoBE(tks[i], m1) : DoClose(tks[i], pct, m1);
      if(r) ok++;
   }
   msg = (a == "beall" ? "Break Even " : "ปิด " + D(pct, 0) + "% ") + IntegerToString(ok) + "/" + IntegerToString(ArraySize(tks)) + " ออเดอร์ของ " + name +
         (ok < ArraySize(tks) ? " (" + m1 + ")" : "");
   return ok > 0;
}

//+------------------------------------------------------------------+
//| HTTP                                                             |
//+------------------------------------------------------------------+
bool Http(string method, string path, string body, string &resp)
{
   string url = DbUrl + "/" + path + ".json?auth=" + DbSecret;
   string headers = "Content-Type: application/json\r\n";
   string verb = "GET";
   if(method != "GET") { verb = "POST"; headers += "X-HTTP-Method-Override: " + method + "\r\n"; }
   char data[], res[];
   string rh;
   if(body != "")
   {
      int nb = StringToCharArray(body, data, 0, WHOLE_ARRAY, CP_UTF8);
      if(nb > 0 && data[nb - 1] == 0) ArrayResize(data, nb - 1);
   }
   ResetLastError();
   int code = WebRequest(verb, url, headers, 5000, data, res, rh);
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
   resp = CharArrayToString(res, 0, WHOLE_ARRAY, CP_UTF8);
   if(code >= 300) { if(!g_quiet) Print("TradeBridge: HTTP ", code, " ", resp); return false; }
   return true;
}
bool Send(string method, string path, string body) { string r; return Http(method, path, body, r); }
bool Get(string path, string &resp) { return Http("GET", path, "", resp); }
//+------------------------------------------------------------------+
