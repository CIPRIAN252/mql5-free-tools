//+------------------------------------------------------------------+
//|                                                    YearSplit.mq5 |
//|  Reads a Strategy Tester config (.ini) and writes one copy per    |
//|  calendar year (FromDate/ToDate and report name changed), plus a  |
//|  PowerShell file that runs them one after another.                |
//|  The script places no orders and does not start the tester.       |
//+------------------------------------------------------------------+
#property copyright "ciprian252"
#property link      "https://www.mql5.com/en/users/ciprian252"
#property version   "1.00"
#property script_show_inputs

input string   InpIniFile    = "MyTest.ini";        // Source tester config in MQL5\Files (or Common\Files)
input bool     InpCommon     = false;               // Read and write in the Common\Files folder
input datetime InpFrom       = D'2018.01.01';       // First day of the whole range
input datetime InpTo         = D'2026.12.31';       // Last day of the whole range
input bool     InpAddWhole   = true;                // Also write a run over the whole range
input string   InpOutFolder  = "YearSplit";         // Output subfolder

string g_lines[];   // lines of the source file, in order
string g_repDir = "";   // folder part of the original Report= value (kept), may be empty

//+------------------------------------------------------------------+
string Trim(string s)
  {
   StringTrimLeft(s);
   StringTrimRight(s);
   return s;
  }

//+------------------------------------------------------------------+
//| Key of a "Key=value" line, upper-case; "" if not a key line       |
//+------------------------------------------------------------------+
string KeyOf(const string line)
  {
   int eq = StringFind(line, "=");
   if(eq <= 0) return "";
   string k = Trim(StringSubstr(line, 0, eq));
   StringToUpper(k);
   return k;
  }

//+------------------------------------------------------------------+
bool IsSection(const string line, string &name)
  {
   string t = Trim(line);
   int n = StringLen(t);
   if(n < 3 || StringGetCharacter(t, 0) != '[' || StringGetCharacter(t, n - 1) != ']') return false;
   name = StringSubstr(t, 1, n - 2);
   StringToUpper(name);
   return true;
  }

//+------------------------------------------------------------------+
bool ReadIni(const string path, const int common)
  {
   int flags[2] = {FILE_UNICODE, FILE_ANSI};
   for(int f = 0; f < 2; f++)
     {
      int h = FileOpen(path, FILE_READ | FILE_TXT | flags[f] | common);
      if(h == INVALID_HANDLE)
        {
         PrintFormat("Cannot open %s (error %d). Copy the tester config into %s first.",
                     path, GetLastError(), (common ? "Common\\Files" : "MQL5\\Files"));
         return false;
        }
      ArrayResize(g_lines, 0);
      bool hasTester = false, inT = false;
      g_repDir = "";
      while(!FileIsEnding(h))
        {
         string s = FileReadString(h);
         while(StringLen(s) > 0 && StringGetCharacter(s, 0) > 127)   // byte-order mark
            s = StringSubstr(s, 1);
         string sec;
         if(IsSection(s, sec))
           {
            inT = (sec == "TESTER");
            if(inT) hasTester = true;
           }
         else if(inT && KeyOf(s) == "REPORT")
           {
            string v = Trim(StringSubstr(s, StringFind(s, "=") + 1));
            int bs = -1;
            for(int c = StringLen(v) - 1; c >= 0 && bs < 0; c--)
               if(StringGetCharacter(v, c) == '\\' || StringGetCharacter(v, c) == '/') bs = c;
            g_repDir = (bs >= 0 ? StringSubstr(v, 0, bs + 1) : "");
           }
         int n = ArraySize(g_lines);
         ArrayResize(g_lines, n + 1);
         g_lines[n] = s;
        }
      FileClose(h);
      if(hasTester) return true;
     }
   Print("No [Tester] section found in the file.");
   return false;
  }

//+------------------------------------------------------------------+
//| Missing [Tester] keys, written at the end of the section          |
//+------------------------------------------------------------------+
void WriteMissing(const int h, const string from, const string to, const string report,
                  const bool gFrom, const bool gTo, const bool gRep, const bool gRepl, const bool gShut)
  {
   if(!gFrom) FileWriteString(h, "FromDate=" + from + "\r\n");
   if(!gTo)   FileWriteString(h, "ToDate=" + to + "\r\n");
   if(!gRep)  FileWriteString(h, "Report=" + g_repDir + report + "\r\n");
   if(!gRepl) FileWriteString(h, "ReplaceReport=1\r\n");
   if(!gShut) FileWriteString(h, "ShutdownTerminal=1\r\n");
  }

//+------------------------------------------------------------------+
//| Write one variant: dates and report name replaced                 |
//+------------------------------------------------------------------+
bool WriteVariant(const string path, const int common, const datetime d1, const datetime d2, const string report)
  {
   int h = FileOpen(path, FILE_WRITE | FILE_TXT | FILE_ANSI | common);
   if(h == INVALID_HANDLE)
     {
      PrintFormat("Cannot write %s (error %d)", path, GetLastError());
      return false;
     }
   string from = TimeToString(d1, TIME_DATE);
   string to   = TimeToString(d2, TIME_DATE);
   bool gFrom = false, gTo = false, gRep = false, gRepl = false, gShut = false;
   // first pass: which keys already exist in [Tester]
   string sec = "";
   for(int i = 0; i < ArraySize(g_lines); i++)
     {
      string s;
      if(IsSection(g_lines[i], s)) { sec = s; continue; }
      if(sec != "TESTER") continue;
      string k = KeyOf(g_lines[i]);
      if(k == "FROMDATE") gFrom = true;
      else if(k == "TODATE") gTo = true;
      else if(k == "REPORT") gRep = true;
      else if(k == "REPLACEREPORT") gRepl = true;
      else if(k == "SHUTDOWNTERMINAL") gShut = true;
     }
   bool inTester = false, done = false;
   for(int i = 0; i < ArraySize(g_lines); i++)
     {
      string name;
      if(IsSection(g_lines[i], name))
        {
         if(inTester && !done)
           {
            WriteMissing(h, from, to, report, gFrom, gTo, gRep, gRepl, gShut);
            done = true;
           }
         inTester = (name == "TESTER");
         FileWriteString(h, g_lines[i] + "\r\n");
         continue;
        }
      string line = g_lines[i];
      if(inTester)
        {
         string k = KeyOf(line);
         if(k == "FROMDATE")              line = "FromDate=" + from;
         else if(k == "TODATE")           line = "ToDate=" + to;
         else if(k == "REPORT")           line = "Report=" + g_repDir + report;
         else if(k == "REPLACEREPORT")    line = "ReplaceReport=1";
         else if(k == "SHUTDOWNTERMINAL") line = "ShutdownTerminal=1";
        }
      FileWriteString(h, line + "\r\n");
     }
   if(inTester && !done)   // [Tester] was the last section
      WriteMissing(h, from, to, report, gFrom, gTo, gRep, gRepl, gShut);
   FileClose(h);
   return true;
  }

//+------------------------------------------------------------------+
void OnStart()
  {
   int common = (InpCommon ? FILE_COMMON : 0);
   datetime from = InpFrom, to = InpTo;
   if(from <= 0 || to <= from)
     {
      Print("InpTo must be later than InpFrom.");
      return;
     }
   if(!ReadIni(InpIniFile, common))
      return;

   string base = InpIniFile;
   int dot = StringFind(base, ".ini");
   if(dot > 0) base = StringSubstr(base, 0, dot);
   string folder = InpOutFolder + "\\" + base + "\\";

   // absolute path of the folder, needed by the command line
   string root = (InpCommon ? TerminalInfoString(TERMINAL_COMMONDATA_PATH) : TerminalInfoString(TERMINAL_DATA_PATH));
   string absFolder = root + (InpCommon ? "\\Files\\" : "\\MQL5\\Files\\") + folder;
   string exe = TerminalInfoString(TERMINAL_PATH) + "\\terminal64.exe";

   // MQL5 cannot create .bat or .cmd files (error 5002), so the runner is a PowerShell script
   string bat = "# Close MetaTrader 5 first: /config only works for a terminal that is not running.\r\n";
   bat += "# Each line starts the tester for one config and waits until it has finished.\r\n";
   bat += "# Reports are written where the Report= line of each config says.\r\n";
   string summary = "";
   int files = 0;

   MqlDateTime a, b;
   TimeToStruct(from, a);
   TimeToStruct(to, b);

   // whole range first, then each calendar year clipped to the range
   bool whole = (InpAddWhole && b.year > a.year);   // inside one year the whole run would repeat that year
   int total = (whole ? 1 : 0) + (b.year - a.year + 1);
   for(int n = 0; n < total; n++)
     {
      datetime d1, d2;
      string tag;
      int idx = n - (whole ? 1 : 0);
      if(idx < 0)
        { d1 = from; d2 = to; tag = "ALL"; }
      else
        {
         int y = a.year + idx;
         d1 = StringToTime(StringFormat("%d.01.01", y));
         d2 = StringToTime(StringFormat("%d.12.31", y));
         if(d1 < from) d1 = from;
         if(d2 > to)   d2 = to;
         tag = IntegerToString(y);
        }
      string fname = base + "_" + tag + ".ini";
      string report = base + "_" + tag;
      if(!WriteVariant(folder + fname, common, d1, d2, report)) continue;
      files++;
      string pExe = exe, pCfg = absFolder + fname;
      StringReplace(pExe, "'", "''");   // a single quote inside a PowerShell string is doubled
      StringReplace(pCfg, "'", "''");
      bat += "Start-Process -Wait -FilePath '" + pExe + "' -ArgumentList '/config:\"" + pCfg + "\"'\r\n";
      summary += StringFormat("%-22s %s .. %s\r\n", fname, TimeToString(d1, TIME_DATE), TimeToString(d2, TIME_DATE));
     }

   if(files == 0)
     {
      Print("No file written.");
      return;
     }
   bat += "Write-Host 'Done.'\r\n";

   int h = FileOpen(folder + "run_" + base + ".ps1", FILE_WRITE | FILE_TXT | FILE_ANSI | common);
   if(h != INVALID_HANDLE)
     {
      FileWriteString(h, bat);
      FileClose(h);
     }
   else
      PrintFormat("Cannot write the .ps1 file (error %d)", GetLastError());
   h = FileOpen(folder + base + "_summary.txt", FILE_WRITE | FILE_TXT | FILE_ANSI | common);
   if(h != INVALID_HANDLE)
     {
      FileWriteString(h, StringFormat("Source: %s   range %s .. %s\r\n\r\n", InpIniFile,
                                      TimeToString(from, TIME_DATE), TimeToString(to, TIME_DATE)));
      FileWriteString(h, summary);
      FileWriteString(h, StringFormat("\r\n%d tester configs and run_%s.ps1 written.\r\n", files, base));
      FileWriteString(h, "Close MetaTrader 5, then run the .ps1 in PowerShell:\r\n");
      FileWriteString(h, "  powershell -ExecutionPolicy Bypass -File run_" + base + ".ps1\r\n");
      FileClose(h);
     }

   PrintFormat("YearSplit: %d configs + run_%s.ps1 in %s", files, base, absFolder);
   Print(summary);
  }
//+------------------------------------------------------------------+
