//+------------------------------------------------------------------+
//|                                                 SessionRange.mq5 |
//| Draws up to three trading-session ranges (default: Asia, London, |
//| New York) with session hours in their own time zone. The broker  |
//| GMT offset and daylight saving are handled, so the boxes stay in |
//| the right place all year.                                        |
//+------------------------------------------------------------------+
#property copyright "Ghebanoaei Ciprian"
#property link      "https://www.mql5.com/en/users/ciprian252"
#property version   "1.02"
#property description "Session Range: Asia, London and New York session boxes with high, low, middle and size, drawn in each session's own time zone. Broker GMT offset and daylight saving handled automatically."
#property indicator_chart_window
#property indicator_buffers 9
#property indicator_plots   9

enum ENUM_SR_ZONE
  {
   SR_ZONE_LONDON  = 0, // London (GMT+0/+1)
   SR_ZONE_NEWYORK = 1, // New York (GMT-5/-4)
   SR_ZONE_TOKYO   = 2, // Tokyo (GMT+9)
   SR_ZONE_GMT     = 3  // GMT / UTC
  };

enum ENUM_SR_DST
  {
   SR_DST_US   = 0, // US daylight saving (New York close = 00:00 server)
   SR_DST_EU   = 1, // European daylight saving (server moves with Europe)
   SR_DST_NONE = 2, // No daylight saving
   SR_DST_AUTO = 3  // Auto-detect from the Friday market close
  };

input group "Broker time"
input int          Broker_Winter_Offset = 99;          // Broker GMT offset in winter (99 = auto on live charts)
input ENUM_SR_DST  Broker_DST           = SR_DST_AUTO; // Broker daylight saving rule
input int          Tester_Winter_Offset = 2;         // Winter offset used in the Strategy Tester when auto

input group "Session 1"
input bool         S1_Show  = true;
input string       S1_Name  = "Asia";
input ENUM_SR_ZONE S1_Zone  = SR_ZONE_LONDON;
input string       S1_Start = "00:00";
input string       S1_End   = "07:00";
input color        S1_Color = clrDodgerBlue;

input group "Session 2"
input bool         S2_Show  = true;
input string       S2_Name  = "London";
input ENUM_SR_ZONE S2_Zone  = SR_ZONE_LONDON;
input string       S2_Start = "08:00";
input string       S2_End   = "16:30";
input color        S2_Color = clrOrange;

input group "Session 3"
input bool         S3_Show  = true;
input string       S3_Name  = "New York";
input ENUM_SR_ZONE S3_Zone  = SR_ZONE_NEWYORK;
input string       S3_Start = "09:30";
input string       S3_End   = "16:00";
input color        S3_Color = clrLimeGreen;

input group "Display"
input int             Days_To_Show  = 20;         // Days to draw
input bool            Fill_Boxes    = true;       // Fill the boxes (pale, behind the candles)
input int             Fill_Strength = 25;         // Fill strength, % of the session colour (5-100)
input bool            Show_Middle   = true;       // Middle line of the range
input bool            Show_Size     = true;       // Range size label (pips on forex, price units on gold/indices)
input int             Extend_Hours  = 4;          // Extend high/low lines after the session (hours, 0 = off)
input ENUM_TIMEFRAMES Max_Timeframe = PERIOD_H1;  // Hide the boxes above this timeframe

input group "Buffers (for EAs, iCustom)"
input int             Buffer_Days   = 60;         // Days of history in the buffers (0 = buffers off)

#define PFX "SR1_"

struct SessionDef
  {
   bool   show;
   string name;
   int    zone;
   int    startMin;
   int    endMin;
   color  clr;
  };

SessionDef g_s[3];
int      g_winter  = 2;
bool     g_tester  = false;
bool     g_needFull = true;
bool     g_winterKnown = false;
datetime g_lastQuick = 0;

// buffers: session 1 high, low, middle = 0,1,2; session 2 = 3,4,5; session 3 = 6,7,8
struct BufSet
  {
   double v[];
  };
BufSet   g_b[9];
bool     g_bufReset  = true;     // the whole history has to be filled again
int      g_bufTries  = 0;        // retries while session price history is loading
int      g_bufTotal  = 0;
datetime g_bufSrcBar = 0;        // last source bar taken into the buffers

//+------------------------------------------------------------------+
//| Time helpers                                                     |
//+------------------------------------------------------------------+
datetime SundayOf(int year, int month, int nth) // nth >= 1, or 0 = last Sunday
  {
   MqlDateTime m; ZeroMemory(m);
   m.year = year; m.mon = month; m.day = 1;
   datetime first = StructToTime(m);
   TimeToStruct(first, m);
   int d = 1 + (7 - m.day_of_week) % 7;
   if(nth > 0) d += 7 * (nth - 1);
   else while(d + 7 <= 31) d += 7;
   m.day = d; m.hour = 0; m.min = 0; m.sec = 0;
   return StructToTime(m);
  }

bool UsDst(datetime utc)
  {
   MqlDateTime m; TimeToStruct(utc, m);
   datetime a = SundayOf(m.year, 3, 2) + 7 * 3600;   // 02:00 EST
   datetime b = SundayOf(m.year, 11, 1) + 6 * 3600;  // 02:00 EDT
   return utc >= a && utc < b;
  }

bool EuDst(datetime utc)
  {
   MqlDateTime m; TimeToStruct(utc, m);
   datetime a = SundayOf(m.year, 3, 0) + 3600;       // 01:00 UTC
   datetime b = SundayOf(m.year, 10, 0) + 3600;
   return utc >= a && utc < b;
  }

int  g_rule      = SR_DST_US;   // rule in use (resolved from the input)
bool g_ruleKnown = false;
int  g_ruleTries = 0;

int BrokerOffset(datetime utc)
  {
   int off = g_winter;
   if(g_rule == SR_DST_US && UsDst(utc)) off++;
   if(g_rule == SR_DST_EU && EuDst(utc)) off++;
   return off;
  }

// hour of the last H1 bar on a Friday (server time), -1 if no data
int LastFridayHour(string sym, datetime friday)
  {
   MqlRates r[];
   int n = CopyRates(sym, PERIOD_H1, friday + 12 * 3600, friday + 86400 - 1, r);
   if(n <= 0) return -1;
   MqlDateTime m;
   TimeToStruct(r[n - 1].time, m);
   return m.hour;
  }

// The FX week closes at 17:00 New York time. Comparing the hour of the last Friday bar
// in winter, in the weeks when only the US has moved its clocks, and in summer shows
// which rule the server follows. Returns -1 when the history is not available.
int DetectDstRule()
  {
   string sym = SymbolInfoInteger("EURUSD", SYMBOL_SELECT) || SymbolSelect("EURUSD", true) ? "EURUSD" : _Symbol;
   MqlDateTime now;
   TimeToStruct(TimeCurrent(), now);
   for(int y = now.year; y >= now.year - 3; y--)
     {
      datetime us = SundayOf(y, 3, 2), eu = SundayOf(y, 3, 0);
      datetime fGap = us + 5 * 86400;                   // Friday after the US change, before the EU change
      if(fGap + 86400 > TimeCurrent()) continue;
      int hw = LastFridayHour(sym, us - 2 * 86400);     // last winter Friday
      int hg = LastFridayHour(sym, fGap);
      int hs = LastFridayHour(sym, eu + 12 * 86400);    // second Friday after the EU change
      if(hw < 0 || hg < 0 || hs < 0) continue;
      if(hg == hw && hs == hw)           return SR_DST_US;
      if(hg == hw - 1 && hs == hw)       return SR_DST_EU;
      if(hg == hw - 1 && hs == hw - 1)   return SR_DST_NONE;
     }
   return -1;
  }

int ZoneOffset(int zone, datetime utc)
  {
   switch(zone)
     {
      case SR_ZONE_LONDON:  return EuDst(utc) ? 1 : 0;
      case SR_ZONE_NEWYORK: return UsDst(utc) ? -4 : -5;
      case SR_ZONE_TOKYO:   return 9;
     }
   return 0;
  }

// zone wall-clock time -> UTC (iterates once to settle the DST edge)
datetime ZoneToUtc(int zone, datetime zoneTime)
  {
   datetime utc = zoneTime - ZoneOffset(zone, zoneTime) * 3600;
   return zoneTime - ZoneOffset(zone, utc) * 3600;
  }

datetime UtcToServer(datetime utc) { return utc + BrokerOffset(utc) * 3600; }

int ParseHM(string s)
  {
   string p[];
   if(StringSplit(s, ':', p) < 1) return -1;
   int h = (int)StringToInteger(p[0]);
   int m = ArraySize(p) > 1 ? (int)StringToInteger(p[1]) : 0;
   if(h < 0 || h > 24 || m < 0 || m > 59) return -1;
   return h * 60 + m;
  }

color Blend(color bg, color fg, int pct)
  {
   pct = MathMax(5, MathMin(100, pct));
   int r = ((bg & 0xFF) * (100 - pct) + (fg & 0xFF) * pct) / 100;
   int g = (((bg >> 8) & 0xFF) * (100 - pct) + ((fg >> 8) & 0xFF) * pct) / 100;
   int b = (((bg >> 16) & 0xFF) * (100 - pct) + ((fg >> 16) & 0xFF) * pct) / 100;
   return (color)(r + (g << 8) + (b << 16));
  }

// Forex: size in pips. Other symbols (gold, indices): size in price units.
string SizeText(double range)
  {
   long mode = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_CALC_MODE);
   bool fx = (mode == SYMBOL_CALC_MODE_FOREX || mode == SYMBOL_CALC_MODE_FOREX_NO_LEVERAGE);
   if(!fx) return DoubleToString(range, _Digits);
   double pt = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double pip = (_Digits == 3 || _Digits == 5) ? pt * 10 : pt;
   return DoubleToString(range / pip, 1);
  }

//+------------------------------------------------------------------+
//| Drawing                                                          |
//+------------------------------------------------------------------+
void SetLine(string name, datetime t1, double p, datetime t2, color c, ENUM_LINE_STYLE st)
  {
   if(ObjectFind(0, name) < 0) ObjectCreate(0, name, OBJ_TREND, 0, t1, p, t2, p);
   ObjectMove(0, name, 0, t1, p);
   ObjectMove(0, name, 1, t2, p);
   ObjectSetInteger(0, name, OBJPROP_COLOR, c);
   ObjectSetInteger(0, name, OBJPROP_STYLE, st);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, name, OBJPROP_BACK, true);
  }

// returns false when price data is not ready yet
bool DrawSession(int i, datetime zoneDay)
  {
   SessionDef s = g_s[i];
   datetime zs = zoneDay + s.startMin * 60;
   datetime ze = zoneDay + s.endMin * 60;
   if(s.endMin <= s.startMin) ze += 86400;              // crosses midnight
   datetime t1 = UtcToServer(ZoneToUtc(s.zone, zs));
   datetime t2 = UtcToServer(ZoneToUtc(s.zone, ze));
   datetime now = TimeCurrent();
   if(t1 > now) return true;                            // not started yet
   datetime tEnd = MathMin(t2, now);

   MqlRates r[];
   bool exact = true;
   int n = CopyRates(_Symbol, PERIOD_M5, t1, tEnd - 1, r);   // M5 = exact session edges
   if(n < 0)
     {
      exact = false;                                         // M5 still loading: use the chart bars for now
      n = CopyRates(_Symbol, PERIOD_CURRENT, t1, tEnd - 1, r);
      if(n < 0) return false;
     }
   if(n == 0) return exact;                             // holiday / weekend
   double hi = r[0].high, lo = r[0].low;
   for(int k = 1; k < n; k++) { hi = MathMax(hi, r[k].high); lo = MathMin(lo, r[k].low); }

   string id = PFX + IntegerToString(i) + "_" + TimeToString(zoneDay, TIME_DATE);
   color bg = (color)ChartGetInteger(0, CHART_COLOR_BACKGROUND);

   string box = id + "_box";
   if(ObjectFind(0, box) < 0) ObjectCreate(0, box, OBJ_RECTANGLE, 0, t1, hi, t2, lo);
   ObjectMove(0, box, 0, t1, hi);
   ObjectMove(0, box, 1, t2, lo);
   ObjectSetInteger(0, box, OBJPROP_COLOR, Fill_Boxes ? Blend(bg, s.clr, Fill_Strength) : s.clr);
   ObjectSetInteger(0, box, OBJPROP_FILL, Fill_Boxes);
   ObjectSetInteger(0, box, OBJPROP_BACK, true);
   ObjectSetInteger(0, box, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, box, OBJPROP_HIDDEN, true);
   ObjectSetString(0, box, OBJPROP_TOOLTIP, StringFormat("%s  high %s  low %s", s.name,
                   DoubleToString(hi, _Digits), DoubleToString(lo, _Digits)));

   if(Show_Middle)
      SetLine(id + "_mid", t1, (hi + lo) / 2, t2, s.clr, STYLE_DOT);

   if(Extend_Hours > 0 && now > t2)
     {
      datetime tx = t2 + Extend_Hours * 3600;
      SetLine(id + "_xh", t2, hi, tx, s.clr, STYLE_DASH);
      SetLine(id + "_xl", t2, lo, tx, s.clr, STYLE_DASH);
     }

   if(Show_Size)
     {
      string lb = id + "_lbl";
      string txt = s.name + " " + SizeText(hi - lo);
      if(ObjectFind(0, lb) < 0) ObjectCreate(0, lb, OBJ_TEXT, 0, t1, hi);
      ObjectMove(0, lb, 0, t1, hi);
      ObjectSetString(0, lb, OBJPROP_TEXT, txt);
      ObjectSetString(0, lb, OBJPROP_FONT, "Arial");
      ObjectSetInteger(0, lb, OBJPROP_FONTSIZE, 8);
      ObjectSetInteger(0, lb, OBJPROP_COLOR, s.clr);
      ObjectSetInteger(0, lb, OBJPROP_ANCHOR, ANCHOR_LEFT_LOWER);
      ObjectSetInteger(0, lb, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, lb, OBJPROP_HIDDEN, true);
     }
   return exact;
  }

// draws the last 'days' days; returns false if data was missing
bool DrawDays(int days)
  {
   bool ok = true;
   datetime utcNow = TimeCurrent() - BrokerOffset(TimeCurrent() - g_winter * 3600) * 3600;
   for(int i = 0; i < 3; i++)
     {
      if(!g_s[i].show) continue;
      datetime zoneNow = utcNow + ZoneOffset(g_s[i].zone, utcNow) * 3600;
      datetime zoneDay = zoneNow - zoneNow % 86400;
      for(int d = 0; d <= days; d++)
        {
         datetime day = zoneDay - d * 86400;
         MqlDateTime m; TimeToStruct(day, m);
         if(m.day_of_week == 0 || m.day_of_week == 6) continue;
         if(!DrawSession(i, day)) ok = false;
        }
     }
   return ok;
  }

//+------------------------------------------------------------------+
//| Buffers                                                          |
//| Value on a chart bar = range of the latest session of that slot  |
//| as known at the close of that bar (no look-ahead). After the     |
//| session ends the final values are carried until the next one.    |
//+------------------------------------------------------------------+
struct Inst
  {
   datetime from;        // first source bar of this session
   datetime to;          // session end
   bool     unknown;     // price history not available
   MqlRates r[];
  };

// M5 is enough only when both the chart bars and the session edges are multiples of 5 minutes
ENUM_TIMEFRAMES SrcPeriod(int i)
  {
   int ps = PeriodSeconds();
   if(ps % 300 != 0 || g_s[i].startMin % 5 != 0 || g_s[i].endMin % 5 != 0) return PERIOD_M1;
   return PERIOD_M5;
  }

void EmptyRange(int i, int from, int total)
  {
   for(int b = 3 * i; b < 3 * i + 3; b++)
      for(int k = from; k < total; k++) g_b[b].v[k] = EMPTY_VALUE;
  }

// fills bars [from,total) of one session slot; returns false if some price history was missing
bool FillSession(int i, const datetime &time[], int from, int total)
  {
   SessionDef s = g_s[i];
   EmptyRange(i, from, total);
   if(!s.show) return true;
   ENUM_TIMEFRAMES src = SrcPeriod(i);
   datetime now = TimeCurrent();
   datetime firstBar = time[from];
   datetime utc0 = firstBar - BrokerOffset(firstBar - g_winter * 3600) * 3600;
   datetime utc1 = now - BrokerOffset(now - g_winter * 3600) * 3600;
   datetime day0 = utc0 - utc0 % 86400 - 7 * 86400;      // a week earlier: value carried over weekends
   datetime day1 = utc1 - utc1 % 86400 + 86400;

   Inst list[];
   int cnt = 0;
   bool ok = true;
   for(datetime day = day0; day <= day1; day += 86400)
     {
      MqlDateTime m; TimeToStruct(day, m);
      if(m.day_of_week == 0 || m.day_of_week == 6) continue;
      datetime zs = day + s.startMin * 60;
      datetime ze = day + s.endMin * 60;
      if(s.endMin <= s.startMin) ze += 86400;
      datetime t1 = UtcToServer(ZoneToUtc(s.zone, zs));
      datetime t2 = UtcToServer(ZoneToUtc(s.zone, ze));
      if(t1 > now) continue;
      MqlRates r[];
      int n = CopyRates(_Symbol, src, t1, MathMin(t2 - 1, now), r);
      if(n == 0) continue;                                // holiday: keep the previous values
      ArrayResize(list, cnt + 1, 64);
      list[cnt].unknown = (n < 0);
      list[cnt].from = (n < 0) ? t1 : r[0].time;
      list[cnt].to = t2;
      if(n < 0) ok = false;
      else ArrayCopy(list[cnt].r, r);
      cnt++;
     }

   int cur = -1, j = 0;
   double hi = 0, lo = 0;
   int ps = PeriodSeconds();
   for(int k = from; k < total; k++)
     {
      datetime barEnd = time[k] + ps;
      while(cur + 1 < cnt && list[cur + 1].from < barEnd) { cur++; j = 0; hi = -DBL_MAX; lo = DBL_MAX; }
      if(cur < 0 || list[cur].unknown) continue;
      int n = ArraySize(list[cur].r);
      while(j < n && list[cur].r[j].time < barEnd)
        {
         hi = MathMax(hi, list[cur].r[j].high);
         lo = MathMin(lo, list[cur].r[j].low);
         j++;
        }
      g_b[3 * i].v[k]     = hi;
      g_b[3 * i + 1].v[k] = lo;
      g_b[3 * i + 2].v[k] = (hi + lo) / 2;
     }
   return ok;
  }

// fills from bar 'from'; returns false if something has to be retried
bool FillBuffers(const datetime &time[], int from, int total)
  {
   bool ok = true;
   datetime limit = TimeCurrent() - Buffer_Days * 86400;
   int first = from;
   while(first < total && time[first] < limit) first++;
   for(int i = 0; i < 3; i++)
     {
      EmptyRange(i, from, first);
      if(first < total && !FillSession(i, time, first, total)) ok = false;
     }
   return ok;
  }

void UpdateBuffers(const int rates_total, const int prev_calculated, const datetime &time[])
  {
   if(prev_calculated == 0 || g_bufReset)
     {
      for(int b = 0; b < 9; b++) ArrayInitialize(g_b[b].v, EMPTY_VALUE);
     }
   g_bufTotal = rates_total;
   if(Buffer_Days <= 0 || PeriodSeconds() >= 86400 || !g_ruleKnown || !g_winterKnown) { g_bufReset = true; return; }

   datetime srcBar = iTime(_Symbol, PERIOD_M1, 0);
   bool full = (prev_calculated == 0 || g_bufReset);
   int from = full ? 0 : (int)MathMax(0, prev_calculated - 2);
   bool ok = FillBuffers(time, from, rates_total);
   g_bufSrcBar = srcBar;
   g_bufReset = false;
   if(!ok && ++g_bufTries < 30) g_bufReset = true;      // price history still loading
  }

// between two M1 bars: extend the range of a running session with the current bar
void TickBuffers(const int rates_total, const datetime &time[])
  {
   if(g_bufReset || rates_total < 1) return;
   MqlRates m1[];
   if(CopyRates(_Symbol, PERIOD_M1, 0, 1, m1) != 1) return;
   int k = rates_total - 1;
   if(m1[0].time < time[k]) return;
   datetime utc = m1[0].time - BrokerOffset(m1[0].time - g_winter * 3600) * 3600;
   for(int i = 0; i < 3; i++)
     {
      if(!g_s[i].show || g_b[3 * i].v[k] == EMPTY_VALUE) continue;
      int z = (int)((utc + ZoneOffset(g_s[i].zone, utc) * 3600) % 86400) / 60;   // minute of day in the session zone
      int a = g_s[i].startMin, e = g_s[i].endMin;
      bool inside = (e > a) ? (z >= a && z < e) : (z >= a || z < e);
      MqlDateTime m; TimeToStruct(utc + ZoneOffset(g_s[i].zone, utc) * 3600 - (e <= a && z < e ? 86400 : 0), m);
      if(!inside || m.day_of_week == 0 || m.day_of_week == 6) continue;
      g_b[3 * i].v[k]     = MathMax(g_b[3 * i].v[k], m1[0].high);
      g_b[3 * i + 1].v[k] = MathMin(g_b[3 * i + 1].v[k], m1[0].low);
      g_b[3 * i + 2].v[k] = (g_b[3 * i].v[k] + g_b[3 * i + 1].v[k]) / 2;
     }
  }

//+------------------------------------------------------------------+
int OnInit()
  {
   g_tester = (bool)MQLInfoInteger(MQL_TESTER);
   g_s[0].show = S1_Show; g_s[0].name = S1_Name; g_s[0].zone = S1_Zone; g_s[0].startMin = ParseHM(S1_Start); g_s[0].endMin = ParseHM(S1_End); g_s[0].clr = S1_Color;
   g_s[1].show = S2_Show; g_s[1].name = S2_Name; g_s[1].zone = S2_Zone; g_s[1].startMin = ParseHM(S2_Start); g_s[1].endMin = ParseHM(S2_End); g_s[1].clr = S2_Color;
   g_s[2].show = S3_Show; g_s[2].name = S3_Name; g_s[2].zone = S3_Zone; g_s[2].startMin = ParseHM(S3_Start); g_s[2].endMin = ParseHM(S3_End); g_s[2].clr = S3_Color;
   for(int i = 0; i < 3; i++)
      if(g_s[i].show && (g_s[i].startMin < 0 || g_s[i].endMin < 0 || g_s[i].startMin == g_s[i].endMin))
        {
         Print("Session Range: invalid hours for session ", i + 1, " (use HH:MM)");
         return INIT_PARAMETERS_INCORRECT;
        }
   if(Days_To_Show < 1 || Days_To_Show > 500 || Extend_Hours < 0 || Extend_Hours > 48 || Buffer_Days < 0 || Buffer_Days > 3000)
     {
      Print("Session Range: Days_To_Show must be 1-500, Extend_Hours 0-48, Buffer_Days 0-3000");
      return INIT_PARAMETERS_INCORRECT;
     }

   g_winter = (Broker_Winter_Offset != 99) ? Broker_Winter_Offset : Tester_Winter_Offset;
   g_winterKnown = (Broker_Winter_Offset != 99 || g_tester);
   g_ruleKnown = (Broker_DST != SR_DST_AUTO);
   if(g_ruleKnown) g_rule = Broker_DST;
   else if(g_tester)
     {
      int r = DetectDstRule();                      // uses the history before the test start
      g_rule = (r >= 0) ? r : SR_DST_US;
      g_ruleKnown = true;
     }
   g_ruleTries = 0;
   g_needFull = true;
   g_bufReset = true;
   g_bufTries = 0;
   for(int b = 0; b < 9; b++)
     {
      int i = b / 3;
      string what = (b % 3 == 0) ? "high" : (b % 3 == 1) ? "low" : "middle";
      SetIndexBuffer(b, g_b[b].v, INDICATOR_DATA);
      PlotIndexSetInteger(b, PLOT_DRAW_TYPE, DRAW_NONE);
      PlotIndexSetDouble(b, PLOT_EMPTY_VALUE, EMPTY_VALUE);
      PlotIndexSetString(b, PLOT_LABEL, g_s[i].name + " " + what);
     }
   IndicatorSetInteger(INDICATOR_DIGITS, _Digits);
   if(!g_tester) EventSetTimer(2);
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   ObjectsDeleteAll(0, PFX);
   ChartRedraw();
  }

// Auto rule on live charts: retry while the H1 history loads, then fall back to US
void ResolveRule()
  {
   if(g_ruleKnown) return;
   int r = DetectDstRule();
   if(r < 0 && ++g_ruleTries < 30) return;
   g_rule = (r >= 0) ? r : SR_DST_US;
   g_ruleKnown = true;
   Print("Session Range: broker daylight saving rule ", (r < 0 ? "not detected, using US" :
         r == SR_DST_US ? "US" : r == SR_DST_EU ? "EU" : "none"));
  }

// Live auto mode: read the broker offset once the terminal is connected
void UpdateWinter()
  {
   if(g_winterKnown || !g_ruleKnown) return;
   if(!TerminalInfoInteger(TERMINAL_CONNECTED)) return;
   datetime gmt = TimeGMT();
   datetime srv = TimeTradeServer();
   if(MathAbs((double)(srv - TimeCurrent())) > 7 * 86400) return;   // server time not known yet
   int cur = (int)MathRound((double)(srv - gmt) / 3600.0);
   if(cur < -12 || cur > 14) return;
   bool dst = (g_rule == SR_DST_US && UsDst(gmt)) || (g_rule == SR_DST_EU && EuDst(gmt));
   int w = cur - (dst ? 1 : 0);
   if(w != g_winter) { g_winter = w; ObjectsDeleteAll(0, PFX); g_needFull = true; g_bufReset = true; }
   g_winterKnown = true;
  }

void Refresh()
  {
   if(Period() > Max_Timeframe) return;
   ResolveRule();
   UpdateWinter();
   if(!g_ruleKnown) return;                          // wait: drawing with a guessed rule would move the boxes later
   if(g_needFull)
     {
      g_needFull = !DrawDays(Days_To_Show) || !g_winterKnown;   // retry until M5 history and offset are ready
      ChartRedraw();
      return;
     }
   datetime lt = TimeLocal();
   if(lt - g_lastQuick >= 5)
     {
      g_lastQuick = lt;
      DrawDays(1);
      ChartRedraw();
     }
  }

void OnTimer()
  {
   Refresh();
   if(g_bufReset && g_bufTotal > 0)        // no ticks (weekend): fill the buffers from the timer
     {
      datetime t[];
      if(CopyTime(_Symbol, _Period, 0, g_bufTotal, t) == g_bufTotal)
         UpdateBuffers(g_bufTotal, 0, t);
     }
  }

int OnCalculate(const int rates_total, const int prev_calculated, const datetime &time[],
                const double &open[], const double &high[], const double &low[], const double &close[],
                const long &tick_volume[], const long &volume[], const int &spread[])
  {
   bool hidden = (Period() > Max_Timeframe);
   if(hidden && prev_calculated == 0) ObjectsDeleteAll(0, PFX);
   if(prev_calculated == 0) g_needFull = true;
   // in a non visual test there is no chart to draw on
   bool draw = !hidden && !(g_tester && !MQLInfoInteger(MQL_VISUAL_MODE));
   if(draw) Refresh();
   else if(Buffer_Days > 0) { ResolveRule(); UpdateWinter(); }

   datetime srcBar = iTime(_Symbol, PERIOD_M1, 0);
   if(prev_calculated == rates_total && !g_bufReset && srcBar == g_bufSrcBar)
      TickBuffers(rates_total, time);
   else
      UpdateBuffers(rates_total, prev_calculated, time);
   return rates_total;
  }
//+------------------------------------------------------------------+
