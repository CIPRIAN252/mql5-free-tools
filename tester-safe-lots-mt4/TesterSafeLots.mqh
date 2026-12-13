//+------------------------------------------------------------------+
//|                                              TesterSafeLots.mqh  |
//|  Risk-based lot size for MQL4 that stays correct in the MT4      |
//|  Strategy Tester on pairs where the account currency is the      |
//|  base currency (USDJPY, USDCHF, USDCAD on a USD account).        |
//|                                                                  |
//|  Why: in the MT4 tester MODE_TICKVALUE is not recalculated from  |
//|  historical prices; it keeps the value the terminal has now.     |
//|  For USDJPY on a USD account the real tick value depends on the  |
//|  USDJPY rate, so a 2018 backtest sizes its lots with a 2026 rate |
//|  and risks a different amount than the input says.               |
//|                                                                  |
//|  Fix: when the account currency is the quote or the base of the  |
//|  symbol, the money per lot is computed from prices the tester    |
//|  does have (the stop price itself). Other symbols fall back to   |
//|  MODE_TICKVALUE, and TSL_Method() tells the EA which path is in  |
//|  use so it can warn the user.                                    |
//+------------------------------------------------------------------+
#property strict

#define TSL_TICKVALUE         0   // cross pair or futures-style symbol: MODE_TICKVALUE
#define TSL_QUOTE_IS_ACCOUNT  1   // e.g. EURUSD, XAUUSD on a USD account
#define TSL_BASE_IS_ACCOUNT   2   // e.g. USDJPY, USDCHF on a USD account

//+------------------------------------------------------------------+
//| Which calculation path is used for this symbol on this account   |
//+------------------------------------------------------------------+
int TSL_Method(const string sym)
  {
   string acc  = AccountCurrency();
   string prof = SymbolInfoString(sym, SYMBOL_CURRENCY_PROFIT);
   string base = SymbolInfoString(sym, SYMBOL_CURRENCY_BASE);
   int    mode = (int)MarketInfo(sym, MODE_PROFITCALCMODE);   // 0 Forex, 1 CFD, 2 Futures
   if(MarketInfo(sym, MODE_LOTSIZE) <= 0 || mode == 2)
      return TSL_TICKVALUE;
   if(prof == acc)
      return TSL_QUOTE_IS_ACCOUNT;
   if(base == acc && mode == 0)
      return TSL_BASE_IS_ACCOUNT;
   return TSL_TICKVALUE;
  }

//+------------------------------------------------------------------+
//| Readable name of the calculation path, for logs                  |
//+------------------------------------------------------------------+
string TSL_MethodName(const int method)
  {
   if(method == TSL_QUOTE_IS_ACCOUNT) return "quote currency = account currency (price based)";
   if(method == TSL_BASE_IS_ACCOUNT)  return "base currency = account currency (price based)";
   return "MODE_TICKVALUE fallback (not exact on old tester dates)";
  }

//+------------------------------------------------------------------+
//| Money in account currency for 1.0 lot moving between two prices. |
//| 'to' is where the money is booked (the stop for a risk check).   |
//+------------------------------------------------------------------+
double TSL_MoneyPerLot(const string sym, const double from, const double to)
  {
   double dist     = MathAbs(to - from);
   double contract = MarketInfo(sym, MODE_LOTSIZE);
   int    method   = TSL_Method(sym);
   if(method == TSL_QUOTE_IS_ACCOUNT)
      return dist * contract;
   if(method == TSL_BASE_IS_ACCOUNT && to > 0)
      return dist * contract / to;
   double ts = MarketInfo(sym, MODE_TICKSIZE);
   double tv = MarketInfo(sym, MODE_TICKVALUE);
   if(ts <= 0 || tv <= 0)
      return 0;
   return dist / ts * tv;
  }

//+------------------------------------------------------------------+
//| The usual MODE_TICKVALUE formula, kept only for comparison       |
//+------------------------------------------------------------------+
double TSL_MoneyPerLotTickValue(const string sym, const double from, const double to)
  {
   double ts = MarketInfo(sym, MODE_TICKSIZE);
   double tv = MarketInfo(sym, MODE_TICKVALUE);
   if(ts <= 0 || tv <= 0)
      return 0;
   return MathAbs(to - from) / ts * tv;
  }

//+------------------------------------------------------------------+
//| Lot size that loses riskMoney (account currency) at the stop.    |
//| Rounded down to the lot step; returns 0 below the minimum lot    |
//| (skip the trade rather than risk more than asked).               |
//+------------------------------------------------------------------+
double TSL_RiskLots(const string sym, const double entry, const double sl, const double riskMoney)
  {
   double perLot = TSL_MoneyPerLot(sym, entry, sl);
   if(perLot <= 0 || riskMoney <= 0)
      return 0;
   double step = MarketInfo(sym, MODE_LOTSTEP);
   double mn   = MarketInfo(sym, MODE_MINLOT);
   double mx   = MarketInfo(sym, MODE_MAXLOT);
   if(step <= 0)
      step = 0.01;
   double lots = NormalizeDouble(MathFloor(riskMoney / perLot / step + 1e-9) * step, 8);
   if(lots < NormalizeDouble(mn, 8))
      return 0;
   if(mx > 0 && lots > mx)
      lots = mx;
   int digits = 0;                                // decimals of the lot step (0.01 -> 2, 0.001 -> 3)
   while(digits < 8 && step * MathPow(10, digits) < 1.0 - 1e-9)
      digits++;
   return NormalizeDouble(lots, digits);
  }
//+------------------------------------------------------------------+
