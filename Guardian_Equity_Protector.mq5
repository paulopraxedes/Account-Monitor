//+------------------------------------------------------------------+
//|                                    Guardian_Equity_Protector.mq5 |
//|                               Copyright 2025, Paulo Praxedes  |
//|                                       https://www.mql5.com       |
//+------------------------------------------------------------------+
#property copyright "Copyright 2025, Paulo Praxedes"
#property link      "https://www.mql5.com"
#property version   "1.00"
#property strict

//--- DLL Imports for AutoTrading Control
#import "user32.dll"
   long GetAncestor(long hwnd, int gaFlags);
   bool PostMessageW(long hWnd, int Msg, long wParam, long lParam);
#import

#define MT5_WMCMD_EXPERTS 32851
#define WM_COMMAND 0x0111
#define GA_ROOT 2

//--- Input Parameters
input group "Risk Management"
input double   InpMaxLossPercent      = 10.0;            // Max Loss % (Hard Stop)
input double   InpStartTrailPercent   = 3.0;             // Start Trailing at Profit %
input double   InpStepProfitPercent   = 2.0;             // Step Profit % (Increment)
input double   InpStepLockPercent     = 1.5;             // Step Lock % (Increment)
input double   InpInitialLockPercent  = 1.5;             // Initial Lock % (at Start Trail)

input group "Filter Settings"
input long     InpMagicNumber         = 0;               // Magic Number (0 = All)
input string   InpSymbolFilter        = "";              // Symbol Filter (empty = All)

input group "Advanced Protection"
input bool     InpEnablePartialClose  = true;            // Enable Partial Close
input double   InpPartialClosePercent = 50.0;            // Partial Close % of Positions
input double   InpPartialTriggerRatio = 0.5;             // Trigger at 50% of gap

input group "Aggressive Mode"
input bool     InpAggressiveMode      = false;           // Enable Aggressive Protection
input double   InpAggressiveMultiplier = 1.5;            // Lock Multiplier in Aggressive Mode

input group "Notifications"
input bool     InpEnableAlerts        = true;            // Enable Alerts
input bool     InpEnablePushNotif     = false;           // Enable Push Notifications

input group "Dashboard Settings"
input color    InpBgColor             = clrBlack;        // Background Color
input color    InpTextColor           = clrWhiteSmoke;   // Text Color
input color    InpPositiveColor       = clrLimeGreen;    // Positive PnL Color
input color    InpNegativeColor       = clrRed;          // Negative PnL Color
input int      InpFontSize            = 10;              // Font Size

//--- Global Variables
double   gl_InitialBalance       = 0.0;
double   gl_MaxProfitPercent     = -99999.0;
double   gl_CurrentLockPercent   = -99999.0;
bool     gl_IsStopped            = false;
string   gl_StopReason           = "";
datetime gl_LastResetTime        = 0;
ulong    gl_LastToggleAttempt    = 0;
bool     gl_PartialClosed        = false;

//--- Trade Object
#include <Trade\Trade.mqh>
CTrade trade;

//+------------------------------------------------------------------+
//| Structure for EA Statistics                                      |
//+------------------------------------------------------------------+
struct EAStats
  {
   long     magic;
   string   name;
   int      totalTrades;
   int      winningTrades;
   int      losingTrades;
   double   totalProfit;
   double   winRate;
  };

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
  {
   // Initialize Balance and Reset Time
   gl_LastResetTime = iTime(NULL, PERIOD_D1, 0);
   gl_InitialBalance = GetStartOfDayBalance();

   // Create Dashboard
   CreateDashboard();
   
   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   // Generate report on exit if we have data/started
   if(gl_InitialBalance > 0)
     {
      datetime start = gl_LastResetTime > 0 ? gl_LastResetTime : iTime(NULL, PERIOD_D1, 0);
      GenerateDailyReport(TimeCurrent(), start, TimeCurrent(), "EA Removed / Terminal Closed");
     }
   ObjectsDeleteAll(0, "Guardian_");
  }

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
  {
   // 1. Check Reset (New Day)
   CheckReset();

   // 2. If Stopped, just update Dashboard and exit
   if(gl_IsStopped)
     {
      // Retry disabling AutoTrading if it's still ON
      if((bool)TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
        {
         SetAlgoTrading(false);
        }

      UpdateDashboard(0, 0, 0);
      return;
     }

   // 3. Calculate Metrics
   double currentEquity = AccountInfoDouble(ACCOUNT_EQUITY);
   double startBalance = gl_InitialBalance;
   
   // Calculate Total PnL
   double totalPnL = currentEquity - startBalance;
   double totalPnLPercent = 0.0;
   
   if(startBalance > 0)
      totalPnLPercent = (totalPnL / startBalance) * 100.0;

   // 4. Update High Water Mark (Max Profit)
   if(totalPnLPercent > gl_MaxProfitPercent)
     {
      gl_MaxProfitPercent = totalPnLPercent;
     }

   // 5. Calculate Lock Level (with Aggressive Mode support)
   double targetLock = -99999.0;
   double effectiveStepLock = InpStepLockPercent;
   
   if(InpAggressiveMode)
      effectiveStepLock *= InpAggressiveMultiplier;
   
   if(gl_MaxProfitPercent >= InpStartTrailPercent)
     {
      // Base Lock
      targetLock = InpInitialLockPercent;
      
      // Calculate Steps
      double profitAboveStart = gl_MaxProfitPercent - InpStartTrailPercent;
      if(profitAboveStart > 0)
        {
         int steps = (int)MathFloor(profitAboveStart / InpStepProfitPercent);
         targetLock += (steps * effectiveStepLock);
        }
     }
   
   gl_CurrentLockPercent = targetLock;

   // 6. Check Protection Logic
   
   // A. Hard Stop Loss
   if(totalPnLPercent <= -InpMaxLossPercent)
     {
      CloseAllPositions();
      gl_IsStopped = true;
      gl_StopReason = "Max Loss Hit: " + DoubleToString(totalPnLPercent, 2) + "%";
      Guardian_SendNotification("⚠️ MAX LOSS HIT! Closing all positions at " + DoubleToString(totalPnLPercent, 2) + "%");
      SetAlgoTrading(false);
     }
   
   // B. Partial Close Logic
   if(InpEnablePartialClose && targetLock > -999.0 && !gl_PartialClosed)
     {
      double gapSize = gl_MaxProfitPercent - targetLock;
      double partialTrigger = targetLock + (gapSize * InpPartialTriggerRatio);
      
      if(totalPnLPercent <= partialTrigger)
        {
         ClosePartialPositions(InpPartialClosePercent);
         gl_PartialClosed = true;
         Guardian_SendNotification("📊 Partial Close: " + DoubleToString(InpPartialClosePercent, 0) + "% positions closed at " + DoubleToString(totalPnLPercent, 2) + "%");
        }
     }
   
   // C. Trailing Profit Lock
   if(targetLock > -999.0 && totalPnLPercent <= targetLock)
     {
      CloseAllPositions();
      gl_IsStopped = true;
      gl_StopReason = "Profit Lock Hit: " + DoubleToString(totalPnLPercent, 2) + "% (Lock: " + DoubleToString(targetLock, 2) + "%)";
      Guardian_SendNotification("🔒 PROFIT LOCKED! Closing all at " + DoubleToString(totalPnLPercent, 2) + "% (Lock: " + DoubleToString(targetLock, 2) + "%)");
      SetAlgoTrading(false);
     }

   // 7. Update Dashboard
   UpdateDashboard(totalPnLPercent, gl_MaxProfitPercent, targetLock);
  }

//+------------------------------------------------------------------+
//| Helper: Get Balance at Start of Day                              |
//+------------------------------------------------------------------+
double GetStartOfDayBalance()
  {
   double currentBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   double realizedToday = GetRealizedProfitToday();
   return currentBalance - realizedToday;
  }

//+------------------------------------------------------------------+
//| Helper: Get Realized Profit Today                                |
//+------------------------------------------------------------------+
double GetRealizedProfitToday()
  {
   datetime startOfDay = iTime(NULL, PERIOD_D1, 0);
   datetime now = TimeCurrent();
   return GetProfitForPeriod(startOfDay, now);
  }

//+------------------------------------------------------------------+
//| Helper: Check Reset (New Day)                                    |
//+------------------------------------------------------------------+
void CheckReset()
  {
   datetime today = iTime(NULL, PERIOD_D1, 0);
   if(gl_LastResetTime != today)
     {
      // Generate report for previous day
      if(gl_LastResetTime > 0)
        {
         GenerateDailyReport(gl_LastResetTime, gl_LastResetTime, today, "End of Trading Session");
        }
      
      // Force Enable AutoTrading for the new day
      SetAlgoTrading(true);

      gl_LastResetTime = today;
      gl_InitialBalance = GetStartOfDayBalance();
      gl_MaxProfitPercent = -99999.0;
      gl_CurrentLockPercent = -99999.0;
      gl_IsStopped = false;
      gl_StopReason = "";
      gl_PartialClosed = false;
     }
  }

//+------------------------------------------------------------------+
//| Helper: Close All Positions & Delete Pending                     |
//+------------------------------------------------------------------+
void CloseAllPositions()
  {
   // 1. Close Positions
   int total = PositionsTotal();
   for(int i = total - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket > 0)
        {
         long magic = PositionGetInteger(POSITION_MAGIC);
         string posSymbol = PositionGetString(POSITION_SYMBOL);
         
         if((InpMagicNumber == 0 || magic == InpMagicNumber) &&
            (InpSymbolFilter == "" || posSymbol == InpSymbolFilter))
           {
            trade.PositionClose(ticket);
           }
        }
     }
     
   // 2. Delete Pending Orders
   int orders = OrdersTotal();
   for(int i = orders - 1; i >= 0; i--)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket > 0)
        {
         long magic = OrderGetInteger(ORDER_MAGIC);
         string ordSymbol = OrderGetString(ORDER_SYMBOL);
         
         if((InpMagicNumber == 0 || magic == InpMagicNumber) &&
            (InpSymbolFilter == "" || ordSymbol == InpSymbolFilter))
           {
            trade.OrderDelete(ticket);
           }
        }
     }
  }

//+------------------------------------------------------------------+
//| Helper: Close Partial Positions                                  |
//+------------------------------------------------------------------+
void ClosePartialPositions(double percentToClose)
  {
   if(percentToClose <= 0 || percentToClose >= 100) return;
   
   // Count positions to close
   int totalPositions = 0;
   for(int i = 0; i < PositionsTotal(); i++)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket > 0)
        {
         long magic = PositionGetInteger(POSITION_MAGIC);
         string posSymbol = PositionGetString(POSITION_SYMBOL);
         
         if((InpMagicNumber == 0 || magic == InpMagicNumber) &&
            (InpSymbolFilter == "" || posSymbol == InpSymbolFilter))
           {
            totalPositions++;
           }
        }
     }
   
   int positionsToClose = (int)MathCeil(totalPositions * percentToClose / 100.0);
   int closedCount = 0;
   
   // Close positions
   for(int i = PositionsTotal() - 1; i >= 0 && closedCount < positionsToClose; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket > 0)
        {
         long magic = PositionGetInteger(POSITION_MAGIC);
         string posSymbol = PositionGetString(POSITION_SYMBOL);
         
         if((InpMagicNumber == 0 || magic == InpMagicNumber) &&
            (InpSymbolFilter == "" || posSymbol == InpSymbolFilter))
           {
            trade.PositionClose(ticket);
            closedCount++;
           }
        }
     }
  }

//+------------------------------------------------------------------+
//| Helper: Set AutoTrading Status                                   |
//+------------------------------------------------------------------+
void SetAlgoTrading(bool enable)
  {
   bool isAllowed = (bool)TerminalInfoInteger(TERMINAL_TRADE_ALLOWED);
   if(isAllowed != enable)
     {
      // Debounce: Only try every 1 second
      if(GetTickCount() - gl_LastToggleAttempt > 1000)
        {
         long main = GetAncestor(ChartGetInteger(0, CHART_WINDOW_HANDLE), GA_ROOT);
         PostMessageW(main, WM_COMMAND, MT5_WMCMD_EXPERTS, 0);
         Print("Guardian: AutoTrading toggled to ", enable ? "ON" : "OFF");
         gl_LastToggleAttempt = GetTickCount();
        }
     }
  }

//+------------------------------------------------------------------+
//| Helper: Send Notification                                        |
//+------------------------------------------------------------------+
void Guardian_SendNotification(string message)
  {
   if(InpEnableAlerts)
      Alert("Guardian: " + message);
   
   if(InpEnablePushNotif)
      SendNotification("Guardian: " + message);
  }

//+------------------------------------------------------------------+
//| Helper: Get Profit For Period                                    |
//+------------------------------------------------------------------+
double GetProfitForPeriod(datetime start, datetime end)
  {
   double profit = 0.0;
   
   HistorySelect(start, end);
   int deals = HistoryDealsTotal();
   
   for(int i = 0; i < deals; i++)
     {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket > 0)
        {
         long entry = HistoryDealGetInteger(ticket, DEAL_ENTRY);
         if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_INOUT)
           {
            long magic = HistoryDealGetInteger(ticket, DEAL_MAGIC);
            if(InpMagicNumber == 0 || magic == InpMagicNumber)
              {
               profit += HistoryDealGetDouble(ticket, DEAL_PROFIT);
               profit += HistoryDealGetDouble(ticket, DEAL_SWAP);
               profit += HistoryDealGetDouble(ticket, DEAL_COMMISSION);
              }
           }
        }
     }
   return profit;
  }

//+------------------------------------------------------------------+
//| Helper: Get EA Name from Magic Number                            |
//+------------------------------------------------------------------+
string GetEANameFromMagic(long magic)
  {
   // Try to get EA name from open positions first
   for(int i = 0; i < PositionsTotal(); i++)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket > 0 && PositionGetInteger(POSITION_MAGIC) == magic)
        {
         string comment = PositionGetString(POSITION_COMMENT);
         if(comment != "") return comment;
        }
     }
   
   // Check orders
   for(int i = 0; i < OrdersTotal(); i++)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket > 0 && OrderGetInteger(ORDER_MAGIC) == magic)
        {
         string comment = OrderGetString(ORDER_COMMENT);
         if(comment != "") return comment;
        }
     }
   
   // If not found, return generic name
   if(magic == 0) return "Manual Trades";
   return "EA_" + IntegerToString(magic);
  }

//+------------------------------------------------------------------+
//| Helper: Get EA Statistics for Period                             |
//+------------------------------------------------------------------+
void GetEAStatistics(datetime start, datetime end, EAStats &stats[])
  {
   long magicNumbers[];
   int magicCount = 0;
   
   HistorySelect(start, end);
   int deals = HistoryDealsTotal();
   
   // First pass: collect all unique magic numbers
   for(int i = 0; i < deals; i++)
     {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket > 0)
        {
         long entry = HistoryDealGetInteger(ticket, DEAL_ENTRY);
         if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_INOUT)
           {
            long magic = HistoryDealGetInteger(ticket, DEAL_MAGIC);
            
            // Check if magic already exists
            bool found = false;
            for(int j = 0; j < magicCount; j++)
              {
               if(magicNumbers[j] == magic)
                 {
                  found = true;
                  break;
                 }
              }
            
            if(!found)
              {
               ArrayResize(magicNumbers, magicCount + 1);
               magicNumbers[magicCount] = magic;
               magicCount++;
              }
           }
        }
     }
   
   // Initialize stats array
   ArrayResize(stats, magicCount);
   
   // Second pass: calculate statistics for each EA
   for(int m = 0; m < magicCount; m++)
     {
      stats[m].magic = magicNumbers[m];
      stats[m].name = GetEANameFromMagic(magicNumbers[m]);
      stats[m].totalTrades = 0;
      stats[m].winningTrades = 0;
      stats[m].losingTrades = 0;
      stats[m].totalProfit = 0.0;
      stats[m].winRate = 0.0;
      
      for(int i = 0; i < deals; i++)
        {
         ulong ticket = HistoryDealGetTicket(i);
         if(ticket > 0)
           {
            long entry = HistoryDealGetInteger(ticket, DEAL_ENTRY);
            if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_INOUT)
              {
               long magic = HistoryDealGetInteger(ticket, DEAL_MAGIC);
               
               if(magic == stats[m].magic)
                 {
                  double profit = HistoryDealGetDouble(ticket, DEAL_PROFIT);
                  profit += HistoryDealGetDouble(ticket, DEAL_SWAP);
                  profit += HistoryDealGetDouble(ticket, DEAL_COMMISSION);
                  
                  stats[m].totalTrades++;
                  stats[m].totalProfit += profit;
                  
                  if(profit > 0)
                     stats[m].winningTrades++;
                  else if(profit < 0)
                     stats[m].losingTrades++;
                 }
              }
           }
        }
      
      // Calculate win rate
      if(stats[m].totalTrades > 0)
         stats[m].winRate = (double)stats[m].winningTrades / (double)stats[m].totalTrades * 100.0;
     }
  }

//+------------------------------------------------------------------+
//| Helper: Generate Daily Report                                    |
//+------------------------------------------------------------------+
void GenerateDailyReport(datetime reportDate, datetime start, datetime end, string reason)
  {
   string filename = "Guardian_Report_" + TimeToString(reportDate, TIME_DATE) + ".txt";
   StringReplace(filename, ".", "-");
   
   int handle = FileOpen(filename, FILE_WRITE|FILE_TXT|FILE_ANSI);
   if(handle != INVALID_HANDLE)
     {
      FileWrite(handle, "╔════════════════════════════════════════════════════════════╗");
      FileWrite(handle, "║       GUARDIAN EQUITY PROTECTOR - DAILY REPORT           ║");
      FileWrite(handle, "╚════════════════════════════════════════════════════════════╝");
      FileWrite(handle, "");
      FileWrite(handle, "Date: ", TimeToString(reportDate, TIME_DATE));
      FileWrite(handle, "Generated At: ", TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES|TIME_SECONDS));
      FileWrite(handle, "Trigger Reason: ", reason);
      FileWrite(handle, "");
      FileWrite(handle, "────────────────────────────────────────────────────────────");
      
      FileWrite(handle, "");
      FileWrite(handle, "┌─ ACCOUNT INFORMATION ─────────────────────────────────────┐");
      FileWrite(handle, "│ Initial Balance:    $", DoubleToString(gl_InitialBalance, 2));
      double currentEquity = AccountInfoDouble(ACCOUNT_EQUITY);
      double currentBalance = AccountInfoDouble(ACCOUNT_BALANCE);
      FileWrite(handle, "│ Final Balance:      $", DoubleToString(currentBalance, 2));
      FileWrite(handle, "│ Final Equity:       $", DoubleToString(currentEquity, 2));
      FileWrite(handle, "└───────────────────────────────────────────────────────────┘");
      
      FileWrite(handle, "");
      FileWrite(handle, "┌─ OVERALL PERFORMANCE ─────────────────────────────────────┐");
      double realizedProfit = GetProfitForPeriod(start, end);
      FileWrite(handle, "│ Realized Profit:    $", DoubleToString(realizedProfit, 2));
      
      double totalPnL = currentEquity - gl_InitialBalance;
      double totalPnLPercent = (gl_InitialBalance > 0) ? (totalPnL / gl_InitialBalance * 100.0) : 0.0;
      
      FileWrite(handle, "│ Total PnL:          $", DoubleToString(totalPnL, 2), " (", DoubleToString(totalPnLPercent, 2), "%)");
      FileWrite(handle, "│ Max PnL Recorded:   ", (gl_MaxProfitPercent > -900 ? DoubleToString(gl_MaxProfitPercent, 2) + "%" : "N/A"));
      FileWrite(handle, "│ Max Lock Level:     ", (gl_CurrentLockPercent > -900 ? DoubleToString(gl_CurrentLockPercent, 2) + "%" : "N/A"));
      FileWrite(handle, "└───────────────────────────────────────────────────────────┘");
      
      FileWrite(handle, "");
      FileWrite(handle, "┌─ EXPERT ADVISORS STATISTICS ──────────────────────────────┐");
      
      // Get EA statistics
      EAStats stats[];
      GetEAStatistics(start, end, stats);
      
      if(ArraySize(stats) > 0)
        {
         for(int i = 0; i < ArraySize(stats); i++)
           {
            FileWrite(handle, "│");
            FileWrite(handle, "│ ┌─ ", stats[i].name, " ─────────────────────────────────");
            FileWrite(handle, "│ │ Magic Number:       ", IntegerToString(stats[i].magic));
            FileWrite(handle, "│ │ Total Trades:       ", IntegerToString(stats[i].totalTrades));
            FileWrite(handle, "│ │ Winning Trades:     ", IntegerToString(stats[i].winningTrades));
            FileWrite(handle, "│ │ Losing Trades:      ", IntegerToString(stats[i].losingTrades));
            FileWrite(handle, "│ │ Win Rate:           ", DoubleToString(stats[i].winRate, 2), "%");
            FileWrite(handle, "│ │ Total P/L:          $", DoubleToString(stats[i].totalProfit, 2));
            FileWrite(handle, "│ └─────────────────────────────────────────────────────");
            
            if(i < ArraySize(stats) - 1)
               FileWrite(handle, "│");
           }
        }
      else
        {
         FileWrite(handle, "│ No trades recorded in this period.");
        }
      
      FileWrite(handle, "└───────────────────────────────────────────────────────────┘");
      
      FileWrite(handle, "");
      FileWrite(handle, "┌─ PROTECTION STATUS ───────────────────────────────────────┐");
      FileWrite(handle, "│ Trading Stopped:    ", gl_IsStopped ? "YES" : "NO");
      if(gl_IsStopped) 
         FileWrite(handle, "│ Stop Reason:        ", gl_StopReason);
      FileWrite(handle, "│ Partial Close:      ", gl_PartialClosed ? "YES" : "NO");
      FileWrite(handle, "│ Aggressive Mode:    ", InpAggressiveMode ? "ON" : "OFF");
      FileWrite(handle, "└───────────────────────────────────────────────────────────┘");
      
      FileWrite(handle, "");
      FileWrite(handle, "────────────────────────────────────────────────────────────");
      FileWrite(handle, "Report generated by Guardian Equity Protector v1.00");
      FileWrite(handle, "Copyright 2025, Antigravity Agent");
      
      FileClose(handle);
      Print("Guardian: Enhanced report saved to ", filename);
     }
   else
     {
      Print("Guardian: Failed to create report file. Error: ", GetLastError());
     }
  }

//+------------------------------------------------------------------+
//| Dashboard Functions                                              |
//+------------------------------------------------------------------+
void CreateDashboard()
  {
   // Background
   CreateRectLabel("Guardian_BG", 10, 10, 280, 220, InpBgColor, BORDER_FLAT);
   
   // Title
   CreateLabel("Guardian_Title", "GUARDIAN PROTECTOR", 20, 20, clrGold, 10, true);
   
   // Status
   CreateLabel("Guardian_Status", "Status: MONITORING", 20, 45, clrLime, 9);
   
   // Metrics
   CreateLabel("Guardian_PnL", "Daily PnL: 0.00%", 20, 70, InpTextColor, 9);
   CreateLabel("Guardian_Max", "Max PnL: 0.00%", 20, 90, InpTextColor, 9);
   CreateLabel("Guardian_Lock", "Lock Lvl: --", 20, 110, clrGray, 9);
   CreateLabel("Guardian_Limit", "Hard Stop: -" + DoubleToString(InpMaxLossPercent, 1) + "%", 20, 130, clrRed, 9);   
   
   // Additional Metrics
   CreateLabel("Guardian_Equity", "Equity: $0.00", 20, 150, InpTextColor, 9);
   CreateLabel("Guardian_Floating", "Floating: $0.00", 20, 170, InpTextColor, 9);
   CreateLabel("Guardian_Mode", "Mode: Normal", 20, 190, clrGray, 9);
  }

void UpdateDashboard(double pnl, double max, double lock)
  {
   // Update Status
   if(gl_IsStopped)
     {
      ObjectSetString(0, "Guardian_Status", OBJPROP_TEXT, "Status: STOPPED (" + gl_StopReason + ")");
      ObjectSetInteger(0, "Guardian_Status", OBJPROP_COLOR, clrRed);
     }
   else
     {
      ObjectSetString(0, "Guardian_Status", OBJPROP_TEXT, "Status: MONITORING");
      ObjectSetInteger(0, "Guardian_Status", OBJPROP_COLOR, clrLime);
     }
     
   // Update PnL
   string pnlText = "Daily PnL: " + DoubleToString(pnl, 2) + "%";
   ObjectSetString(0, "Guardian_PnL", OBJPROP_TEXT, pnlText);
   ObjectSetInteger(0, "Guardian_PnL", OBJPROP_COLOR, pnl >= 0 ? InpPositiveColor : InpNegativeColor);
   
   // Update Max
   string maxText = "Max PnL: " + (max > -900 ? DoubleToString(max, 2) + "%" : "--");
   ObjectSetString(0, "Guardian_Max", OBJPROP_TEXT, maxText);
   
   // Update Lock
   string lockText = "Lock Lvl: " + (lock > -900 ? DoubleToString(lock, 2) + "%" : "None");
   ObjectSetString(0, "Guardian_Lock", OBJPROP_TEXT, lockText);
   ObjectSetInteger(0, "Guardian_Lock", OBJPROP_COLOR, lock > -900 ? clrGold : clrGray);   
   
   // Update Additional Metrics
   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double floating = equity - balance;
   
   ObjectSetString(0, "Guardian_Equity", OBJPROP_TEXT, "Equity: $" + DoubleToString(equity, 2));
   ObjectSetString(0, "Guardian_Floating", OBJPROP_TEXT, "Floating: $" + DoubleToString(floating, 2));
   ObjectSetInteger(0, "Guardian_Floating", OBJPROP_COLOR, floating >= 0 ? InpPositiveColor : InpNegativeColor);
   
   string modeText = InpAggressiveMode ? "Mode: AGGRESSIVE" : "Mode: Normal";
   color modeColor = InpAggressiveMode ? clrOrange : clrGray;
   ObjectSetString(0, "Guardian_Mode", OBJPROP_TEXT, modeText);
   ObjectSetInteger(0, "Guardian_Mode", OBJPROP_COLOR, modeColor);
   
   ChartRedraw();
  }

void CreateLabel(string name, string text, int x, int y, color clr, int fontSize, bool bold=false)
  {
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
   
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, fontSize);
   ObjectSetString(0, name, OBJPROP_FONT, bold ? "Arial Bold" : "Arial");
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void CreateRectLabel(string name, int x, int y, int w, int h, color bg, ENUM_BORDER_TYPE border)
  {
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, border);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }
//+------------------------------------------------------------------+