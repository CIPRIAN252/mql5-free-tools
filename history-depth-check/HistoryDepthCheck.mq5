//+------------------------------------------------------------------+
//|                                            HistoryDepthCheck.mq5 |
//| How far back an EA or indicator can really read on each          |
//| timeframe, and where "Max bars in chart" cuts the history.       |
//+------------------------------------------------------------------+
#property copyright "Ghebanoaei Ciprian"
#property link      "https://www.mql5.com/en/users/ciprian252"
#property version   "1.00"
#property script_show_inputs

input string InpSymbols = "";      // Symbols, comma separated (empty = chart symbol)
input bool   InpShowOnChart = true; // Also show the table on the chart

const ENUM_TIMEFRAMES TFS[] = {PERIOD_M1, PERIOD_M5, PERIOD_M15, PERIOD_M30, PERIOD_H1, PERIOD_H4, PERIOD_D1};

//+------------------------------------------------------------------+
//| Short timeframe name: PERIOD_M5 -> "M5"                          |
//+------------------------------------------------------------------+
string TfName(const ENUM_TIMEFRAMES tf)
  {
   string s = EnumToString(tf);
   return StringSubstr(s, 7);
  }

//+------------------------------------------------------------------+
//| Date as text, "n/a" when unknown                                 |
//+------------------------------------------------------------------+
string DateStr(const datetime t)
  {
   return (t > 0) ? TimeToString(t, TIME_DATE) : "n/a";
  }

//+------------------------------------------------------------------+
//| Length of a period in years                                      |
//+------------------------------------------------------------------+
double Years(const datetime from, const datetime to)
  {
   if(from <= 0 || to <= from)
      return 0.0;
   return (double)(to - from) / (365.25 * 86400.0);
  }

//+------------------------------------------------------------------+
//| One symbol: a line per timeframe                                 |
//+------------------------------------------------------------------+
void CheckSymbol(const string sym, string &out)
  {
   if(!SymbolSelect(sym, true))
     {
      out += StringFormat("%s: symbol not found\n", sym);
      return;
     }
   const long maxBars = TerminalInfoInteger(TERMINAL_MAXBARS);
   const datetime now = TimeCurrent();

   const int n = ArraySize(TFS);
   int      bars[];
   datetime first[];
   ArrayResize(bars, n);
   ArrayResize(first, n);

   for(int i = 0; i < n; i++)
     {
      bars[i]  = 0;
      first[i] = 0;
      // the series may still be building after a restart: wait up to ~10 s per timeframe
      for(int a = 0; a < 50 && !IsStopped(); a++)
        {
         int b = Bars(sym, TFS[i]);
         if(b > 0 && SeriesInfoInteger(sym, TFS[i], SERIES_SYNCHRONIZED))
           {
            datetime t[];
            if(CopyTime(sym, TFS[i], b - 1, 1, t) == 1)
              {
               bars[i]  = b;
               first[i] = t[0];
               break;
              }
           }
         Sleep(200);
        }
     }
   if(IsStopped())
      return;

   // read these after the series are built, otherwise they can still be 0
   const datetime termFirst   = (datetime)SeriesInfoInteger(sym, PERIOD_M1, SERIES_TERMINAL_FIRSTDATE);
   const datetime serverFirst = (datetime)SeriesInfoInteger(sym, PERIOD_M1, SERIES_SERVER_FIRSTDATE);
   datetime deepest = termFirst;                      // oldest data the terminal has for this symbol
   for(int i = 0; i < n; i++)
      if(first[i] > 0 && (deepest == 0 || first[i] < deepest))
         deepest = first[i];

   out += StringFormat("%s   Max bars in chart: %I64d   terminal history from %s, server history from %s\n",
                       sym, maxBars, DateStr(termFirst), DateStr(serverFirst));
   out += StringFormat("%-4s %9s  %-11s %7s  %s\n", "TF", "bars", "reads from", "years", "note");

   for(int i = 0; i < n; i++)
     {
      string note = "";
      if(first[i] == 0)
         note = "not ready (open a chart of this timeframe, then run again)";
      else
         if(bars[i] >= maxBars - 1 && deepest > 0 && first[i] > deepest + 7 * 86400)
           {
            // estimate the setting that would reach the oldest data the terminal has
            double perYear = bars[i] / MathMax(Years(first[i], now), 0.01);
            long   need    = (long)MathCeil(perYear * Years(deepest, now));
            note = StringFormat("CUT by Max bars: older data exists from %s (about %I64d bars needed)",
                                DateStr(deepest), need);
           }
         else
            if(deepest > 0 && first[i] > deepest + 30 * 86400)
               note = "shorter than other timeframes, but not cut by Max bars: this series is incomplete";
      out += StringFormat("%-4s %9d  %-11s %7.1f  %s\n", TfName(TFS[i]), bars[i], DateStr(first[i]),
                          Years(first[i], now), note);
     }
   out += "\n";
  }

//+------------------------------------------------------------------+
//| Script entry point                                               |
//+------------------------------------------------------------------+
void OnStart()
  {
   string list = InpSymbols;
   StringTrimLeft(list);
   StringTrimRight(list);
   if(list == "")
      list = _Symbol;

   string syms[];
   int n = StringSplit(list, ',', syms);
   string out = "History depth check (what Bars() and CopyTime() return now)\n\n";
   for(int i = 0; i < n && !IsStopped(); i++)
     {
      string s = syms[i];
      StringTrimLeft(s);
      StringTrimRight(s);
      if(s != "")
         CheckSymbol(s, out);
     }
   if(IsStopped())
      return;
   out += "Bars beyond \"Max bars in chart\" (Tools > Options > Charts) are not available to indicators,\n"
          "EAs or scripts on live charts. Raise the setting and restart the terminal, or read the\n"
          "history in smaller windows.\n";

   string lines[];
   int k = StringSplit(out, '\n', lines);
   for(int i = 0; i < k; i++)
      Print(lines[i]);
   if(InpShowOnChart)
      Comment(out);
  }
//+------------------------------------------------------------------+
