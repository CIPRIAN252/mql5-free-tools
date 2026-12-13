//+------------------------------------------------------------------+
//|                                       TesterSafeLots_Check.mq4   |
//|  Test EA for TesterSafeLots.mqh. Run it ONLY in the Strategy     |
//|  Tester (it refuses to trade on a live or demo chart).           |
//|                                                                  |
//|  Once a day it opens one small trade with a fixed stop and       |
//|  target. When a trade closes it compares the profit the tester   |
//|  really booked with two predictions for the same prices:         |
//|    A) TSL_MoneyPerLot()           (this include)                 |
//|    B) the usual MODE_TICKVALUE formula                           |
//|  At the end of the test the journal shows the average and the    |
//|  largest error of each method, and how far the lot size of a     |
//|  risk-based EA would be off with method B.                       |
//+------------------------------------------------------------------+
#property strict
#property description "Checks TesterSafeLots.mqh against the profit the MT4 tester really books."
#property description "Strategy Tester only. Compare USDJPY / USDCHF (base = account currency) with EURUSD."

#include <TesterSafeLots.mqh>

input int    TradeHour   = 10;      // server hour of the daily test trade
input int    StopPoints  = 300;     // stop and target distance, points
input int    HoldHours   = 6;       // close after this many hours if neither is hit
input double TestLots    = 0.10;    // volume of the test trades
input double RiskMoney   = 100.0;   // risk used for the lot-size comparison
input int    Magic       = 77012026; // magic number of the test trades

//--- statistics collected during the test
int      g_seenHistory = 0;
int      g_n = 0, g_small = 0;
double   g_sumErrA = 0, g_maxErrA = 0, g_sumErrB = 0, g_maxErrB = 0;
int      g_lotN = 0;
double   g_sumLotRatio = 0, g_minLotRatio = 1e9, g_maxLotRatio = 0;
datetime g_lastDay = 0;
double   g_yearSum[100];
int      g_yearN[100];

//+------------------------------------------------------------------+
//| Expert initialization: tester only                               |
//+------------------------------------------------------------------+
int OnInit()
  {
   if(!IsTesting())
     {
      Alert("TesterSafeLots_Check runs only in the Strategy Tester.");
      return INIT_FAILED;
     }
   ArrayInitialize(g_yearSum, 0.0);
   ArrayInitialize(g_yearN, 0);
   Print("Symbol ", Symbol(), ", account ", AccountCurrency(), ": ", TSL_MethodName(TSL_Method(Symbol())));
   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
//| One test trade per day at TradeHour                              |
//+------------------------------------------------------------------+
void OnTick()
  {
   CheckClosed();
   CloseOld();
   if(Hour() != TradeHour || HasOpen())
      return;
   datetime day = iTime(Symbol(), PERIOD_D1, 0);
   if(day == g_lastDay)
      return;
   g_lastDay = day;

   bool   buy   = (TimeDayOfYear(TimeCurrent()) % 2 == 0);
   double price = buy ? Ask : Bid;
   double dist  = StopPoints * Point;
   double sl    = buy ? price - dist : price + dist;
   double tp    = buy ? price + dist : price - dist;

   //--- lot size a risk-based EA would choose with each method
   double lotsA = TSL_RiskLots(Symbol(), price, sl, RiskMoney);
   double perB  = TSL_MoneyPerLotTickValue(Symbol(), price, sl);
   if(lotsA > 0 && perB > 0)
     {
      double ratio = (RiskMoney / perB) / (RiskMoney / TSL_MoneyPerLot(Symbol(), price, sl));
      g_lotN++;
      g_sumLotRatio += ratio;
      g_minLotRatio = MathMin(g_minLotRatio, ratio);
      g_maxLotRatio = MathMax(g_maxLotRatio, ratio);
      int y = TimeYear(TimeCurrent()) - 2000;
      if(y >= 0 && y < 100)
        {
         g_yearSum[y] += ratio;
         g_yearN[y]++;
        }
     }

   int ticket = OrderSend(Symbol(), buy ? OP_BUY : OP_SELL, TestLots, price, 5,
                          NormalizeDouble(sl, Digits), NormalizeDouble(tp, Digits),
                          "TSL check", Magic, 0, clrNONE);
   if(ticket < 0)
      Print("OrderSend failed: ", GetLastError());
  }

//+------------------------------------------------------------------+
//| True when a test trade is still open                             |
//+------------------------------------------------------------------+
bool HasOpen()
  {
   for(int i = OrdersTotal() - 1; i >= 0; i--)
      if(OrderSelect(i, SELECT_BY_POS, MODE_TRADES) && OrderMagicNumber() == Magic && OrderSymbol() == Symbol())
         return true;
   return false;
  }

//+------------------------------------------------------------------+
//| Close test trades older than HoldHours                           |
//+------------------------------------------------------------------+
void CloseOld()
  {
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      if(!OrderSelect(i, SELECT_BY_POS, MODE_TRADES) || OrderMagicNumber() != Magic || OrderSymbol() != Symbol())
         continue;
      if(TimeCurrent() - OrderOpenTime() < HoldHours * 3600)
         continue;
      double px = (OrderType() == OP_BUY) ? Bid : Ask;
      if(!OrderClose(OrderTicket(), OrderLots(), px, 5, clrNONE))
         Print("OrderClose failed: ", GetLastError());
     }
  }

//+------------------------------------------------------------------+
//| Compare booked profit of new closed trades with both methods     |
//+------------------------------------------------------------------+
void CheckClosed()
  {
   int total = OrdersHistoryTotal();
   for(int i = g_seenHistory; i < total; i++)
     {
      if(!OrderSelect(i, SELECT_BY_POS, MODE_HISTORY) || OrderMagicNumber() != Magic || OrderSymbol() != Symbol())
         continue;
      double booked = MathAbs(OrderProfit());          // swap and commission are not included
      double open   = OrderOpenPrice(), close = OrderClosePrice();
      if(booked <= 0 || open == close)
         continue;
      if(booked < 1.0)              // profit is rounded to cents: tiny trades only measure the rounding
        {
         g_small++;
         continue;
        }
      double a = TSL_MoneyPerLot(Symbol(), open, close) * OrderLots();
      double b = TSL_MoneyPerLotTickValue(Symbol(), open, close) * OrderLots();
      double errA = MathAbs(a - booked) / booked * 100.0;
      double errB = MathAbs(b - booked) / booked * 100.0;
      g_n++;
      g_sumErrA += errA;
      g_maxErrA = MathMax(g_maxErrA, errA);
      g_sumErrB += errB;
      g_maxErrB = MathMax(g_maxErrB, errB);
     }
   g_seenHistory = total;
  }

//+------------------------------------------------------------------+
//| Print the summary to the tester journal                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   CheckClosed();
   if(g_n == 0)
     {
      Print("No closed test trades to compare.");
      return;
     }
   PrintFormat("Closed trades compared: %d (left out %d trades under 1.00, where cent rounding dominates)", g_n, g_small);
   PrintFormat("A) TesterSafeLots: average error %.3f%%, largest %.3f%%", g_sumErrA / g_n, g_maxErrA);
   PrintFormat("B) MODE_TICKVALUE: average error %.3f%%, largest %.3f%%", g_sumErrB / g_n, g_maxErrB);
   if(g_lotN > 0)
      PrintFormat("Lot size with MODE_TICKVALUE / correct lot size: average %.3f, range %.3f to %.3f",
                  g_sumLotRatio / g_lotN, g_minLotRatio, g_maxLotRatio);
   for(int y = 0; y < 100; y++)
      if(g_yearN[y] > 0)
         PrintFormat("Lot size ratio %d: %.3f (%d trades)", 2000 + y, g_yearSum[y] / g_yearN[y], g_yearN[y]);
  }
//+------------------------------------------------------------------+
