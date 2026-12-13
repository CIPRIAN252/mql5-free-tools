//+------------------------------------------------------------------+
//|                                              PositionSizePanel.mq5 |
//| Risk-based position size calculator with an on-chart panel.      |
//| Enter risk, stop distance and R:R; the panel shows the lot size, |
//| the money at risk and draggable SL / TP lines. Orders are only   |
//| sent when you click BUY or SELL (never automatically).           |
//+------------------------------------------------------------------+
#property copyright "Ghebanoaei Ciprian"
#property link      "https://www.mql5.com/en/users/ciprian252"
#property version   "1.00"
#property description "Position Size Panel: calculates the lot size from your risk and stop distance, with draggable SL/TP lines and optional one-click BUY/SELL buttons."

#include <Trade\Trade.mqh>

enum ENUM_PSP_RISK { PSP_EQUITY_PCT  = 0, // % of equity
                     PSP_BALANCE_PCT = 1, // % of balance
                     PSP_FIXED_MONEY = 2  // Fixed money
                   };

input group "Risk"
input ENUM_PSP_RISK    Risk_Mode      = PSP_EQUITY_PCT; // Risk mode
input double           Risk_Value     = 1.0;            // Risk value (% or money)
input double           Default_SL_Pips= 20.0;           // Default SL distance on forex (pips)
input double           Default_SL_Points_Other = 500.0; // Default SL distance on gold, indices, other CFDs (points)
input double           Default_RR     = 2.0;            // Default R:R (0 = no TP)

input group "Lines"
input bool             Show_Lines     = true;           // Show SL / TP lines
input color            SL_Line_Color  = clrTomato;      // SL line colour
input color            TP_Line_Color  = clrLimeGreen;   // TP line colour

input group "Trading"
input bool             Allow_Trading_Buttons = true;    // Show BUY / SELL buttons
input ulong            Magic_Number   = 26111801;       // Magic number
input string           Order_Comment  = "PositionSizePanel"; // Order comment
input int              Slippage_Points= 20;             // Max slippage (points)

input group "Panel"
input ENUM_BASE_CORNER Panel_Corner   = CORNER_LEFT_UPPER; // Panel corner
input int              Panel_X        = 10;             // Panel X offset
input int              Panel_Y        = 25;             // Panel Y offset
input int              Panel_Font     = 9;              // Font size

#define PFX      "PSP1_"
#define BG_COL   C'24,28,40'
#define BTN_COL  C'60,66,84'
#define TXT_COL  clrSilver
#define OK_COL   clrLimeGreen
#define WARN_COL clrOrange
#define BAD_COL  clrTomato

#define N_BG    PFX "bg"
#define N_TITLE PFX "title"
#define N_EDRSK PFX "ed_risk"
#define N_EDSL  PFX "ed_sl"
#define N_EDRR  PFX "ed_rr"
#define N_LBRSK PFX "lb_risk"
#define N_LBSL  PFX "lb_sl"
#define N_LBRR  PFX "lb_rr"
#define N_LOT   PFX "out_lot"
#define N_MONEY PFX "out_money"
#define N_PIPV  PFX "out_pipv"
#define N_TP    PFX "out_tp"
#define N_STAT  PFX "out_stat"
#define N_BUY   PFX "btn_buy"
#define N_SELL  PFX "btn_sell"
#define N_LINES PFX "btn_lines"
#define N_LNSL  PFX "SL"
#define N_LNTP  PFX "TP"

CTrade trade;

// Working values (editable by the user)
double g_risk;           // risk value: percent or money
double g_slPips;         // SL distance in pips / points
double g_rr;             // reward to risk ratio
bool   g_long  = true;   // direction of the preview
bool   g_lines;          // lines visible

// Symbol / layout
double g_pip;            // price size of one pip (or point)
string g_unit;           // "pips" or "points"
bool   g_tester;
bool   g_mouseDown = false;  // left mouse button held (user may be dragging a line)
int    g_W, g_H, g_rh;

// Results of the last calculation
bool   g_ok;             // prices and loss per lot valid
double g_lot, g_lossLot, g_riskMoney, g_actualRisk, g_actualPct, g_minPct;
string g_stat;
color  g_statClr;

// Message shown after a button click
string   g_msg = "";
color    g_msgClr;
datetime g_msgUntil = 0;

//+------------------------------------------------------------------+
//| Helpers                                                          |
//+------------------------------------------------------------------+
int LotDigits()
  {
   double s = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   int d = 0;
   while(d < 8 && MathAbs(s * MathPow(10, d) - MathRound(s * MathPow(10, d))) > 1e-9)
      d++;
   return d;
  }

bool PctMode() { return Risk_Mode != PSP_FIXED_MONEY; }

void Msg(const string text, const color c)
  {
   g_msg = text;
   g_msgClr = c;
   g_msgUntil = TimeLocal() + 10;
   Print("PositionSizePanel: ", text);
  }

double ParseNumber(string t)
  {
   StringReplace(t, ",", ".");
   StringTrimLeft(t);
   StringTrimRight(t);
   return StringToDouble(t);
  }

//+------------------------------------------------------------------+
//| Object builders (positions are local to the panel)               |
//+------------------------------------------------------------------+
void Place(const ENUM_OBJECT type, const string name, const int lx, const int ly, const int w, const int h)
  {
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, type, 0, 0, 0);
   bool lbl    = (type == OBJ_LABEL);
   bool right  = (Panel_Corner == CORNER_RIGHT_UPPER || Panel_Corner == CORNER_RIGHT_LOWER);
   bool bottom = (Panel_Corner == CORNER_LEFT_LOWER  || Panel_Corner == CORNER_RIGHT_LOWER);
   // every object is anchored at its upper-left point, also in the right/bottom corners
   int x = right  ? g_W - lx : lx;
   int y = bottom ? g_H - ly : ly;
   ObjectSetInteger(0, name, OBJPROP_CORNER, Panel_Corner);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, Panel_X + x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, Panel_Y + y);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
   if(lbl)
     {
      ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
      ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, name, OBJPROP_FONTSIZE, Panel_Font);
      ObjectSetInteger(0, name, OBJPROP_COLOR, TXT_COL);
     }
   else
     {
      ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
      ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
     }
  }

void MakeLabel(const string name, const string text, const int lx, const int ly)
  {
   Place(OBJ_LABEL, name, lx, ly, 0, 0);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
  }

void MakeEdit(const string name, const int lx, const int ly, const int w, const int h)
  {
   Place(OBJ_EDIT, name, lx, ly, w, h);
   ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, Panel_Font);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clrWhite);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, BTN_COL);
   ObjectSetInteger(0, name, OBJPROP_BORDER_COLOR, clrDimGray);
   ObjectSetInteger(0, name, OBJPROP_ALIGN, ALIGN_CENTER);
   ObjectSetInteger(0, name, OBJPROP_READONLY, false);
  }

void MakeButton(const string name, const string text, const int lx, const int ly, const int w, const int h)
  {
   Place(OBJ_BUTTON, name, lx, ly, w, h);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, Panel_Font);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clrWhite);
   ObjectSetInteger(0, name, OBJPROP_BORDER_COLOR, clrDimGray);
   ObjectSetInteger(0, name, OBJPROP_STATE, false);
  }

void BuildPanel()
  {
   g_rh = Panel_Font * 2 + 6;
   g_W  = MathMax(260, Panel_Font * 31);
   g_H  = 32 + 9 * g_rh + 6;
   int ew = 90, eh = g_rh - 4;

   Place(OBJ_RECTANGLE_LABEL, N_BG, 0, 0, g_W, g_H);
   ObjectSetInteger(0, N_BG, OBJPROP_BGCOLOR, BG_COL);
   ObjectSetInteger(0, N_BG, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, N_BG, OBJPROP_COLOR, clrDimGray);

   MakeLabel(N_TITLE, "POSITION SIZE PANEL", 10, 8);
   ObjectSetInteger(0, N_TITLE, OBJPROP_COLOR, clrWhite);

   MakeLabel(N_LBRSK, "", 10, 32 + 2);
   MakeEdit(N_EDRSK, g_W - ew - 10, 32, ew, eh);
   MakeLabel(N_LBSL, "", 10, 32 + g_rh + 2);
   MakeEdit(N_EDSL, g_W - ew - 10, 32 + g_rh, ew, eh);
   MakeLabel(N_LBRR, "", 10, 32 + 2 * g_rh + 2);
   MakeEdit(N_EDRR, g_W - ew - 10, 32 + 2 * g_rh, ew, eh);

   MakeLabel(N_LOT,   "", 10, 32 + 3 * g_rh + 2);
   MakeLabel(N_MONEY, "", 10, 32 + 4 * g_rh + 2);
   MakeLabel(N_PIPV,  "", 10, 32 + 5 * g_rh + 2);
   MakeLabel(N_TP,    "", 10, 32 + 6 * g_rh + 2);
   MakeLabel(N_STAT,  "", 10, 32 + 7 * g_rh + 2);

   int by = 32 + 8 * g_rh, gap = 5, bw = (g_W - 20 - 2 * gap) / 3;
   if(Allow_Trading_Buttons)
     {
      MakeButton(N_BUY,  "BUY",  10, by, bw, eh);
      MakeButton(N_SELL, "SELL", 10 + bw + gap, by, bw, eh);
     }
   MakeButton(N_LINES, "Lines", 10 + 2 * (bw + gap), by, bw, eh);
  }

//+------------------------------------------------------------------+
//| Lines                                                            |
//+------------------------------------------------------------------+
void SetLine(const string name, const double price, const color c, const string tip)
  {
   if(ObjectFind(0, name) < 0)
     {
      ObjectCreate(0, name, OBJ_HLINE, 0, 0, price);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, true);
      ObjectSetInteger(0, name, OBJPROP_SELECTED, true);
      ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DASH);
      ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, name, OBJPROP_BACK, true);   // keep the lines behind the panel
      ObjectSetInteger(0, name, OBJPROP_COLOR, c);
      ObjectSetString(0, name, OBJPROP_TEXT, tip);
      ObjectSetString(0, name, OBJPROP_TOOLTIP, tip + " (drag to change)");
     }
   ObjectSetDouble(0, name, OBJPROP_PRICE, NormalizeDouble(price, _Digits));
  }

void DeleteLines()
  {
   ObjectDelete(0, N_LNSL);
   ObjectDelete(0, N_LNTP);
  }

// Anchor the lines at the current price using the current SL / R:R.
void PlaceLines()
  {
   if(!g_lines)
     {
      DeleteLines();
      return;
     }
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   if(bid <= 0 || ask <= 0 || g_pip <= 0)
      return;
   double entry = g_long ? ask : bid;
   double d = g_slPips * g_pip;
   SetLine(N_LNSL, g_long ? entry - d : entry + d, SL_Line_Color, "SL");
   if(g_rr > 0)
      SetLine(N_LNTP, g_long ? entry + g_rr * d : entry - g_rr * d, TP_Line_Color, "TP");
   else
      ObjectDelete(0, N_LNTP);
  }

//+------------------------------------------------------------------+
//| Calculation                                                      |
//+------------------------------------------------------------------+
void Waiting()
  {
   g_ok = false;
   g_lot = 0;
   g_stat = "waiting for prices";
   g_statClr = WARN_COL;
  }

void Compute()
  {
   g_ok = false; g_lot = 0; g_lossLot = 0; g_riskMoney = 0;
   g_actualRisk = 0; g_actualPct = 0; g_minPct = 0;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   if(bid <= 0 || ask <= 0 || g_pip <= 0 || g_slPips <= 0)
     {
      Waiting();
      return;
     }
   double entry = g_long ? ask : bid;
   double sl = g_long ? entry - g_slPips * g_pip : entry + g_slPips * g_pip;
   if(sl <= 0)
     {
      Waiting();
      g_stat = "SL distance too large";
      g_statClr = BAD_COL;
      return;
     }
   double profit = 0;
   if(!OrderCalcProfit(g_long ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, entry, sl, profit))
     {
      Waiting();
      return;
     }
   g_lossLot = MathAbs(profit);
   if(g_lossLot <= 0)
     {
      Waiting();
      return;
     }
   double eq  = AccountInfoDouble(ACCOUNT_EQUITY);
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   if(Risk_Mode == PSP_EQUITY_PCT)       g_riskMoney = eq * g_risk / 100.0;
   else if(Risk_Mode == PSP_BALANCE_PCT) g_riskMoney = bal * g_risk / 100.0;
   else                                  g_riskMoney = g_risk;

   double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vmax = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0) step = vmin;
   if(step <= 0 || vmin <= 0)
     {
      Waiting();
      return;
     }
   g_ok = true;
   double lots = MathFloor(g_riskMoney / g_lossLot / step + 1e-9) * step;
   lots = MathMin(lots, vmax);
   if(lots < vmin - 1e-12)
     {
      g_minPct = eq > 0 ? vmin * g_lossLot / eq * 100.0 : 0;
      g_stat = "min lot risks " + DoubleToString(g_minPct, 2) + "% - trade skipped";
      g_statClr = BAD_COL;
      return;
     }
   g_lot = NormalizeDouble(lots, LotDigits());
   g_actualRisk = g_lot * g_lossLot;
   g_actualPct = eq > 0 ? g_actualRisk / eq * 100.0 : 0;
   g_stat = "OK";
   g_statClr = OK_COL;
  }

//+------------------------------------------------------------------+
//| Panel update                                                     |
//+------------------------------------------------------------------+
void Txt(const string name, const string s, const color c)
  {
   if(ObjectGetString(0, name, OBJPROP_TEXT) != s)
      ObjectSetString(0, name, OBJPROP_TEXT, s);
   ObjectSetInteger(0, name, OBJPROP_COLOR, c);
  }

// Copy the working values into the edit boxes and labels.
void SyncEdits()
  {
   string cur = AccountInfoString(ACCOUNT_CURRENCY);
   ObjectSetString(0, N_LBRSK, OBJPROP_TEXT, PctMode() ? (Risk_Mode == PSP_EQUITY_PCT ? "Risk (% equity)" : "Risk (% balance)")
                                                       : "Risk (" + cur + ")");
   ObjectSetString(0, N_LBSL, OBJPROP_TEXT, "SL distance (" + g_unit + ")");
   ObjectSetString(0, N_LBRR, OBJPROP_TEXT, "R:R (0 = no TP)");
   ObjectSetString(0, N_EDRSK, OBJPROP_TEXT, DoubleToString(g_risk, 2));
   ObjectSetString(0, N_EDSL,  OBJPROP_TEXT, DoubleToString(g_slPips, 1));
   ObjectSetString(0, N_EDRR,  OBJPROP_TEXT, DoubleToString(g_rr, 2));
  }

void Refresh()
  {
   if(g_tester)   // keep the tester fast: update about once a minute
     {
      static datetime last = 0;
      datetime now = TimeCurrent();
      if(now - last < 60)
         return;
      last = now;
     }
   Compute();
   // the lines follow the price (same distance), except while the user is dragging one
   if(g_lines && (!g_mouseDown || ObjectFind(0, N_LNSL) < 0))
      PlaceLines();

   string cur = AccountInfoString(ACCOUNT_CURRENCY);
   string dir = g_long ? "LONG" : "SHORT";
   bool canTrade = g_ok && g_lot > 0;

   Txt(N_LOT, "Lot size (" + dir + "): " + (canTrade ? DoubleToString(g_lot, LotDigits()) : "--"),
       canTrade ? clrWhite : TXT_COL);
   if(canTrade)
      Txt(N_MONEY, "Risk: " + DoubleToString(g_actualRisk, 2) + " " + cur + " (" + DoubleToString(g_actualPct, 2) + "% eq)", TXT_COL);
   else if(g_ok)
      Txt(N_MONEY, "Min lot risk: " + DoubleToString(g_minPct, 2) + "% of equity", BAD_COL);
   else
      Txt(N_MONEY, "Risk: --", TXT_COL);
   Txt(N_PIPV, g_ok ? "1 lot: " + DoubleToString(g_lossLot / g_slPips, 2) + " " + cur + " per " + StringSubstr(g_unit, 0, StringLen(g_unit) - 1)
                    : "1 lot: --", TXT_COL);
   Txt(N_TP, g_rr > 0 ? "TP distance: " + DoubleToString(g_rr * g_slPips, 1) + " " + g_unit : "TP distance: none", TXT_COL);

   if(g_msg != "" && TimeLocal() < g_msgUntil)
      Txt(N_STAT, g_msg, g_msgClr);
   else
      Txt(N_STAT, g_stat, g_statClr);

   if(Allow_Trading_Buttons)
     {
      ObjectSetInteger(0, N_BUY,  OBJPROP_BGCOLOR, !canTrade ? C'40,44,56' : (g_long ? C'0,120,60' : BTN_COL));
      ObjectSetInteger(0, N_SELL, OBJPROP_BGCOLOR, !canTrade ? C'40,44,56' : (!g_long ? C'170,50,50' : BTN_COL));
      ObjectSetInteger(0, N_BUY,  OBJPROP_COLOR, canTrade ? clrWhite : clrGray);
      ObjectSetInteger(0, N_SELL, OBJPROP_COLOR, canTrade ? clrWhite : clrGray);
     }
   ObjectSetInteger(0, N_LINES, OBJPROP_BGCOLOR, g_lines ? C'30,90,130' : BTN_COL);
   ObjectSetInteger(0, N_LINES, OBJPROP_COLOR, clrWhite);
   if(!g_tester)
      ChartRedraw();
  }

//+------------------------------------------------------------------+
//| Trading                                                          |
//+------------------------------------------------------------------+
void SendOrder(const bool buy)
  {
   g_long = buy;
   g_msg = "";
   Compute();
   PlaceLines();
   if(g_tester)
     {
      Msg("trading is disabled in the tester", BAD_COL);
      return;
     }
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
     {
      Msg("algo trading is off in the terminal", BAD_COL);
      return;
     }
   if(!MQLInfoInteger(MQL_TRADE_ALLOWED) || !AccountInfoInteger(ACCOUNT_TRADE_ALLOWED) || !AccountInfoInteger(ACCOUNT_TRADE_EXPERT))
     {
      Msg("trading is not allowed for this EA or account", BAD_COL);
      return;
     }
   if(!g_ok)
     {
      Msg("waiting for prices", WARN_COL);
      return;
     }
   double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   if(g_lot < vmin || g_lot <= 0)
     {
      Msg(g_stat, BAD_COL);
      return;
     }
   double stops  = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   double slDist = g_slPips * g_pip;
   double tpDist = g_rr * slDist;
   if(slDist + _Point * 0.5 < stops || (g_rr > 0 && tpDist + _Point * 0.5 < stops))
     {
      Msg("SL/TP closer than the broker stops level (" + DoubleToString(stops / g_pip, 1) + " " + g_unit + ")", BAD_COL);
      return;
     }
   double price = SymbolInfoDouble(_Symbol, buy ? SYMBOL_ASK : SYMBOL_BID);
   double margin = 0;
   if(price <= 0 || !OrderCalcMargin(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, g_lot, price, margin))
     {
      Msg("margin calculation failed", BAD_COL);
      return;
     }
   if(margin > AccountInfoDouble(ACCOUNT_MARGIN_FREE))
     {
      Msg("not enough free margin (" + DoubleToString(margin, 2) + " needed)", BAD_COL);
      return;
     }
   double sl = NormalizeDouble(buy ? price - slDist : price + slDist, _Digits);
   double tp = g_rr > 0 ? NormalizeDouble(buy ? price + tpDist : price - tpDist, _Digits) : 0.0;

   bool sent = buy ? trade.Buy(g_lot, _Symbol, 0.0, sl, tp, Order_Comment)
                   : trade.Sell(g_lot, _Symbol, 0.0, sl, tp, Order_Comment);
   uint rc = trade.ResultRetcode();
   if(sent && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_DONE_PARTIAL || rc == TRADE_RETCODE_PLACED))
      Msg((buy ? "BUY " : "SELL ") + DoubleToString(g_lot, LotDigits()) + " sent, retcode " + IntegerToString((int)rc), OK_COL);
   else
      Msg("order failed: " + trade.ResultRetcodeDescription() + " (" + IntegerToString((int)rc) + ")", BAD_COL);
  }

//+------------------------------------------------------------------+
//| Chart event handlers                                             |
//+------------------------------------------------------------------+
void HandleEdit(const string name)
  {
   double v = ParseNumber(ObjectGetString(0, name, OBJPROP_TEXT));
   if(name == N_EDRSK && v > 0 && (!PctMode() || v < 100)) g_risk = v;
   if(name == N_EDSL  && v > 0)                            g_slPips = v;
   if(name == N_EDRR  && v >= 0)                           g_rr = v;
   PlaceLines();
   SyncEdits();   // also restores the previous value after invalid input
  }

void HandleDrag(const string name)
  {
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   if(bid <= 0 || ask <= 0 || g_pip <= 0)
      return;
   double p = ObjectGetDouble(0, name, OBJPROP_PRICE);
   if(name == N_LNSL)
     {
      bool lg = (p < bid);
      double dist = MathAbs((lg ? ask : bid) - p);
      if(dist >= g_pip * 0.1)
        {
         g_long = lg;
         g_slPips = NormalizeDouble(dist / g_pip, 1);
        }
     }
   else if(name == N_LNTP)
     {
      double dist = g_long ? p - ask : bid - p;
      if(dist > 0)
         g_rr = NormalizeDouble(dist / (g_slPips * g_pip), 2);
     }
   PlaceLines();
   SyncEdits();
  }

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   if(id == CHARTEVENT_MOUSE_MOVE)
     {
      g_mouseDown = (((int)StringToInteger(sparam)) & 1) != 0;
      return;
     }
   if(id == CHARTEVENT_OBJECT_ENDEDIT && StringFind(sparam, PFX) == 0)
      HandleEdit(sparam);
   else if(id == CHARTEVENT_OBJECT_DRAG && StringFind(sparam, PFX) == 0)
      HandleDrag(sparam);
   else if(id == CHARTEVENT_OBJECT_CLICK && StringFind(sparam, PFX) == 0)
     {
      if(sparam == N_LINES)
        {
         g_lines = !g_lines;
         PlaceLines();
        }
      else if(Allow_Trading_Buttons && (sparam == N_BUY || sparam == N_SELL))
         SendOrder(sparam == N_BUY);
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
     }
   else
      return;
   Refresh();
  }

//+------------------------------------------------------------------+
//| Init / Deinit / Tick / Timer                                     |
//+------------------------------------------------------------------+
int OnInit()
  {
   if(Risk_Value <= 0 || (Risk_Mode != PSP_FIXED_MONEY && Risk_Value >= 100))
     {
      Print("PositionSizePanel: Risk_Value must be > 0 (and below 100 for percent modes).");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(Default_SL_Pips <= 0 || Default_SL_Points_Other <= 0)
     {
      Print("PositionSizePanel: the default SL distances must be > 0.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(Default_RR < 0)
     {
      Print("PositionSizePanel: Default_RR must be >= 0.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(Panel_Font < 6 || Panel_Font > 24)
     {
      Print("PositionSizePanel: Panel_Font must be between 6 and 24.");
      return INIT_PARAMETERS_INCORRECT;
     }

   g_tester = (bool)MQLInfoInteger(MQL_TESTER);
   long calc = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_CALC_MODE);
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   bool forex = (calc == SYMBOL_CALC_MODE_FOREX);
   g_pip  = (forex && (digits == 3 || digits == 5)) ? 10.0 * _Point : _Point;
   g_unit = forex ? "pips" : "points";

   g_risk   = Risk_Value;
   g_slPips = forex ? Default_SL_Pips : Default_SL_Points_Other;
   g_rr     = Default_RR;
   g_lines  = Show_Lines;
   g_long   = true;

   trade.SetExpertMagicNumber(Magic_Number);
   trade.SetDeviationInPoints((ulong)MathMax(0, Slippage_Points));
   trade.SetTypeFillingBySymbol(_Symbol);

   BuildPanel();
   SyncEdits();
   PlaceLines();
   Refresh();
   if(!g_tester)
     {
      ChartSetInteger(0, CHART_EVENT_MOUSE_MOVE, true);
      EventSetTimer(1);
     }
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   ObjectsDeleteAll(0, PFX);
   if(!g_tester)
      ChartRedraw();
  }

void OnTick()
  {
   Refresh();
  }

void OnTimer()
  {
   Refresh();
  }
//+------------------------------------------------------------------+
