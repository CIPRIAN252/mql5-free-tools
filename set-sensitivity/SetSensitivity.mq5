//+------------------------------------------------------------------+
//|                                               SetSensitivity.mq5 |
//|  Reads an EA preset (.set) and writes presets for a parameter     |
//|  sensitivity check: one file per numeric input, where only that   |
//|  input is optimized in a +/- band around its value, plus one file |
//|  where all of them are optimized together (for genetic search).   |
//|  The script places no orders and changes no settings.             |
//+------------------------------------------------------------------+
#property copyright "ciprian252"
#property link      "https://www.mql5.com/en/users/ciprian252"
#property version   "1.00"
#property script_show_inputs

input string InpSetFile    = "MyEA.set";   // Source preset in MQL5\Files (or Common\Files)
input bool   InpCommon     = false;        // Read and write in the Common\Files folder
input double InpBandPct    = 20.0;         // Band around each value, percent (+/-)
input int    InpPoints     = 5;            // Values per input inside the band (odd number keeps the original)
input string InpExclude    = "Magic,Tester_,Max_Lots"; // Skip inputs whose name contains any of these (comma-separated)
input string InpOutFolder  = "SetSensitivity";         // Output subfolder

//--- one input line of the preset
struct SetLine
  {
   string name;
   string value;     // current value as written
   string tail;      // original "||start||step||stop||Y/N" part, may be empty
   bool   numeric;   // value is a number (not bool, not text)
   bool   isInt;     // value written without a decimal point
   bool   used;      // will be varied
   double lo, step, hi;
   int    count;     // number of values in the band
  };

SetLine g_lines[];
string  g_comments[];   // lines starting with ';' kept in every output

//+------------------------------------------------------------------+
bool IsNumber(const string s)
  {
   int n = StringLen(s);
   if(n == 0) return false;
   int digits = 0, dots = 0;
   for(int i = 0; i < n; i++)
     {
      ushort c = StringGetCharacter(s, i);
      if(c >= '0' && c <= '9') { digits++; continue; }
      if(c == '.') { dots++; continue; }
      if((c == '-' || c == '+') && i == 0) continue;
      return false;
     }
   return digits > 0 && dots <= 1;
  }

//+------------------------------------------------------------------+
bool IsExcluded(const string name)
  {
   string parts[];
   int k = StringSplit(InpExclude, ',', parts);
   for(int i = 0; i < k; i++)
     {
      string p = parts[i];
      StringTrimLeft(p);
      StringTrimRight(p);
      if(p != "" && StringFind(name, p) >= 0) return true;
     }
   return false;
  }

//+------------------------------------------------------------------+
string Num(const double v, const bool isInt)
  {
   if(isInt) return IntegerToString((long)MathRound(v));
   string s = DoubleToString(v, 8);
   while(StringLen(s) > 1 && StringGetCharacter(s, StringLen(s) - 1) == '0')
      s = StringSubstr(s, 0, StringLen(s) - 1);
   if(StringGetCharacter(s, StringLen(s) - 1) == '.')
      s = StringSubstr(s, 0, StringLen(s) - 1);
   return s;
  }

//+------------------------------------------------------------------+
//| Band for one input: lo..hi with a step giving InpPoints values    |
//+------------------------------------------------------------------+
void MakeBand(SetLine &l)
  {
   double v = StringToDouble(l.value);
   l.used = false;
   l.count = 1;
   if(!l.numeric || v == 0.0 || IsExcluded(l.name)) return;

   double d   = MathAbs(v) * InpBandPct / 100.0;   // half-width of the band
   int    pts = MathMax(2, InpPoints);

   if(l.isInt)
     {
      // integer grid centred on the value: v - k*step .. v + k*step, never wider than the band
      int half = MathMax(1, (pts - 1) / 2);
      double st = MathMax(1.0, MathFloor(d / half));
      int k = (int)MathMin(half, MathFloor(d / st + 1e-9));
      if(k < 1) return;                              // band too narrow for an integer
      l.lo = v - k * st; l.step = st; l.hi = v + k * st;
      l.count = 2 * k + 1;
     }
   else
     {
      // pts values evenly spread over v-d .. v+d (an odd count keeps the original value)
      l.lo = v - d; l.step = 2.0 * d / (pts - 1); l.hi = v + d;
      l.count = pts;
      if(StringToDouble(Num(l.step, false)) <= 0.0) return;   // value too small for 8 decimals
     }
   l.used = (l.count > 1);
  }

//+------------------------------------------------------------------+
bool ParseLine(string line)
  {
   // drop a byte-order mark or any other non-ASCII prefix (input names are plain ASCII)
   while(StringLen(line) > 0 && StringGetCharacter(line, 0) > 127)
      line = StringSubstr(line, 1);
   StringTrimLeft(line);
   StringTrimRight(line);
   if(line == "") return false;
   if(StringGetCharacter(line, 0) == ';')
     {
      int c = ArraySize(g_comments);
      ArrayResize(g_comments, c + 1);
      g_comments[c] = line;
      return false;
     }
   int eq = StringFind(line, "=");
   if(eq <= 0) return false;

   SetLine l;
   l.name = StringSubstr(line, 0, eq);
   string rest = StringSubstr(line, eq + 1);
   int bar = StringFind(rest, "||");
   l.value = (bar >= 0 ? StringSubstr(rest, 0, bar) : rest);
   l.tail  = (bar >= 0 ? StringSubstr(rest, bar) : "");
   // in a tester preset numeric and bool inputs have the "||" tail, text inputs do not
   l.numeric = (bar >= 0 && IsNumber(l.value));
   // a double input saved as "2" still shows decimals in its range ("2||0.5||0.1||5.0||N")
   l.isInt   = (StringFind(l.value, ".") < 0 && StringFind(l.tail, ".") < 0);
   l.used = false; l.lo = 0; l.step = 0; l.hi = 0; l.count = 1;

   int n = ArraySize(g_lines);
   ArrayResize(g_lines, n + 1);
   g_lines[n] = l;
   return true;
  }

//+------------------------------------------------------------------+
bool ReadSet(const string path, const int common)
  {
   ArrayResize(g_lines, 0);
   ArrayResize(g_comments, 0);
   // presets saved by MetaTrader 5 are UTF-16; a copy edited in another editor may be UTF-8/ANSI
   int flags[2] = {FILE_UNICODE, FILE_ANSI};
   for(int f = 0; f < 2; f++)
     {
      int h = FileOpen(path, FILE_READ | FILE_TXT | flags[f] | common);
      if(h == INVALID_HANDLE)
        {
         PrintFormat("Cannot open %s (error %d). Copy the preset into %s first.",
                     path, GetLastError(), (common ? "Common\\Files" : "MQL5\\Files"));
         return false;
        }
      ArrayResize(g_lines, 0);
      ArrayResize(g_comments, 0);
      while(!FileIsEnding(h))
         ParseLine(FileReadString(h));
      FileClose(h);
      if(ArraySize(g_lines) > 0) return true;
     }
   return false;
  }

//+------------------------------------------------------------------+
//| Line text: optimized (with band) or fixed                         |
//+------------------------------------------------------------------+
string LineText(const SetLine &l, const bool optimize)
  {
   if(l.tail == "") return l.name + "=" + l.value;                 // text input
   if(optimize && l.used)
      return l.name + "=" + l.value + "||" + Num(l.lo, l.isInt) + "||" +
             Num(l.step, l.isInt) + "||" + Num(l.hi, l.isInt) + "||Y";
   // keep the original range, switch optimization off
   string t = l.tail;
   int p = StringLen(t);
   ushort c = StringGetCharacter(t, p - 1);
   if(c == 'Y' || c == 'N') t = StringSubstr(t, 0, p - 1) + "N";
   return l.name + "=" + l.value + t;
  }

//+------------------------------------------------------------------+
bool WriteSet(const string path, const int common, const int onlyIndex)
  {
   int h = FileOpen(path, FILE_WRITE | FILE_TXT | FILE_UNICODE | common);
   if(h == INVALID_HANDLE)
     {
      PrintFormat("Cannot write %s (error %d)", path, GetLastError());
      return false;
     }
   FileWriteString(h, "; generated by SetSensitivity from " + InpSetFile + "\r\n");
   for(int i = 0; i < ArraySize(g_comments); i++)
      FileWriteString(h, g_comments[i] + "\r\n");
   for(int i = 0; i < ArraySize(g_lines); i++)
     {
      bool opt = (onlyIndex < 0) || (onlyIndex == i);
      FileWriteString(h, LineText(g_lines[i], opt) + "\r\n");
     }
   FileClose(h);
   return true;
  }

//+------------------------------------------------------------------+
void OnStart()
  {
   int common = (InpCommon ? FILE_COMMON : 0);
   if(InpBandPct <= 0.0 || InpBandPct >= 100.0)
     {
      Print("InpBandPct must be between 0 and 100.");
      return;
     }
   if(!ReadSet(InpSetFile, common))
     {
      Print("No inputs read. Check the file name and folder.");
      return;
     }

   string base = InpSetFile;
   int dot = StringFind(base, ".set");
   if(dot > 0) base = StringSubstr(base, 0, dot);
   string folder = InpOutFolder + "\\" + base + "\\";

   int files = 0, used = 0, runs = 0;
   double total = 1.0;
   string report = "";
   for(int i = 0; i < ArraySize(g_lines); i++)
     {
      MakeBand(g_lines[i]);
      if(!g_lines[i].used) continue;
      used++;
      runs  += g_lines[i].count;
      total *= g_lines[i].count;
      if(WriteSet(folder + base + "_" + g_lines[i].name + ".set", common, i)) files++;
      report += StringFormat("%-24s value %-10s range %s .. %s step %s  (%d runs)\r\n",
                             g_lines[i].name, g_lines[i].value,
                             Num(g_lines[i].lo, g_lines[i].isInt), Num(g_lines[i].hi, g_lines[i].isInt),
                             Num(g_lines[i].step, g_lines[i].isInt), g_lines[i].count);
     }

   if(used == 0)
     {
      Print("No numeric input to vary (zero values, text, bool and excluded names are skipped).");
      return;
     }
   WriteSet(folder + base + "_ALL.set", common, -1);

   int h = FileOpen(folder + base + "_summary.txt", FILE_WRITE | FILE_TXT | FILE_ANSI | common);
   if(h != INVALID_HANDLE)
     {
      FileWriteString(h, StringFormat("Source: %s   band +/-%.1f%%   values per input: %d\r\n\r\n",
                                      InpSetFile, InpBandPct, InpPoints));
      FileWriteString(h, report);
      FileWriteString(h, StringFormat("\r\nOne input at a time: %d files, %d runs in total.\r\n", files, runs));
      FileWriteString(h, StringFormat("All inputs together (_ALL.set): %.0f combinations - use the genetic optimizer.\r\n", total));
      FileWriteString(h, "\r\nCopy the .set files into MQL5\\Profiles\\Tester to load them from the Inputs tab.\r\n");
      FileClose(h);
     }

   PrintFormat("SetSensitivity: %d inputs varied, %d one-at-a-time files + _ALL.set in %s%s",
               used, files, (InpCommon ? "Common\\Files\\" : "MQL5\\Files\\"), folder);
   Print(report);
  }
//+------------------------------------------------------------------+
