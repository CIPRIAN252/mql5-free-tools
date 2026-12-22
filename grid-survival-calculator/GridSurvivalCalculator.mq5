//+------------------------------------------------------------------+
//|                                       GridSurvivalCalculator.mq5 |
//|                                                        ciprian252 |
//+------------------------------------------------------------------+
#property copyright   "ciprian252"
#property version     "1.00"
#property description "Grid / martingale survival calculator. Enter the first lot, the lot multiplier,"
#property description "the distance between levels and the number of levels. The script reports how many"
#property description "levels your account can open and at which price the broker's stop out closes everything."
#property description "Uses your account balance, leverage, margin and stop-out settings. It places no orders."
#property script_show_inputs

enum ENUM_GSC_SIDE
  {
   GSC_BUY  = 0,  // Buy grid (levels below the first entry)
   GSC_SELL = 1   // Sell grid (levels above the first entry)
  };

input string        InpSymbol          = "";        // Symbol (empty = chart symbol)
input ENUM_GSC_SIDE InpSide            = GSC_BUY;   // Grid direction
input double        InpFirstLot        = 0.10;      // Lot of the first level
input double        InpLotMultiplier   = 1.5;       // Lot multiplier per level
input int           InpMaxLevels       = 10;        // Number of levels (including the first)
input double        InpStepPoints      = 300;       // Distance between level 1 and 2 (points)
input double        InpStepGrowth      = 1.0;       // Each next distance = previous x this (1 = equal)
input double        InpFirstPrice      = 0;         // First entry price (0 = current price)
input double        InpBalance         = 0;         // Account balance to test (0 = real balance)
input double        InpStopOutPercent  = 0;         // Stop-out margin level in % (0 = account value)
input bool          InpDrawLines       = true;      // Draw level and stop-out lines on the chart

#define GSC_PREFIX "GSC_"

//+------------------------------------------------------------------+
//| Lot rounded to the symbol's volume step and limits               |
//+------------------------------------------------------------------+
double NormalizeLot(const string sym, const double v)
  {
   double step = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);
   double vmin = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN);
   double vmax = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
   if(step <= 0.0)
      step = 0.01;
   double r = MathFloor(v / step + 0.5) * step;
   if(r < vmin)
      r = vmin;
   if(vmax > 0.0 && r > vmax)
      r = vmax;
   int digits = (int)MathMax(0.0, MathRound(-MathLog10(step)));
   return NormalizeDouble(r, digits);
  }

//+------------------------------------------------------------------+
//| Remove the lines drawn by a previous run                         |
//+------------------------------------------------------------------+
void RemoveOldLines()
  {
   for(int i = ObjectsTotal(0, 0, -1) - 1; i >= 0; i--)
     {
      string name = ObjectName(0, i, 0, -1);
      if(StringFind(name, GSC_PREFIX) == 0)
         ObjectDelete(0, name);
     }
  }

//+------------------------------------------------------------------+
void DrawLine(const string name, const double price, const color clr, const int width, const string tip)
  {
   if(ObjectCreate(0, name, OBJ_HLINE, 0, 0, price))
     {
      ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
      ObjectSetInteger(0, name, OBJPROP_WIDTH, width);
      ObjectSetInteger(0, name, OBJPROP_STYLE, width > 1 ? STYLE_SOLID : STYLE_DOT);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetString(0, name, OBJPROP_TOOLTIP, tip);
     }
   //--- short text label a few bars from the right edge, just above the line
   string lbl = name + "_t";
   datetime t = iTime(_Symbol, _Period, MathMin(20, Bars(_Symbol, _Period) - 1));
   if(ObjectCreate(0, lbl, OBJ_TEXT, 0, t, price))
     {
      ObjectSetString(0, lbl, OBJPROP_TEXT, tip);
      ObjectSetInteger(0, lbl, OBJPROP_COLOR, clr);
      ObjectSetInteger(0, lbl, OBJPROP_FONTSIZE, 9);
      ObjectSetInteger(0, lbl, OBJPROP_ANCHOR, ANCHOR_RIGHT_LOWER);
      ObjectSetInteger(0, lbl, OBJPROP_SELECTABLE, false);
     }
  }

//+------------------------------------------------------------------+
//| Script program start function                                    |
//+------------------------------------------------------------------+
void OnStart()
  {
   string sym = (InpSymbol == "") ? _Symbol : InpSymbol;
   if(!SymbolSelect(sym, true))
     {
      Print("GridSurvivalCalculator: symbol not found: ", sym);
      return;
     }

   //--- input checks
   int n = InpMaxLevels;
   if(n < 1 || n > 200 || InpFirstLot <= 0.0 || InpLotMultiplier <= 0.0 || InpStepPoints <= 0.0 || InpStepGrowth <= 0.0)
     {
      Print("GridSurvivalCalculator: invalid inputs (levels 1-200, lot, multiplier, step and growth must be > 0)");
      return;
     }

   //--- a symbol that was just selected may need a moment to receive its quotes
   for(int w = 0; w < 50 && !IsStopped(); w++)
     {
      if(SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE) > 0.0 && (InpFirstPrice > 0.0 || SymbolInfoDouble(sym, SYMBOL_ASK) > 0.0))
         break;
      Sleep(200);
     }

   //--- symbol data
   double point    = SymbolInfoDouble(sym, SYMBOL_POINT);
   double tickSize = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   double tickVal  = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tickVal <= 0.0)
      tickVal = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE);
   int    pdigits  = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   if(point <= 0.0 || tickSize <= 0.0 || tickVal <= 0.0)
     {
      Print("GridSurvivalCalculator: no tick value for ", sym, " - open a chart of it first and retry");
      return;
     }
   double lossPerPriceUnit = tickVal / tickSize;   // account currency per 1.0 lot per 1.0 of price

   bool buy = (InpSide == GSC_BUY);
   double p0 = InpFirstPrice;
   if(p0 <= 0.0)
      p0 = SymbolInfoDouble(sym, buy ? SYMBOL_ASK : SYMBOL_BID);
   if(p0 <= 0.0)
     {
      Print("GridSurvivalCalculator: no current price for ", sym, " - enter the first price manually");
      return;
     }

   //--- account data
   double balance = (InpBalance > 0.0) ? InpBalance : AccountInfoDouble(ACCOUNT_BALANCE);
   double soLevel = InpStopOutPercent;
   if(soLevel <= 0.0)
     {
      if(AccountInfoInteger(ACCOUNT_MARGIN_SO_MODE) != ACCOUNT_STOPOUT_MODE_PERCENT)
        {
         Print("GridSurvivalCalculator: this account uses a stop-out level in money. ",
               "Enter the equivalent percentage in StopOutPercent.");
         return;
        }
      soLevel = AccountInfoDouble(ACCOUNT_MARGIN_SO_SO);
     }

   //--- build the ladder
   double lot[], dist[], price[], marg[];
   ArrayResize(lot, n);
   ArrayResize(dist, n);
   ArrayResize(price, n);
   ArrayResize(marg, n);
   double d = 0.0;
   double stepNow = InpStepPoints * point;
   bool   capped = false;
   for(int i = 0; i < n; i++)
     {
      double raw = InpFirstLot * MathPow(InpLotMultiplier, i);
      lot[i] = NormalizeLot(sym, raw);
      double vmax = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
      if(vmax > 0.0 && raw > vmax)
         capped = true;
      if(i > 0)
        {
         d += stepNow;
         stepNow *= InpStepGrowth;
        }
      dist[i]  = d;
      price[i] = buy ? p0 - d : p0 + d;
      if(price[i] <= 0.0)
        {
         Print("Note: the ladder was cut at level ", i, ": level ", i + 1, " would be at a price of zero or below.");
         n = i;
         break;
        }
      double m = 0.0;
      if(!OrderCalcMargin(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, sym, lot[i], price[i], m))
        {
         Print("GridSurvivalCalculator: OrderCalcMargin failed for level ", i + 1, ", error ", GetLastError());
         return;
        }
      marg[i] = m;
     }

   //--- walk down the ladder
   double sumLot = 0.0, sumLotD = 0.0, margin = 0.0;
   double eqAt[], mlAt[];
   ArrayResize(eqAt, n);
   ArrayResize(mlAt, n);
   int    opened = 0, blocked = -1;
   double stopX = -1.0, blockFree = 0.0, blockMargin = 0.0;
   for(int k = 0; k < n; k++)
     {
      double eq = balance - lossPerPriceUnit * (sumLot * dist[k] - sumLotD);
      double nm = margin + marg[k];
      if(eq - nm < 0.0)
        {
         blocked     = k;  // not enough free margin to open this level
         blockFree   = eq - margin;
         blockMargin = marg[k];
         break;
        }
      sumLot  += lot[k];
      sumLotD += lot[k] * dist[k];
      margin   = nm;
      opened   = k + 1;
      eqAt[k]  = eq;
      mlAt[k]  = (margin > 0.0) ? eq / margin * 100.0 : 0.0;
      double dn = (k + 1 < n) ? dist[k + 1] : DBL_MAX;
      double x  = ((balance - soLevel / 100.0 * margin) / lossPerPriceUnit + sumLotD) / sumLot;
      if(x < dist[k])
         x = dist[k];      // margin level already at or below stop out when this level opens
      if(x < dn)
        {
         stopX = x;
         break;
        }
     }
   if(opened > 0 && stopX < 0.0)
     {
      double x = ((balance - soLevel / 100.0 * margin) / lossPerPriceUnit + sumLotD) / sumLot;
      stopX = MathMax(x, dist[opened - 1]);
     }

   //--- report
   string side = buy ? "BUY" : "SELL";
   PrintFormat("=== Grid survival: %s %s | balance %.2f %s | leverage 1:%d | stop out %.1f%% ===",
               sym, side, balance, AccountInfoString(ACCOUNT_CURRENCY), (int)AccountInfoInteger(ACCOUNT_LEVERAGE), soLevel);
   PrintFormat("First lot %.2f x multiplier %.3f, %d levels, step %.0f points (growth x%.3f)",
               InpFirstLot, InpLotMultiplier, n, InpStepPoints, InpStepGrowth);
   if(capped)
     {
      double vmaxSym = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
      bool cappedOpen = false;
      for(int i = 0; i < opened; i++)
         if(InpFirstLot * MathPow(InpLotMultiplier, i) > vmaxSym)
            cappedOpen = true;
      if(cappedOpen)
         Print("Note: some lots were reduced to the symbol's maximum volume.");
     }
   Print("Level | Lot | Entry price | Distance (pts) | Total lots | Margin used | Equity at fill | Margin level");
   double cumLot = 0.0, cumMar = 0.0;
   double lotStep = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);
   int    lotDigits = (lotStep > 0.0) ? (int)MathMax(0.0, MathRound(-MathLog10(lotStep))) : 2;
   for(int i = 0; i < opened; i++)
     {
      cumLot += lot[i];
      cumMar += marg[i];
      PrintFormat("%5d | %s | %s | %.0f | %s | %.2f | %.2f | %.0f%%",
                  i + 1, DoubleToString(lot[i], lotDigits), DoubleToString(price[i], pdigits), dist[i] / point,
                  DoubleToString(cumLot, lotDigits), cumMar, eqAt[i], mlAt[i]);
     }
   if(blocked >= 0)
      PrintFormat("Level %d (lot %.2f at %s) can NOT be opened: it needs %.2f margin, free margin there is %.2f.",
                  blocked + 1, lot[blocked], DoubleToString(price[blocked], pdigits), blockMargin, blockFree);
   if(opened == 0)
     {
      Print("Result: even the first level cannot be opened with this balance.");
      Alert("Grid survival: the first level cannot be opened with this balance.");
      return;
     }

   double stopPrice = buy ? p0 - stopX : p0 + stopX;
   double eqStop    = balance - lossPerPriceUnit * (sumLot * stopX - sumLotD);
   double zeroX     = (balance / lossPerPriceUnit + sumLotD) / sumLot;
   double zeroPrice = buy ? p0 - zeroX : p0 + zeroX;
   PrintFormat("RESULT: %d of %d levels open at the end, %.2f lots, margin %.2f.", opened, n, sumLot, margin);
   if(stopPrice > 0.0)
      PrintFormat("RESULT: stop out at %s, which is %.0f points from the first entry. Equity then about %.2f (loss %.2f of %.2f).",
                  DoubleToString(stopPrice, pdigits), stopX / point, eqStop, balance - eqStop, balance);
   else
      PrintFormat("RESULT: the stop out is not reached before the price hits zero (%.0f points from the first entry).", stopX / point);
   if(zeroPrice > 0.0)
      PrintFormat("RESULT: with these positions equity would reach zero at %s (%.0f points).",
                  DoubleToString(zeroPrice, pdigits), zeroX / point);
   Print("Approximations: assumes an account with no other positions, a fixed tick value, margin at the entry price, ",
         "no tiered leverage, and no spread, swap or commission. Price gaps can make a real stop out worse.");
   if(stopPrice > 0.0)
      Alert(StringFormat("%s grid: stop out %.0f points from the first entry, with %d of %d levels open and %s lots.",
                         sym, stopX / point, opened, n, DoubleToString(sumLot, lotDigits)));
   else
      Alert(StringFormat("%s grid: no stop out before the price reaches zero (%d of %d levels open).", sym, opened, n));

   //--- chart lines
   if(InpDrawLines && sym == _Symbol)
     {
      RemoveOldLines();
      for(int i = 0; i < opened; i++)
         DrawLine(GSC_PREFIX + "L" + IntegerToString(i + 1), price[i], clrGray, 1,
                  StringFormat("Level %d: %.2f lots", i + 1, lot[i]));
      DrawLine(GSC_PREFIX + "STOPOUT", stopPrice, clrRed, 2, "Stop out");
      ChartRedraw(0);
     }
  }
//+------------------------------------------------------------------+
