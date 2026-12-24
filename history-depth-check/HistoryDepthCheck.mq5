//+------------------------------------------------------------------+
//|                                            HistoryDepthCheck.mq5 |
//| How far back an EA or indicator can really read on each          |
//| timeframe, and where "Max bars in chart" cuts the history.       |
//+------------------------------------------------------------------+
#property copyright "Ghebanoaei Ciprian"
#property link      "https://www.mql5.com/en/users/ciprian252"
#property version   "1.01"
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
//| The chart table: labels in a fixed width font, because Comment() |
//| uses a proportional font and its columns do not line up          |
//+------------------------------------------------------------------+
#define OBJ_PREFIX "HDC_"
#define FONT_NAME  "Consolas"
#define FONT_SIZE  9
#define LABEL_MAX  63   // a label cannot show more characters than this
#define NOTE_COL   37   // the note starts after this many characters in a table row

int g_labels = 0;

void DrawLabel(const int x, const int y, const string text)
  {
   const string name = OBJ_PREFIX + IntegerToString(g_labels++);
   if(!ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0))
      return;
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_COLOR, ChartGetInteger(0, CHART_COLOR_FOREGROUND));
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetString(0, name, OBJPROP_FONT, FONT_NAME);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, FONT_SIZE);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
  }

//--- word wrap a text to LABEL_MAX characters, moving y down after each row
void DrawWrapped(const int x, int &y, const int rowHeight, string text)
  {
   while(StringLen(text) > LABEL_MAX)
     {
      int cut = LABEL_MAX;
      while(cut > 0 && StringGetCharacter(text, cut) != ' ')
         cut--;
      if(cut == 0)
         cut = LABEL_MAX;
      DrawLabel(x, y, StringSubstr(text, 0, cut));
      y += rowHeight;
      text = StringSubstr(text, cut);
      StringTrimLeft(text);
     }
   DrawLabel(x, y, text);
   y += rowHeight;
  }

bool IsTableRow(const string line)
  {
   for(int i = 0; i < ArraySize(TFS); i++)
      if(StringFind(line, TfName(TFS[i]) + " ") == 0)
         return true;
   return false;
  }

void ShowTable(const string &lines[], const int count)
  {
   uint tw = 0, th = 0;
   TextSetFont(FONT_NAME, -10 * FONT_SIZE);
   string sample = "";
   StringInit(sample, NOTE_COL, '0');
   TextGetSize(sample, tw, th);
   const int noteX = 10 + (int)tw;
   const int rowHeight = (int)th + 2;

   int y = 25;
   for(int i = 0; i < count; i++)
     {
      if(lines[i] == "")
         y += rowHeight;
      else
         if(IsTableRow(lines[i]) && StringLen(lines[i]) > NOTE_COL)
           {
            string head = StringSubstr(lines[i], 0, NOTE_COL);
            StringTrimRight(head);
            DrawLabel(10, y, head);
            DrawWrapped(noteX, y, rowHeight, StringSubstr(lines[i], NOTE_COL));
           }
         else
            DrawWrapped(10, y, rowHeight, lines[i]);
      // under the title, so it stays visible when the table is taller than the chart
      if(i == 0)
         DrawWrapped(10, y, rowHeight, "To remove this table: run again with \"show on chart\" = false.");
     }
   ChartRedraw();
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
   // lines of at most 63 characters, so the chart shows them unwrapped
   out += "Bars beyond \"Max bars in chart\" (Tools > Options > Charts)\n"
          "are not available to indicators, EAs or scripts on live charts.\n"
          "Raise the setting and restart the terminal, or read the history\n"
          "in smaller windows.\n";

   string lines[];
   int k = StringSplit(out, '\n', lines);
   for(int i = 0; i < k; i++)
      Print(lines[i]);
   Comment("");                       // text left on the chart by version 1.00
   ObjectsDeleteAll(0, OBJ_PREFIX);   // table left by a previous run
   if(InpShowOnChart)
      ShowTable(lines, k);
   else
      ChartRedraw();
  }
//+------------------------------------------------------------------+
