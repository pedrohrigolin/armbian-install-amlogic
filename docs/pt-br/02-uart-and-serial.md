# 02 — Conexão UART / Console Serial

> **Language / Idioma:** [English](../en/02-uart-and-serial.md) | **[🟢 Português]**

[← Anterior: 01 — Boot e Layout](01-boot-and-layout.md) | [Índice da Wiki](README.md) | [Próximo: 03 — Preparação, Backups e Recuperação →](03-preparation-and-backups.md)

---

Para portar um novo dispositivo ou extrair e validar assets com segurança, o acesso ao **console serial UART** da placa é indispensável. Diferente da saída de vídeo HDMI — que só dá sinal depois que o bootloader já carregou scripts ou o kernel —, a porta UART transmite mensagens em tempo real desde o primeiro instante de energização (BootROM BL1, inicialização de RAM no BL2 e prompt interativo do U-Boot).

## 1. Adaptadores USB-TTL Recomendados (Lógica 3.3V)

As portas UART dos SoCs Amlogic operam exclusivamente em **nível lógico TTL de `3.3V`**. Para conectá-las a uma porta USB do computador, utiliza-se um conversor USB-Serial TTL:

- **Silicon Labs CP2102** *(utilizado nos testes deste projeto)*: excelente custo-benefício, driver `cp210x` nativo no kernel Linux (exposto como `/dev/ttyUSB0`) e operação estável tanto em `115200` quanto em taxas altas como `921600`.
- **FTDI FT232RL**: muito confiável e com suporte nativo (`ftdi_sio`); a maioria dos módulos possui um jumper físico de seleção entre `3.3V` e `5V` — **mantenha-o sempre na posição `3.3V`**.
- **WCH CH340G / CH343**: alternativa econômica e comum, também reconhecida nativamente no Linux (`ch341`).

> [!CAUTION]
> **Atenção ao nível de tensão.** Nunca conecte adaptadores seriais padrão **RS-232** (conector DB9, que trabalha com `±12V`) nem módulos USB-TTL configurados para **lógica de `5V`** diretamente aos pinos da placa: isso queima as portas de I/O do SoC Amlogic.

---

## 2. Localizando os Pinos de UART na Placa (3 Formatos Comuns)

Ao abrir o gabinete do dispositivo, procure no PCB um agrupamento de **3 ou 4 contatos alinhados** próximos à borda, ao SoC ou ao conector de alimentação. Nas placas Amlogic de consumo, eles costumam aparecer em um destes três formatos:

### 2.1 Furos passantes (*through-hole*) com marcação no PCB

O cenário mais prático: furos metalizados no passo padrão de `2.54 mm` com a serigrafia **`RX`**, **`TX`** e **`GND`** impressa ao lado (permite soldar uma barra de pinos macho ou encaixar conectores de teste com firmeza).

![Placa com furos passantes identificados como RX, TX e GND](../images/uart-through-hole-labeled.jpg)

### 2.2 Pontos de teste superficiais (*SMD test pads*) com marcação

Algumas placas não furam o PCB, expondo apenas pequenas ilhas circulares planas de cobre na superfície com **`TX`**, **`RX`** e **`GND`** impressos ao lado:

![Placa com test pads superficiais identificados como TX, RX e GND](../images/uart-test-pads-labeled.jpg)

- **Cuidado mecânico ao soldar em *test pads***: como não há furo atravessando a placa, a ilha de cobre é colada apenas à resina superficial. Estanhe levemente o pad, utilize fios finos e flexíveis (como `AWG 28` ou `AWG 30`) e **prenda os fios na carcaça ou na borda do PCB com fita Kapton/isolante** para aliviar tração — um puxão direto no cabo arranca facilmente a ilha de cobre da placa.

### 2.3 Conector de 4 furos sem marcação de sinais

Muito frequente em placas compactas: uma moldura retangular branca com **4 furos alinhados** (em que o pino 1 costuma ter ilha quadrada e os outros três têm ilhas redondas), sem nenhuma legenda indicando qual pino é qual:

![Placa Amlogic S905X3 com conector UART de 4 furos sem serigrafia](../images/uart-through-hole-unlabeled.jpg)

#### Como descobrir cada pino com um multímetro (antes de ligar no adaptador):

1. **Identificar o `GND` (com a placa DESLIGADA)**:
   - Coloque o multímetro no **teste de continuidade** (bipe / escala baixa de resistência).
   - Encoste uma ponteira na carcaça metálica blindada da porta HDMI, USB ou RJ45 e teste cada um dos 4 furos com a outra ponteira. O furo que apitar (`~0 Ω`) é o **`GND`**.
2. **Separar `VCC`, `TX` e `RX` (com a placa LIGADA, escala de tensão contínua `20V DC`)**:
   - Mantenha a ponteira preta na blindagem metálica (`GND`) e meça os 3 furos restantes com cuidado para não escorregar e fechar curto entre dois pinos vizinhos:
   - **`VCC` (`3.3V` ou `5V` fixos)**: permanece cravado na tensão de alimentação desde o instante em que a fonte é plugada, sem oscilar. **Anote qual é para deixá-lo DESCONECTADO.**
   - **`TX` da placa**: sobe para perto de `3.3V`, mas apresenta **pequenas quedas/oscilações rápidas** nos primeiros segundos de boot (por volta de `2.8V`–`3.2V` no multímetro) enquanto o bootloader transmite texto.
   - **`RX` da placa**: pino restante (costuma medir `0V` ou `3.3V` estável via resistor de *pull-up*, sem oscilar sozinho no boot).

---

## 3. Como Conectar os Fios (Ligação Cruzada de 3 Fios)

A comunicação UART liga sempre o transmissor (`TX`) de um lado ao receptor (`RX`) do outro, compartilhando apenas a referência de terra (`GND`):

```text
  Placa Amlogic                       Adaptador USB-TTL (ex.: CP2102)
 ┌─────────────┐                     ┌───────────────────────────────┐
 │         GND ├─────────────────────┤ GND                           │
 │          TX ├─────────────────────┤ RX (ou RXD)                   │
 │          RX ├─────────────────────┤ TX (ou TXD)                   │
 │   VCC (3V3) ├── ✕ NÃO CONECTAR    │ 3V3 / 5V  ── ✕ NÃO CONECTAR   │
 └─────────────┘                     └───────────────────────────────┘
```

| Pino na placa | Conectar em (no CP2102) | Papel |
| :--- | :--- | :--- |
| **`GND`** | **`GND`** | Referência comum de sinal (sem ele saem caracteres corrompidos). |
| **`TX`** | **`RX` / `RXD`** | Dados enviados pela placa para a tela do seu computador. |
| **`RX`** | **`TX` / `TXD`** | Teclas enviadas do seu computador para a placa (interromper o U-Boot e digitar comandos). |
| **`VCC` (`3V3` / `5V`)** | **Nenhum (deixar livre)** | **Nunca conecte** — veja o aviso abaixo. |

> [!WARNING]
> **Nunca ligue o fio `VCC` (`3V3` ou `5V`) entre o adaptador USB-TTL e a placa.** A placa deve ser alimentada exclusivamente pela sua própria fonte DC. Ligar o `VCC` do adaptador injeta corrente pela USB do computador quando a fonte da placa está desligada, impedindo o reset limpo do SoC/eMMC e podendo danificar o regulador de tensão do adaptador ou da placa.

**Dica prática:** Conecte sempre o adaptador USB-TTL ao computador e abra o programa de terminal **antes** de plugar a fonte de energia da placa — assim você captura o log inteiro desde a primeira linha da BootROM.

---

## 4. Parâmetros Seriais e Permissão de Porta no Linux

### 4.1 Velocidades (*baudrates*) usadas em Amlogic

Em todas as placas utiliza-se enquadramento **`8N1`** (8 bits de dados, sem paridade, 1 bit de parada) e **controle de fluxo desativado** (*Hardware Flow Control / RTS-CTS: Off* e *Software Flow Control / XON-XOFF: Off*):

| Baudrate | Onde é encontrado |
| :--- | :--- |
| **`115200`** | Padrão na grande maioria dos SoCs Amlogic (GXL, G12A, SM1 — incluindo **ATV A5**, **BTV B9** e **BTV E10**). Comece sempre testando este valor. |
| **`921600`** | Usado em plataformas mais recentes como a **HTV H8** (SC2 / S905X4). |
| **`1500000`** | Encontrado ocasionalmente em firmwares específicos; teste caso `115200` e `921600` exibam caracteres ilegíveis. |

### 4.2 Identificar a porta e liberar acesso ao seu usuário no Linux

Ao plugar o CP2102 na USB do computador, verifique qual dispositivo foi criado (normalmente `/dev/ttyUSB0`):

```bash
ls -l /dev/ttyUSB* /dev/ttyACM* 2>/dev/null
```

Para abrir a porta serial sem precisar de `sudo`, adicione seu usuário ao grupo dono do dispositivo (`dialout` no Debian/Ubuntu, ou `uucp` no Arch Linux) e faça logout/login da sessão:

```bash
sudo usermod -aG dialout "$USER"
```

---

## 5. Programas de Terminal e Gravação de Log

Sempre ative a **gravação em arquivo de log** durante extrações e testes: muitas mensagens críticas da BootROM (`eMMC boot @ 0`, `CHK`, `MPT`) passam pela tela em frações de segundo.

### 5.1 `picocom` via linha de comando (recomendado no Linux)

Leve, direto e sem configurações ocultas que ativem controle de fluxo por engano:

```bash
# Instalação (Debian / Ubuntu)
sudo apt install picocom

# Conexão padrão em 115200 gravando toda a sessão em arquivo
picocom -b 115200 --logfile sessao-uart.log /dev/ttyUSB0

# Para placas em 921600 (ex.: HTV H8)
picocom -b 921600 --logfile sessao-uart.log /dev/ttyUSB0
```

- **Para encerrar o `picocom`**: pressione **`Ctrl+A`** seguido de **`Ctrl+X`**.

### 5.2 Sugestão prática — `picocom-launcher`

Se você abre sessões seriais com frequência e prefere não digitar porta, baudrate e parâmetros de log manualmente a cada teste, uma sugestão é o **[`picocom-launcher`](https://github.com/pedrohrigolin/picocom-launcher)** (um wrapper interativo para o `picocom`). Ele lista os dispositivos `/dev/ttyUSB*` conectados, traz referência rápida de baudrates comuns em placas embarcadas e suporta gravação de **logfile** direto pelo menu interativo.

### 5.3 Outras alternativas no Linux

- **`tio`**:

  ```bash
  tio -b 115200 --log --log-file sessao-uart.log /dev/ttyUSB0
  ```
  *(Para sair: `Ctrl+T` seguido de `Q`.)*

- **`minicom`**:

  ```bash
  minicom -D /dev/ttyUSB0 -b 115200 -C sessao-uart.log
  ```
  *(Importante: no `minicom`, entre em `Ctrl+A` → `O` → `Serial port setup` e pressione `F` para deixar **Hardware Flow Control : No**, caso contrário o teclado não enviará comandos ao U-Boot.)*

- **`screen`**:

  ```bash
  screen -L -Logfile sessao-uart.log /dev/ttyUSB0 115200
  ```
  *(Para encerrar: `Ctrl+A` seguido de `K` e confirme com `y`.)*

---

## 6. Interrompendo o Autoboot e Diagnóstico Rápido da Serial

Muitos firmwares Amlogic (e o próprio `aml_autoscript`, que define `bootdelay=1`) esperam apenas **1 segundo** antes de iniciar o sistema automaticamente. Para cair no prompt do U-Boot (`gxl_p212_v1#`, `sc2_ah212#`, etc.):

1. Deixe a janela do terminal serial aberta e focada **antes** de ligar a placa.
2. Comece a pressionar repetidamente **`Enter`** (ou `Espaço`) no teclado **no exato instante em que conectar a fonte de energia** da placa, até o prompt `#` aparecer e parar a contagem.

### Tabela de sintomas comuns na UART

| O que acontece no terminal | Causa mais provável | Solução |
| :--- | :--- | :--- |
| Tela 100% em branco ao ligar a placa | `TX` e `RX` ligados sem cruzar (`TX→TX`), pino errado no PCB ou porta `/dev/ttyUSB*` incorreta | Inverta os fios `TX` e `RX` entre si e confira se o `GND` está firme. |
| Saem símbolos ilegíveis (`▒▒x~`) no instante em que liga | Taxa de baudrate incompatível ou fio `GND` desconectado/mal soldado | Confira a continuidade do `GND`; troque o baudrate de `115200` para `921600` (ou `1500000`). |
| O começo do boot sai ilegível por 1 linha e logo depois fica texto normal (ou vice-versa) | Alguns SoCs mudam o baudrate entre a BootROM/BL2 e o kernel, ou há `console=` com velocidade diferente | Use o baudrate em que o **U-Boot** fica legível (é nele que você interage na extração). |
| Você lê todo o log perfeitamente, mas `Enter` não interrompe o U-Boot nem digita nada | Fio `TX do adaptador → RX da placa` aberto/solda fria, *Hardware Flow Control* ativado, ou o firmware de fábrica veio com `bootdelay=0` | Desative `RTS/CTS` no terminal (use `picocom`), revise a solda do pino `RX` na placa e, se a fiação estiver boa, veja o caso de `bootdelay=0` abaixo. |

### 6.1 Quando o firmware vem com `bootdelay=0`

Alguns firmwares de fábrica saem configurados com `bootdelay=0` no ambiente do U-Boot. Quando isso acontece, mesmo com a solda, o adaptador e o terminal 100% corretos, o U-Boot pula completamente a espera por tecla e carrega o Android no mesmo milissegundo — fazendo parecer que o pino `RX` não responde.

Antes de partir para o Capítulo 03, existem **duas formas** de destravar o prompt do U-Boot sem estragar o estado original de fábrica da placa:

#### Opção 1 — Tentar `Reboot to bootloader` pelo Recovery do Android (não modifica nada)

Se o Android original ainda está funcionando na placa, vale testar este caminho primeiro porque ele não grava nenhuma alteração na eMMC:

1. Desligue a placa, mantenha pressionado o **botão físico de recovery** (geralmente escondido dentro do conector AV/P2 ou em um furo lateral marcado *Reset*) e ligue a fonte até aparecer o menu do **Android Recovery** na saída HDMI (ou, se você tiver depuração USB ativa, execute `adb reboot recovery`).
2. Navegue pelo menu com um teclado USB e procure a opção **`Reboot to bootloader`**.
3. Mantenha o terminal serial aberto: em alguns firmwares Amlogic, essa opção faz o U-Boot parar automaticamente no prompt `#` na porta UART logo no reinício.

> [!NOTE]
> Esse método nem sempre funciona: vários firmwares removem a opção do menu de recovery ou redirecionam `Reboot to bootloader` para o modo *fastboot* / *USB burning* em vez do prompt interativo da serial. Se não cair no prompt `#`, siga para a Opção 2.

#### Opção 2 — Destravar apenas o `bootdelay` com um `aml_autoscript` mínimo (recomendado)

Nesta etapa você **ainda não fez o backup completo da eMMC** (que acontece no [Capítulo 03](03-preparation-and-backups.md)). Por isso, **não** é recomendável disparar ainda o `aml_autoscript` completo dos scripts de boot do projeto — ele apagaria 84 variáveis originais do Android antes mesmo de você guardar o backup de fábrica.

A abordagem mais limpa e segura é compilar um **`aml_autoscript` mínimo** que altera **unicamente** a variável `bootdelay` para `2` segundos, preservando intacto todo o restante do ambiente de fábrica:

1. No seu computador Linux, instale o pacote `u-boot-tools` (que fornece o `mkimage`):

   ```bash
   sudo apt install u-boot-tools
   ```

2. Crie o arquivo de texto `bootdelay.cmd` com apenas os comandos para aumentar o tempo de espera e salvar o ambiente:

   ```bash
   cat << 'EOF' > bootdelay.cmd
   setenv bootdelay 2
   saveenv
   EOF
   ```

3. Compile `bootdelay.cmd` para o formato de script executável do U-Boot (`aml_autoscript`):

   ```bash
   mkimage -C none -A arm -T script -d bootdelay.cmd aml_autoscript
   ```

4. Copie o arquivo `aml_autoscript` gerado para a **raiz de uma partição FAT32** em um pendrive (de preferência um pendrive separado, ou anote para substituí-lo depois).
5. Com o terminal serial aberto gravando log e **apenas esse pendrive conectado**, mantenha pressionado o **botão físico de recovery** e ligue a alimentação da placa. O U-Boot de fábrica entrará no fluxo de atualização, lerá o `aml_autoscript` do pendrive, executará `setenv bootdelay 2` + `saveenv` (visível no log da UART) e seguirá o boot normalmente.
6. Remova esse pendrive (ou apague o `aml_autoscript` temporário) e reinicie a placa: agora o log da UART exibirá a contagem regressiva (`Hit any key to stop autoboot: 2`), permitindo interromper o U-Boot com `Enter` tranquilamente.

> [!WARNING]
> **Não confunda este arquivo com os scripts oficiais da extração.** Assim que confirmar na UART que o `bootdelay` foi destravado, **apague esse `aml_autoscript` temporário** antes de preparar o pendrive do Armbian no [Capítulo 04 — Passo 0](04-step0-uboot-env.md). No Passo 0 da extração, o pendrive deve conter exclusivamente os scripts oficiais da branch `main` de `pedrohrigolin/amlogic-bootscripts-Armbian`.

---

[← Anterior: 01 — Boot e Layout](01-boot-and-layout.md) | [Índice da Wiki](README.md) | [Próximo: 03 — Preparação, Backups e Recuperação →](03-preparation-and-backups.md)
