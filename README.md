# MQL5 free tools

Small free tools for MetaTrader 5 (and one for MetaTrader 4) that I wrote while testing trading robots: session boxes with correct daylight saving, a lot size calculator, three checks that tell you how far back your broker's data really goes, and helpers for stop-out arithmetic, parameter sensitivity and per-year tests. The source code is here; every tool is also published on mql5.com.

None of these tools is a trading system and none of them promises a result. They help you check your own tests and set up your own charts.

| Tool | Type | What it does | MQL5 page |
|---|---|---|---|
| [Session Range DST](session-range-dst) | MT5 indicator | Draws the Asia, London and New York sessions as boxes with high, low, middle and size. Hours are entered in each city's own time zone and converted to broker server time, including the weeks when the US and Europe change their clocks on different dates. Since version 1.02 the high, low and middle of each session are also available as indicator buffers, so an Expert Advisor can read them with iCustom and CopyBuffer. | [Market](https://www.mql5.com/en/market/product/209362) |
| [Position Size Panel](position-size-panel) | MT5 utility | Calculates the lot size from your risk (% of equity, % of balance or a fixed amount) and the stop-loss distance. The SL line can be dragged on the chart. The BUY and SELL buttons are optional and send an order only when you click. | [Market](https://www.mql5.com/en/market/product/209377) |
| [Session Time](session-time) | MQL5 library | Converts session hours given in London, New York, Tokyo or Sydney time to broker server time, with US and EU daylight saving. Includes a check script with hand-calculated cases and a minimal box indicator. | [CodeBase](https://www.mql5.com/en/code/79838) |
| [History Depth Check](history-depth-check) | MT5 script | Shows how many bars a program can read on each timeframe and from what date. It flags timeframes where "Max bars in chart" cuts off older history. | [CodeBase](https://www.mql5.com/en/code/80064) |
| [Real Tick Coverage](real-tick-coverage) | MT5 script | Estimates, month by month, where your broker's real tick history exists. It samples four days a month with four 10-minute probes each, so it is a sample, not a full scan. It helps you judge how much of an "every tick based on real ticks" test is really recorded data. | [CodeBase](https://www.mql5.com/en/code/80581) |
| [TesterSafeLots](tester-safe-lots-mt4) | MQL4 library | Risk-based lot size that stays correct in the MT4 Strategy Tester when the account currency is the base currency of the pair, for example USDJPY on a USD account. | [CodeBase](https://www.mql5.com/en/code/80311) |
| [Grid Survival Calculator](grid-survival-calculator) | MT5 script | Enter the first lot, lot multiplier, distance between levels and number of levels. It uses your own account and symbol data to show how many levels the account can open and at which price the broker's stop out would close the whole grid. Places no orders. | [CodeBase](https://www.mql5.com/en/code/81093) |
| [SetSensitivity](set-sensitivity) | MT5 script | Reads an EA preset (.set) and writes presets for a parameter sensitivity check: one file per numeric input, optimized only in a band around its value, plus one file with all inputs together. Places no orders and changes no settings. | [CodeBase](https://www.mql5.com/en/code/81142) |
| [YearSplit](year-split) | MT5 script | Reads a Strategy Tester config (.ini) and writes one copy per calendar year, plus (by default) one run over the whole range and a PowerShell file that runs them one after another. The script itself does not start the tester; the PowerShell file does. | [CodeBase](https://www.mql5.com/en/code/81315) |

## Install

1. Open the data folder in MetaTrader (File, Open Data Folder).
2. Copy the files into the matching folder: indicators to `MQL5\Indicators`, scripts to `MQL5\Scripts`, Expert Advisors and utilities to `MQL5\Experts`, `.mqh` libraries to `MQL5\Include` (MT4: the same folders under `MQL4`; `TesterSafeLots_Check.mq4` is a check program for the MT4 Strategy Tester, put it in `MQL4\Experts`).
3. Open the file in MetaEditor and compile it (F7).

## Limits

- Tested on the Admirals terminal only. Other brokers can differ, especially in the server clock rule (US or EU dates), so check yours before you rely on the session tools.
- Session Time models US rules as in force since 2007 and EU rules as they are today. Half-hour broker offsets and broker holiday hours are not modelled.
- Position Size Panel can send orders when you click its buttons. Test it on a demo account first.

## Issues

Questions and bug reports are welcome as GitHub issues.

## Author

Ciprian Ghebanoaei, [mql5.com/en/users/ciprian252](https://www.mql5.com/en/users/ciprian252). I also sell Expert Advisors on MQL5; they are not part of this repository.

## License

MIT, see [LICENSE](LICENSE).
