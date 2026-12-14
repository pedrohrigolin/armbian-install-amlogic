# 08 — Criação do Perfil (`.conf`) e Empacotamento do Asset

> **Language / Idioma:** [English](../en/08-profile-configuration.md) | **[🟢 Português]**

[← Anterior: 07 — Método 3 (`reserved` Zerada)](07-method-3-zeroed-reserved.md) | [Índice da Wiki](README.md) | [Próximo: 09 — Auditoria, Validação e Diagnóstico →](09-verification-and-testing.md)

---

Ao concluir o [Método 1](05-method-1-envs-only.md), o [Método 2](06-method-2-ampart-dump.md), o [Método 3](07-method-3-zeroed-reserved.md) (ou o guia local de [SBCs no Capítulo 10](10-bonus-adding-sbcs.md)), você saiu da extração com **cinco anotações** em mãos:

1. O **arquivo `.img`** recém-extraído e limpo (`8 MiB` no Método 1, o dump até `data` — tipicamente `132 MiB` — nos Métodos 2 e 3, ou o `u-boot.bin` recortado na SBC);
2. Qual **método** gerou esse arquivo (`1`, `2` ou `3`);
3. A **marca/modelo comercial e o SoC** real da placa (confirmados nos capítulos anteriores);
4. O valor numérico de **`ASSET_OFFSET`** (em setores de `512` bytes);
5. O valor numérico de **`LINUX_START_SECTOR`** (em setores de `512` bytes).

Este capítulo pega exatamente essas cinco informações e mostra como transformá-las em um perfil funcional para o `armbian-install-amlogic`, acompanhando a **trajetória real de trabalho na bancada**:

1. Primeiro, você escolhe o identificador padronizado dos arquivos e monta o `.conf` linha por linha a partir das suas anotações.
2. Em seguida, entende como fazer **testes rápidos de bancada usando `ASSET_SHA256=""`** enquanto ainda está validando se a placa realmente inicia pela eMMC (por exemplo, descobrindo na prática se o Método 2 já funciona ou se será preciso aplicar o Método 3).
3. Por fim, com o funcionamento comprovado e auditado, você **fecha o perfil definitivo**: compacta o asset com `gzip -9` e trava o hash `ASSET_SHA256` de 64 caracteres para uso permanente ou envio de pull request.

---

## 1. Escolhendo os Nomes e Entendendo as Pastas do Projeto

Pegue agora as suas **anotações 1, 2 e 3** (o arquivo `.img`, o método usado e o nome do aparelho).

No repositório, cada perfil é formado por um par de arquivos: uma configuração em `armbian-install-amlogic/profiles/` e o binário correspondente em `armbian-install-amlogic/assets/`:

```text
<repositorio>/
├── install-to-system.sh
├── install-to-device.sh
├── install-to-image.sh
└── armbian-install-amlogic/
    ├── profiles/
    │   └── <identificador>.conf
    └── assets/
        └── uboot_<identificador>.img.gz     (ou .img durante testes locais de bancada)
```

Quando você roda um dos injetores (`install-to-system.sh`, `install-to-device.sh` ou `install-to-image.sh`), esse par é instalado dentro do sistema Armbian em `/etc/armbian-install-amlogic/profiles/` e `/etc/armbian-install-amlogic/assets/` — que é de onde o comando `armbian-install-amlogic` os lerá na hora de gravar a eMMC.

### Como definir o `<identificador>` a partir do modelo e do método

Comece formando um nome curto para a placa usando apenas **letras minúsculas, números e sublinhado (`_`)**, sem espaços, acentos ou hifens — normalmente `<marca>_<modelo>` (ex.: `ATV A5` → `atv_a5`; `BTV E10` → `btv_e10`; `HTV H8` → `htv_h8`).

A partir daí, olhe para a sua **anotação 2 (método utilizado)**:

- **Se você veio do Método 2 ([Cap. 06](06-method-2-ampart-dump.md)), do Método 3 ([Cap. 07](07-method-3-zeroed-reserved.md)) ou do guia local de SBCs ([Cap. 10](10-bonus-adding-sbcs.md))**:
  Use o identificador puro, **sem nenhum sufixo**:
  - Arquivo de perfil: `<placa>.conf` (ex.: `atv_a5.conf`, `htv_h8.conf`, `bananapi_m2_pro.conf`)
  - Nome base do asset: `uboot_<placa>.img` (ex.: `uboot_atv_a5.img`, `uboot_htv_h8.img`, `uboot_bananapi_m2_pro.img`)

- **Se você veio do Método 1 — `Envs Only` ([Cap. 05](05-method-1-envs-only.md))**:
  É **obrigatório** acrescentar o sufixo `_envs_only` nos dois arquivos:
  - Arquivo de perfil: `<placa>_envs_only.conf` (ex.: `htv_h8_envs_only.conf`)
  - Nome base do asset: `uboot_<placa>_envs_only.img` (ex.: `uboot_htv_h8_envs_only.img`)

  *Por que essa regra existe?* Uma mesma placa pode ter dois perfis oficiais coexistindo no repositório (como ocorre na HTV H8, que possui `htv_h8.conf` pelo Método 3 e `htv_h8_envs_only.conf` pelo Método 1). O sufixo evita colisão de arquivos e deixa claro que aquele perfil grava apenas o ambiente de `8 MiB`, dependendo do bootloader original em `boot0`/`boot1`.

Se durante a extração você salvou o `.img` com um nome provisório (como `dump.img`), já renomeie-o agora para o nome base definitivo (`uboot_<identificador>.img`).

---

## 2. Regras Sintáticas do Arquivo `.conf`

Antes de escrever as linhas do arquivo, vale entender **como os scripts do projeto leem o `.conf`**, pois isso explica todas as regras de formatação:

1. **Na abertura do menu de placas (`Select Device Model`)**: antes mesmo de você escolher um dispositivo, o `armbian-install-amlogic` varre todos os `*.conf` usando `grep` para extrair o texto que estiver dentro das aspas duplas de `BOARD_NAME="..."`. Já os injetores (`install-to-system.sh`, `install-to-device.sh` e `install-to-image.sh`) leem `BOARD_NAME`, `ASSET_FILE` e `ASSET_SHA256` linha a linha para montar a lista de seleção e validar os arquivos.
2. **Ao confirmar a placa escolhida**: o `armbian-install-amlogic` limpa qualquer valor anterior das variáveis na memória e executa `source "$SELECTED_CONF"` diretamente no Bash.

Por causa desses dois mecanismos, siga sempre quatro regras simples ao editar seu `.conf`:

- Escreva `CHAVE=VALOR` **sem espaços antes ou depois do `=`** (em Bash, `ASSET_OFFSET = 0` tentaria executar um comando chamado `ASSET_OFFSET` em vez de atribuir a variável).
- **`BOARD_NAME` deve estar obrigatoriamente entre aspas duplas** (`BOARD_NAME="..."`), sem aspas duplas internas no texto. Se você omitir as aspas ou usar aspas simples, o `grep` do menu não encontrará o nome e exibirá o nome bruto do arquivo `.conf` na tela.
- Coloque apenas atribuições das variáveis documentadas abaixo (linhas iniciadas por `#` são aceitas como comentário, mas nunca insira comandos executáveis no perfil).
- Salve o arquivo com quebras de linha padrão Unix (`LF`, não `CRLF` de editores Windows, pois um `\r` no fim da linha quebraria caminhos e números no `source`).

---

## 3. Montando o `.conf` Linha por Linha (a Partir das Suas Anotações)

Crie um arquivo novo em `armbian-install-amlogic/profiles/<identificador>.conf`. Abaixo está como preencher cada uma das **seis variáveis**, conectando diretamente com a ficha que você trouxe da extração:

### 3.1 `BOARD_NAME` — usando suas anotações 2 e 3 (Modelo/SoC + Método)

Define o nome que aparecerá para o usuário no menu `Select Device Model` e na tela de confirmação `CRITICAL WARNING` antes do wipe da eMMC.

- **Nos Métodos 2 e 3**: escreva `"<Marca Modelo> (<SoC Comercial>)"`.
  ```ini
  BOARD_NAME="ATV A5 (S905X3)"
  ```
- **No Método 1 (`Envs Only`)**: acrescente obrigatoriamente **`(Envs Only)`** ao final do nome:
  ```ini
  BOARD_NAME="HTV H8 (S905X4) (Envs Only)"
  ```

### 3.2 `AUTHOR` — identificação de autoria

Seu nome ou usuário do GitHub entre aspas duplas, registrando quem realizou a extração e validou o perfil em hardware real:

```ini
AUTHOR="Seu Nome"
```

### 3.3 `ASSET_OFFSET` — usando sua anotação 4

Transcreva exatamente o número inteiro em **setores de `512` bytes** que você anotou ao final do capítulo de extração:

- **Se veio do Método 2 ou do Método 3**: você extraiu desde o byte `0` da eMMC, portanto:
  ```ini
  ASSET_OFFSET=0
  ```
- **Se veio do Método 1 (`Envs Only`)**: use o setor inicial da faixa do `env` apontado pelo `tools/find_nonzero.py` no Passo 3.1 do Capítulo 05 (ex.: `237568` quando o `env` fica em `116 MiB`):
  ```ini
  ASSET_OFFSET=237568
  ```
- **Se veio do Capítulo 10 (SBC para uso local)**: use o deslocamento em setores anotado a partir do `platform_install.sh` (tipicamente `ASSET_OFFSET=1`).

Durante a Fase 1 da instalação (logo após o `wipe` e o `wipefs`, e antes do `fdisk`), o instalador passará esse número para o `seek=` do `dd` (`dd ... of="$TARGET_DISK" bs=512 seek="$ASSET_OFFSET" conv=notrunc,nocreat`). Nunca escreva bytes nem MiB neste campo — a unidade é sempre setores de `512` bytes.

### 3.4 `ASSET_FILE` — usando o nome base definido na Seção 1

Aponte para o caminho onde o asset ficará **dentro do sistema Armbian instalado**, juntando o diretório fixo `/etc/armbian-install-amlogic/assets/` com o nome `uboot_<identificador>.img` escolhido na Seção 1:

```ini
ASSET_FILE="/etc/armbian-install-amlogic/assets/uboot_atv_a5.img"
```
*(Ou `/etc/armbian-install-amlogic/assets/uboot_htv_h8_envs_only.img` no Método 1.)*

> [!IMPORTANT]
> **Escreva sempre `.img` no final de `ASSET_FILE` — nunca coloque `.img.gz` aqui!**
> Mesmo que no repositório (e no pendrive) o arquivo vá ficar compactado como `.img.gz`, `ASSET_FILE` funciona como o **nome-base canônico** para suportar os dois formatos de instalação:
> 1. Os injetores (`install-to-system.sh`, `install-to-device.sh` e `install-to-image.sh`) pegam apenas o nome final (`basename`) dessa variável e procuram automaticamente tanto `uboot_<id>.img.gz` quanto `uboot_<id>.img` dentro da pasta `armbian-install-amlogic/assets/` do repositório, permitindo que o usuário escolha no menu se quer instalar comprimido (`.img.gz`) ou descomprimido (`.img`).
> 2. Na hora de gravar a eMMC, o `armbian-install-amlogic` procura primeiro o caminho `.img`; se não encontrar, tenta automaticamente `${ASSET_FILE}.gz`, testa a integridade com `pigz -t` / `gzip -t` e descomprime em tempo real direto para o `dd`.
> 3. Se você escrever `.img.gz` em `ASSET_FILE`, o modo descomprimido deixará de funcionar e o fallback procurará por um inexistente `.img.gz.gz`.

### 3.5 `ASSET_SHA256` — trava de integridade do conteúdo descomprimido

Recebe o hash SHA-256 (64 caracteres hexadecimais entre aspas duplas) calculado **sobre o arquivo `.img` descomprimido**, ou fica temporariamente vazio (`""`) enquanto você realiza os primeiros testes na bancada:

```ini
# Durante os testes iniciais na bancada (veja a Seção 6.1):
ASSET_SHA256=""

# Ou, após validar e fechar o asset definitivo (veja a Seção 6.2):
ASSET_SHA256="1db4bd2b231eafa313b7f2093b0bec5414318bf60b08090fe0527beecc867a57"
```

*(A [Seção 6](#6-ciclo-prático-teste-de-bancada-asset_sha256-vs-fechamento-definitivo) detalha quando deixar em branco, o que os scripts fazem nos dois casos e como gerar o hash definitivo.)*

### 3.6 `LINUX_START_SECTOR` — usando sua anotação 5

Transcreva o setor inicial da partição 1 (`BOOT`, FAT32) que você calculou ao final do capítulo de extração:

- **Nos dumps padrão de `132 MiB` (Métodos 2 e 3)**: `(132 + 4) × 2048` =
  ```ini
  LINUX_START_SECTOR=278528
  ```
- **No Método 1 (`Envs Only` com `env` de `8 MiB` em `116 MiB`)**: `(124 + 4) × 2048` =
  ```ini
  LINUX_START_SECTOR=262144
  ```
- **No guia local de SBCs ([Capítulo 10](10-bonus-adding-sbcs.md))**: tipicamente `LINUX_START_SECTOR=32768` (`16 MiB`, ou o valor calculado pelo script daquele capítulo).
- *(Se na sua placa o `find_nonzero.py` ou o `ampart` mostrou offsets diferentes de `116 MiB` ou `132 MiB`, use sempre o número que saiu da fórmula no capítulo anterior, nunca copie `262144` ou `278528` às cegas.)*

**Como o instalador usa esse valor para proteger a placa**: quando um perfil define `LINUX_START_SECTOR`, ele substitui o `OFFSET_START` genérico no `fdisk`. Antes de iniciar o wipe da eMMC, a função `validate_layout` do `armbian-install-amlogic` mede o tamanho real descomprimido do seu asset (`asset_bytes`) e confere se:

```text
ASSET_OFFSET × 512 + asset_bytes <= LINUX_START_SECTOR × 512
```

Se você errar a conta e o fim do asset invadir o setor onde começaria a partição `BOOT`, o instalador bloqueia a operação na hora com `Pre-flight validation failed: ... overlaps the first partition`, sem apagar um único byte do disco.

---

## 4. Da Ficha de Anotações ao `.conf` Pronto: Exemplos Completos

Veja na prática como as cinco anotações trazidas dos capítulos anteriores se encaixam diretamente no arquivo `.conf` finalizado nos dois cenários do projeto. *(Nos primeiros testes de bancada antes de fechar o asset definitivo, `ASSET_SHA256` pode começar vazio `""` e receber os 64 caracteres hexadecimais apenas na [Seção 6.2](#62-fase-de-fechamento--compactando-em-imggz-e-travando-o-asset_sha256).)*

### 4.1 Exemplo A — Vindo do Método 2 ([Cap. 06](06-method-2-ampart-dump.md)) ou Método 3 ([Cap. 07](07-method-3-zeroed-reserved.md))

Suponha que você terminou o Capítulo 07 na **HTV H8** com esta ficha anotada (o raciocínio é 100% idêntico para `atv_a5.conf`, `btv_b9.conf` e `btv_e10.conf` vindos do Capítulo 06):

- **Anotação 1 (Arquivo limpo)**: `uboot_htv_h8.img` (`132 MiB`, cujo `sha256sum` descomprimido deu `433aa13cfc2dd7be76d8f0e05c45bd77fa09a7b08a2285ff646ccd8278a74d91`)
- **Anotação 2 (Método)**: Método 3 → identificador sem sufixo (`htv_h8`)
- **Anotação 3 (Modelo e SoC)**: `HTV H8` / `S905X4`
- **Anotação 4 (`ASSET_OFFSET`)**: `0`
- **Anotação 5 (`LINUX_START_SECTOR`)**: `278528`

**Resultado — `armbian-install-amlogic/profiles/htv_h8.conf`** *(acompanhado de `armbian-install-amlogic/assets/uboot_htv_h8.img.gz`)*:

```ini
BOARD_NAME="HTV H8 (S905X4)"
AUTHOR="Pedro Rigolin"
ASSET_OFFSET=0
ASSET_FILE="/etc/armbian-install-amlogic/assets/uboot_htv_h8.img"
ASSET_SHA256="433aa13cfc2dd7be76d8f0e05c45bd77fa09a7b08a2285ff646ccd8278a74d91"
LINUX_START_SECTOR=278528
```

### 4.2 Exemplo B — Vindo do Método 1 / `Envs Only` ([Cap. 05](05-method-1-envs-only.md))

Agora veja a mesma placa extraída pelo Capítulo 05 (`Envs Only`), usando a ficha obtida no `tools/find_nonzero.py`:

- **Anotação 1 (Arquivo extraído)**: `uboot_htv_h8_envs_only.img` (`8 MiB`, cujo `sha256sum` descomprimido deu `693075f87ec94d9ae5a0ca81dd8ca01428f2d6c79288561c4d4e3e322d1f77c5`)
- **Anotação 2 (Método)**: Método 1 (`Envs Only`) → exige sufixo `_envs_only` nos nomes de arquivo e `(Envs Only)` ao final de `BOARD_NAME`
- **Anotação 3 (Modelo e SoC)**: `HTV H8` / `S905X4`
- **Anotação 4 (`ASSET_OFFSET`)**: `237568`
- **Anotação 5 (`LINUX_START_SECTOR`)**: `262144`

**Resultado — `armbian-install-amlogic/profiles/htv_h8_envs_only.conf`** *(acompanhado de `armbian-install-amlogic/assets/uboot_htv_h8_envs_only.img.gz`)*:

```ini
BOARD_NAME="HTV H8 (S905X4) (Envs Only)"
AUTHOR="Pedro Rigolin"
ASSET_OFFSET=237568
ASSET_FILE="/etc/armbian-install-amlogic/assets/uboot_htv_h8_envs_only.img"
ASSET_SHA256="693075f87ec94d9ae5a0ca81dd8ca01428f2d6c79288561c4d4e3e322d1f77c5"
LINUX_START_SECTOR=262144
```

---

## 5. Como Injetar o Perfil na Mídia de Instalação

Com o arquivo `.conf` salvo em `armbian-install-amlogic/profiles/` e o asset correspondente em `armbian-install-amlogic/assets/`, instale-os na mídia do Armbian usando um dos três injetores na raiz do repositório:

1. **Direto em um pendrive/cartão SD já gravado com Armbian e conectado ao seu PC Linux** *(mais prático durante testes de bancada)*:

   ```bash
   sudo ./install-to-device.sh
   # ou apontando o dispositivo diretamente:
   sudo ./install-to-device.sh /dev/sdX
   ```

2. **Direto no Armbian já em execução pelo pendrive/SD na própria placa**:

   ```bash
   sudo ./install-to-system.sh
   ```

3. **Em um arquivo `.img` do Armbian no seu PC Linux antes de gravar o pendrive/SD**:

   ```bash
   sudo ./install-to-image.sh /caminho/para/Armbian_noble_current.img
   ```

No menu interativo do injetor:
1. Marque o seu novo perfil na lista `Select Device Profiles` (ele já aparecerá com o `BOARD_NAME` que você configurou);
2. Escolha o formato de armazenamento na mídia (`Compressed (.img.gz)` é o recomendado; ambos serão validados pelo mesmo `ASSET_SHA256`).

Se `ASSET_SHA256` estiver preenchido, o injetor validará o hash antes de tocar no destino e novamente após gravar os arquivos em `/etc/armbian-install-amlogic/` (removendo o par instalado automaticamente caso haja qualquer falha de gravação).

---

## 6. Ciclo Prático: Teste de Bancada (`ASSET_SHA256=""`) vs. Fechamento Definitivo

Ao desenvolver suporte para uma placa inédita, tentar comprimir tudo em definitivo e cravar o `ASSET_SHA256` antes mesmo do primeiro teste de boot na eMMC só gera retrabalho. Dividir o empacotamento em duas fases evita esse atrito.

### 6.1 Fase de bancada — testando e iterando com `ASSET_SHA256=""`

Quando você acaba de sair do Capítulo 06 (Método 2), por exemplo, o seu arquivo `uboot_<placa>.img` já está limpo, mas você **ainda precisa instalar o Armbian na eMMC com ele** para saber como o U-Boot daquela placa vai reagir ao reiniciar sem o pendrive:
- Pode ser que ele suba de primeira;
- Ou pode ser que a UART mostre `Unrecognized filesystem type` ao ler a FAT32, obrigando você a pegar esse mesmo `uboot_<placa>.img`, aplicar os zeramentos do Capítulo 07 (Método 3) e testar outra instalação na eMMC;
- Ou, se o checkpoint de auditoria no final do capítulo do método (`tools/scan_asset.py --dump-env`) já tiver acusado variáveis de um reboot intermediário, reextraia o arquivo naquele capítulo antes de vir para cá.

Se `ASSET_SHA256` já estivesse preenchido no `.conf`, qualquer alteração de um único byte no arquivo `.img` faria o `install-to-system.sh`, o `install-to-device.sh`, o `install-to-image.sh` e o `armbian-install-amlogic` **abortarem com erro de checksum (`SHA-256 mismatch`)**, exigindo recalcular o hash e editar o `.conf` a cada tentativa.

**O que acontece quando você deixa `ASSET_SHA256=""` no `.conf`:**

1. Tanto os injetores quanto o instalador principal reconhecem que o perfil está sem checksum definido, pulam apenas a comparação do hash SHA-256 e registram um aviso no log:
   `[WARN] ASSET_SHA256 is not set in the profile: skipping SHA-256 check.`
2. **Todas as demais verificações de segurança continuam ativas**: os scripts continuam exigindo que o arquivo do asset exista, testam a integridade do fluxo `gzip` caso ele esteja em `.img.gz`, e rodam integralmente a validação matemática de limites (`validate_layout`) entre `ASSET_OFFSET`, o tamanho do asset e `LINUX_START_SECTOR`.
3. **Você nem precisa comprimir o `.img` a cada teste**: durante a bancada, você pode copiar o próprio `uboot_<identificador>.img` descomprimido para `armbian-install-amlogic/assets/` (ou comprimido rápido com `gzip -1`). Os injetores aceitam `.img` na pasta `assets/` normalmente e até o convertem na hora caso você escolha `.img.gz` ou `.img` no menu interativo.

Ou seja, para ir rapidamente ao seu **primeiro teste real na placa**:
1. Copie o seu `uboot_<identificador>.img` para `armbian-install-amlogic/assets/`;
2. Salve `armbian-install-amlogic/profiles/<identificador>.conf` com `ASSET_SHA256=""` e os valores das suas anotações;
3. Injete na mídia pela [Seção 5](#5-como-injetar-o-perfil-na-mídia-de-instalação) e execute a auditoria e o teste de hardware no [Capítulo 09](09-verification-and-testing.md).

### 6.2 Fase de fechamento — compactando em `.img.gz` e travando o `ASSET_SHA256`

Assim que o dispositivo iniciar perfeitamente pela eMMC nos testes do Capítulo 09 e o arquivo passar na auditoria com `tools/scan_asset.py` (incluindo a conferência do `--dump-env`), o conteúdo binário do asset está **definitivo**. Agora é obrigatório fechar o empacotamento e preencher o `ASSET_SHA256`.

*Por que não manter `ASSET_SHA256=""` para sempre?* Em uso cotidiano ou em perfis distribuídos no repositório, o hash protege o usuário final contra downloads truncados, corrupção silenciosa no cartão SD/pendrive de instalação ou substituição acidental do arquivo em `/etc/armbian-install-amlogic/assets/`. Por isso, **nenhum perfil é aceito em pull request com `ASSET_SHA256` vazio** (veja o [CONTRIBUTING](../../CONTRIBUTING.md)).

*Por que o hash é calculado sobre o `.img` descomprimido e não sobre o `.img.gz`?* Porque o cabeçalho e os blocos de um arquivo `.gz` mudam conforme a ferramenta (`gzip` vs `pigz`), a versão ou o nível (`-1` vs `-9`), e porque o usuário pode optar por instalar o asset descomprimido (`.img`) na mídia. Calculando o SHA-256 sempre sobre o **fluxo descomprimido**, um único hash valida tanto instalações `.img` quanto `.img.gz` (`gzip -dc | sha256sum`).

Execute os quatro passos abaixo para fechar o perfil:

```bash
# 1. Calcule o SHA-256 sobre o arquivo .img descomprimido e copie os 64 caracteres impressos
sha256sum uboot_placa.img

# 2. Compacte com nível máximo (-9) direto para a pasta oficial assets/ do repositório
gzip -9 -c uboot_placa.img > armbian-install-amlogic/assets/uboot_placa.img.gz

# 3. Confirme que o .img.gz está íntegro e que, ao descomprimir, gera exatamente o mesmo hash do passo 1
gzip -t armbian-install-amlogic/assets/uboot_placa.img.gz \
  && gzip -dc armbian-install-amlogic/assets/uboot_placa.img.gz | sha256sum

# 4. Se você havia colocado uma cópia .img descomprimida em assets/ durante os testes de bancada, remova-a
rm -f armbian-install-amlogic/assets/uboot_placa.img
```

*(Como grandes faixas entre `0` e `data` ou dentro dos `8 MiB` do `env` são zeros, um dump de `132 MiB` costuma encolher para `500 KiB–1 MiB` com `gzip -9`, e um asset `Envs Only` de `8 MiB` cai para cerca de `10 KiB`.)*

Por último, abra `armbian-install-amlogic/profiles/<identificador>.conf`, cole os 64 caracteres hexadecimais dentro das aspas de `ASSET_SHA256="..."`, reinjete uma última vez pela [Seção 5](#5-como-injetar-o-perfil-na-mídia-de-instalação) (confirmando a validação do hash no injetor) e finalize a conferência no [Capítulo 09 — Auditoria com `tools/`, Validação em Hardware e Diagnóstico](09-verification-and-testing.md).

---

[← Anterior: 07 — Método 3 (`reserved` Zerada)](07-method-3-zeroed-reserved.md) | [Índice da Wiki](README.md) | [Próximo: 09 — Auditoria, Validação e Diagnóstico →](09-verification-and-testing.md)
