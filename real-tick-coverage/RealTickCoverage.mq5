//+------------------------------------------------------------------+
//|                                            RealTickCoverage.mq5 |
//| Month by month, shows where the broker's real tick history       |
//| exists and where ticks would have to be modelled.                |
//+------------------------------------------------------------------+
#property copyright "Ghebanoaei Ciprian"
#property link      "https://www.mql5.com/en/users/ciprian252"
#property version   "1.00"
#property description "Month by month, shows where the broker's real tick history exists."
#property script_show_inputs

input string InpSymbols     = "";    // Symbols, comma separated (empty = chart symbol)
input int    InpFromYear    = 2018;  // First year to check
input int    InpMaxSeconds  = 120;   // Time limit for the whole run, in seconds (partial result)
input bool   InpShowOnChart = true;  // Also show the table on the chart

const int PROBE_HOURS[]  = {2, 9, 13, 17};  // server time, one probe each
const int SAMPLE_DAYS[]  = {6, 13, 20, 27}; // day of month, moved to the next weekday
const int PROBE_MINUTES  = 10;              // length of one probe

//+------------------------------------------------------------------+
//| Sample day: the given day of the month, or the next weekday      |
//+------------------------------------------------------------------+
datetime SampleDay(const int year, const int month, const int dayOfMonth)
  {
   MqlDateTime m;
   ZeroMemory(m);
   m.year = year;
   m.mon  = month;
   m.day  = dayOfMonth;
   datetime t = StructToTime(m);
   TimeToStruct(t, m);
   if(m.day_of_week == 6)
      t += 2 * 86400;
   else
      if(m.day_of_week == 0)
         t += 86400;
   return t;
  }

//+------------------------------------------------------------------+
//| True when at least one probe window of the day holds ticks       |
//+------------------------------------------------------------------+
bool DayHasTicks(const string sym, const datetime day, int &errors)
  {
   for(int h = 0; h < ArraySize(PROBE_HOURS); h++)
     {
      const datetime from = day + PROBE_HOURS[h] * 3600;
      const ulong fromMs = (ulong)from * 1000;
      const ulong toMs   = fromMs + (ulong)PROBE_MINUTES * 60000 - 1;
      MqlTick ticks[];
      ResetLastError();
      int n = CopyTicksRange(sym, ticks, COPY_TICKS_ALL, fromMs, toMs);
      if(n < 0)
        {
         Sleep(100);                       // the history may still be syncing
         ResetLastError();
         n = CopyTicksRange(sym, ticks, COPY_TICKS_ALL, fromMs, toMs);
        }
      if(n > 0)
         return true;
      if(n < 0)
         errors++;
     }
   return false;
  }

//+------------------------------------------------------------------+
//| One symbol: a table with one line per year                       |
//+------------------------------------------------------------------+
void CheckSymbol(const string sym, string &out, const uint startedAt)
  {
   if(!SymbolSelect(sym, true))
     {
      out += StringFormat("%s: symbol not found\n\n", sym);
      return;
     }
   const datetime now = TimeCurrent();
   MqlDateTime cur;
   TimeToStruct(now, cur);
   const int years = cur.year - InpFromYear + 1;
   if(years < 1)
     {
      out += StringFormat("%s: the first year is in the future\n\n", sym);
      return;
     }

   int  sampledYear[], withYear[];
   ArrayResize(sampledYear, years);
   ArrayResize(withYear, years);
   ArrayInitialize(sampledYear, 0);
   ArrayInitialize(withYear, 0);
   string marks[];
   ArrayResize(marks, years);

   int    totalSampled = 0, totalWith = 0, errors = 0;
   string firstMonth = "none";
   bool   partial = false;

   for(int y = 0; y < years && !partial; y++)
     {
      marks[y] = "";
      for(int mon = 1; mon <= 12 && !partial; mon++)
        {
         int sampled = 0, with = 0;
         for(int k = 0; k < ArraySize(SAMPLE_DAYS); k++)
           {
            const datetime day = SampleDay(InpFromYear + y, mon, SAMPLE_DAYS[k]);
            if(day + PROBE_HOURS[0] * 3600 + PROBE_MINUTES * 60 > now)
               break;                      // the first probe window is not over yet
            if(IsStopped() || GetTickCount() - startedAt > (uint)InpMaxSeconds * 1000)
              {
               partial = true;
               break;
              }
            sampled++;
            if(DayHasTicks(sym, day, errors))
               with++;
           }
         sampledYear[y] += sampled;
         withYear[y]    += with;
         if(with > 0 && firstMonth == "none")
            firstMonth = StringFormat("%04d.%02d", InpFromYear + y, mon);
         marks[y] += (sampled == 0) ? " " : (with == sampled ? "#" : (with == 0 ? "." : "+"));
        }
      totalSampled += sampledYear[y];
      totalWith    += withYear[y];
     }

   out += StringFormat("%s: share of sampled weekdays with real ticks\n", sym);
   out += StringFormat("%-5s %5s %5s %5s  %s\n", "Year", "days", "with", "%", "J F M A M J J A S O N D");
   for(int y = 0; y < years; y++)
     {
      string spaced = "";
      for(int c = 0; c < StringLen(marks[y]); c++)
         spaced += StringSubstr(marks[y], c, 1) + " ";
      const double pct = sampledYear[y] > 0 ? 100.0 * withYear[y] / sampledYear[y] : 0.0;
      out += StringFormat("%-5d %5d %5d %4.0f%%  %s\n", InpFromYear + y, sampledYear[y], withYear[y], pct, spaced);
     }
   const double all = totalSampled > 0 ? 100.0 * totalWith / totalSampled : 0.0;
   out += StringFormat("Total: %d sampled days, %.0f%% with real ticks. First month with ticks: %s.\n", totalSampled, all, firstMonth);
   if(errors > 0)
      out += StringFormat("%d probes failed (history not available); they count as no ticks.\n", errors);
   if(partial)
      out += "PARTIAL result: stopped by the time limit.\n";
   out += "\n";
  }

//+------------------------------------------------------------------+
//| Script entry point                                               |
//+------------------------------------------------------------------+
void OnStart()
  {
   if(InpFromYear < 1971 || InpMaxSeconds < 1)
     {
      Print("RealTickCoverage: set the first year to 1971 or later and the time limit to at least 1 second.");
      return;
     }
   const uint startedAt = GetTickCount();
   string list = InpSymbols;
   StringTrimLeft(list);
   StringTrimRight(list);
   if(list == "")
      list = _Symbol;

   string syms[];
   const int n = StringSplit(list, ',', syms);
   string out = "Real tick coverage (estimate from sampled days)\n\n";
   for(int i = 0; i < n && !IsStopped(); i++)
     {
      string s = syms[i];
      StringTrimLeft(s);
      StringTrimRight(s);
      if(s != "")
         CheckSymbol(s, out, startedAt);
     }
   if(IsStopped())
      return;
   out += "# every sampled day has ticks, + some days, . none, blank = not reached.\n"
          "A day counts when one of four 10-minute probes (02, 09, 13, 17 server time) holds ticks.\n"
          "This is a sample, not the Strategy Tester's own history quality figure.\n";

   string lines[];
   const int k = StringSplit(out, '\n', lines);
   for(int i = 0; i < k; i++)
      Print(lines[i]);
   if(InpShowOnChart)
      Comment(out);
  }
//+------------------------------------------------------------------+
