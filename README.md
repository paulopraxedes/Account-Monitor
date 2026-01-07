# Guardian Equity Protector 🛡️

**Version:** 1.00  
**Language:** MQL5  
**Developer:** Paulo Praxedes  

## 📖 Visão Geral

O **Guardian Equity Protector** é um utilitário avançado de gestão de risco para MetaTrader 5. Ele monitora a conta em tempo real e atua "em cima" de outras operações (sejam manuais ou de outros robôs), garantindo que os lucros do dia sejam protegidos e as perdas limitadas.

### Principais Funcionalidades

1.  **Stop de Prejuízo Diário (Hard Stop):** Fecha todas as posições se o prejuízo do dia atingir uma porcentagem definida.
2.  **Trailing Profit (Proteção de Lucro):** Conforme o lucro do dia sobe, o robô "trava" uma porcentagem desse lucro. Se o lucro devolver e tocar nesse nível, ele fecha tudo para garantir o ganho.
3.  **Fechamento Parcial Inteligente:** Realiza lucros parciais automaticamente quando o lucro está muito acima do nível travado, garantindo dinheiro no bolso.
4.  **Auto Relatório Diário:** Gera um relatório detalhado (TXT) ao final do dia com estatísticas de performance.
5.  **Reinício Automático:** Reset automático dos parâmetros na virada do dia (meia-noite) e reabilitação automática do botão "AlgoTrading" se tiver sido desligado por proteção.
6.  **Dashboard Visual:** Painel informativo direto no gráfico.

---

## ⚙️ Instalação

1.  Copie o arquivo `Guardian_Equity_Protector.mq5` para a pasta `MQL5\Experts\` do seu MetaTrader 5.
2.  **Importante:** Vá em `Ferramentas > Opções > Expert Advisors` e marque **"Permitir importação de DLL"**.
    *   *Isso é necessário para que o robô consiga ligar/desligar o botão AutoTrading automaticamente.*
3.  Compile o código no MetaEditor ou reinicie o MT5.
4.  Arraste o robô para **apenas um** gráfico qualquer (ex: EURUSD M1). Ele monitora a conta toda, não precisa estar em todos os gráficos.

---

## 🚀 Como Usar

Ao iniciar, o robô calcula seu saldo inicial do dia (descontando lucros já realizados hoje, se houver).

*   **Status: MONITORING** - O robô está vigiando.
*   **Status: STOPPED** - Algum limite foi atingido (Stop Loss ou Take Profit travado). O robô fechou as posições e desligou o AutoTrading.
    *   *Nota:* Na virada do dia (00:00), ele voltará para MONITORING e ligará o AutoTrading sozinho.

---

## 📁 Exemplos de Configuração (.set)

Abaixo estão exemplos de configurações prontos para uso. Você pode salvar esse conteúdo em arquivos `.set` na pasta `MQL5\Presets\` para carregar facilmente.

### 1. Conservador (Capital Preservation)
*Foco em proteger o capital. Trava o lucro cedo e mantém stops curtos.*

```ini
; --- Guardian Equity Protector: CONSERVATIVE ---
; Arquivo: conservative.set

; Risk Management
InpMaxLossPercent=5.0          ; Aceita perder no máximo 5% do saldo no dia
InpStartTrailPercent=1.5       ; Começa a proteger lucro quando atingir 1.5% de ganho
InpStepProfitPercent=1.0       ; Sobe o nível de proteção a cada 1.0% extra
InpStepLockPercent=0.8         ; Sobe 0.8% no nível de proteção a cada degrau
InpInitialLockPercent=1.0      ; Primeira trava garante 1.0% de lucro

; Filter Settings
InpMagicNumber=0               ; 0 = Monitora TUDO (Manual + Robôs)
InpSymbolFilter=               ; Vazio = Todos os ativos

; Advanced Protection
InpEnablePartialClose=1        ; Habilita parciais
InpPartialClosePercent=50.0    ; Fecha 50% do lote nas parciais
InpPartialTriggerRatio=0.5

; Aggressive Mode
InpAggressiveMode=0            ; Modo Agressivo DESLIGADO
InpAggressiveMultiplier=1.5

; Notifications
InpEnableAlerts=1
InpEnablePushNotif=1           ; Enviar notificação para o celular
```

### 2. Balanceado (Recomendado)
*Equilibrio entre deixar o lucro correr e proteger o ganho.*

```ini
; --- Guardian Equity Protector: BALANCED ---
; Arquivo: balanced.set

; Risk Management
InpMaxLossPercent=8.0          ; Max Loss 8%
InpStartTrailPercent=2.5       ; Começa a proteger com 2.5% de lucro
InpStepProfitPercent=1.5       ; Degrau de 1.5%
InpStepLockPercent=1.2         ; Trava sobe 1.2%
InpInitialLockPercent=2.0      ; Garante 2.0% inicial

; Filter Settings
InpMagicNumber=0
InpSymbolFilter=

; Advanced Protection
InpEnablePartialClose=1
InpPartialClosePercent=50.0
InpPartialTriggerRatio=0.5

; Aggressive Mode
InpAggressiveMode=0
InpAggressiveMultiplier=1.5

; Notifications
InpEnableAlerts=1
InpEnablePushNotif=1
```

### 3. Agressivo (Alta Volatilidade)
*Para dias de notícia ou alta volatilidade. Usa o "Modo Agressivo" para encurtar a distância do stop gain conforme o lucro explode.*

```ini
; --- Guardian Equity Protector: AGGRESSIVE ---
; Arquivo: aggressive.set

; Risk Management
InpMaxLossPercent=10.0         ; Aceita até 10% de rebaixamento
InpStartTrailPercent=3.0       ; Só liga com 3% de lucro
InpStepProfitPercent=2.0
InpStepLockPercent=1.5
InpInitialLockPercent=2.0

; Filter Settings
InpMagicNumber=0
InpSymbolFilter=

; Advanced Protection
InpEnablePartialClose=1
InpEnablePartialClose=1
InpPartialClosePercent=50.0

; Aggressive Mode
InpAggressiveMode=1            ; LIGADO: Proteção sobe mais rápido!
InpAggressiveMultiplier=1.5    ; Multiplicador de velocidade da trava

; Notifications
InpEnableAlerts=1
InpEnablePushNotif=1
```

---

## 📊 Relatórios

Os relatórios diários são salvos automaticamente na pasta `MQL5\Files\` com o nome `Guardian_Report_YYYY-MM-DD.txt`. Eles contêm:
*   Saldo Inicial e Final
*   Lucro Realizado e Percentual
*   Estatísticas por Magic Number (performance de cada robô separado)
*   Motivo da parada (Stop Loss, Take Profit, etc.)
