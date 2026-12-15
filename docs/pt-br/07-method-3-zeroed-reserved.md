# 07 — Método 3: Dump até `data` com `reserved` Zerada

> **Language / Idioma:** [English](../en/07-method-3-zeroed-reserved.md) | **[🟢 Português]**

[← Anterior: 06 — Método 2 (Dump com `ampart`)](06-method-2-ampart-dump.md) | [Índice da Wiki](README.md) | [Próximo: 08 — Criação do Perfil (`.conf`) →](08-profile-configuration.md)

---

## Visão Geral e Motivação Técnica

O **Método 3** é uma derivação do Método 2 desenvolvida para dispositivos cujo U-Boot:
1. **Esconde a tabela MBR quando há tabela Amlogic válida**: ao encontrar a EPT (`MPT`) ou as cópias do DTB dentro da partição `reserved`, o U-Boot monta a tabela proprietária (`Partition Type: AML`) e falha ao tentar carregar os arquivos de boot da partição 1 (FAT32) com **`Unrecognized filesystem type`**.
2. **Possui endereço de fallback para o `env`**: mesmo sem tabela de partições e sem DTB na `reserved`, consegue ler e gravar o `env` em seu offset fixo (`116 MiB`).

### Por que é obrigatório zerar a `reserved` inteira

Testes empíricos realizados em hardware na **HTV H8 (`SC2 / S905X4`, U-Boot `2019.01`)** demonstraram que o U-Boot reconstrói a tabela Amlogic se **qualquer uma** das duas fontes internas de `reserved` estiver presente:

| EPT (`MPT` em `36 MiB`) | Cópias do DTB (`40 MiB+`) | Comportamento no U-Boot da HTV H8 |
| :--- | :--- | :--- |
| Válida | Válidas | **Falha** (`Unrecognized filesystem type` na FAT32) |
| Zerada | Válidas | **Falha** (reconstrói a tabela pelo DTB) |
| Válida | Zeradas | **Falha** (usa a cópia `MPT`) |
| **Zerada** | **Zeradas** | **Inicia normalmente** (faz fallback para a MBR e enxerga a FAT32) |

Zerar os `64 MiB` inteiros da partição `reserved` dentro do arquivo do asset elimina de uma só vez a EPT, todas as cópias do DTB de fábrica e qualquer contêiner de chaves `AMLSECURITY` do dispositivo doador, preservando apenas o **FIP na área `user` (`0–4 MiB`)** e o **`env` limpo (`116–124 MiB`)**.

> [!NOTE]
> **Zerar os DTBs da `reserved` não afeta o DTB do Linux/Armbian:** os DTBs apagados aqui são exclusivamente as árvores proprietárias de fábrica do U-Boot/Android (`40 MiB`), incompatíveis com kernel mainline. O DTB real utilizado pelo kernel Linux do Armbian é o arquivo `.dtb` mainline localizado na partição FAT32 `BOOT` (`/boot/dtb/`, apontado por `fdtfile=` em `/boot/armbianEnv.txt`), que o `boot.scr` carrega direto para a RAM em todo boot — detalhes no [Capítulo 01 §3](01-boot-and-layout.md#dtb-de-fábrica-na-reserved-asset--u-boot-vs-dtb-do-linux-mainline-bootdtb).

### Diferença prática entre Método 3 e Método 1 na HTV H8

Na unidade testada da HTV H8, tanto o Método 1 (`htv_h8_envs_only.conf`) quanto o Método 3 (`htv_h8.conf`) iniciam o Armbian pela eMMC:
- No **Método 1**, a área `user` não recebe FIP e a BootROM cai para `boot0` (`eMMC boot @ 1`).
- No **Método 3**, o FIP validado acompanha o asset na área `user` (`eMMC boot @ 0`). Como os perfis do instalador são específicos por modelo de placa (e os binários DDRFIP de fábrica costumam listar múltiplos chips de RAM usados no modelo), manter o FIP conhecido na área `user` oferece uma camada extra caso revisões/lotes futuros da mesma placa tragam comportamento diferente em `boot0` (vantagem hoje teórica, já que na unidade medida `user` e `boot0` contêm o mesmo binário a partir do setor 1).

> [!WARNING]
> **Não generalize o Método 3 sem testar.** Em U-Boots `2015.01` (como ATV A5), zerar a `reserved` quebra a localização do `env` e os parâmetros de DDR (`Force loop cfg`). Mesmo dentro da família SC2, relatos públicos (como no `HK1 RBOX X4`) indicam placas que deixam de iniciar sem o nó `partitions`. Mantenha sempre os backups do [Capítulo 03](03-preparation-and-backups.md) antes de testar.

---

## Passo a Passo

### Passo 1 — Obter o dump bruto de `132 MiB`

Escolha conforme o ponto em que você está:

#### Caso A — Você já tem o `uboot_placa.img` extraído pelo [Método 2](06-method-2-ampart-dump.md)

Você acabou de testar o Método 2 e a placa falhou com `Unrecognized filesystem type` ao tentar ler a FAT32: **reaproveite o mesmo arquivo `uboot_placa.img`** e pule direto para o **Passo 2** abaixo. *(Ter rodado `tools/clean_asset.sh keys` antes não causa nenhum problema, pois toda a partição `reserved` será zerada a seguir; se quiser preservar o arquivo do Método 2, faça uma cópia com `cp uboot_placa.img uboot_placa_m3.img` e trabalhe na cópia.)*

#### Caso B — Você está começando direto pelo Método 3

Execute os cinco itens abaixo, nesta ordem. É o mesmo procedimento de extração do Método 2, repetido aqui para que este capítulo possa ser seguido de forma independente:

1. **Subir o Armbian pelo pendrive aplicando o Passo 0, sem reiniciar.** Os scripts oficiais são os do repositório <https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian> (use a branch `main`), que você já copiou para a raiz da partição FAT32 do pendrive conforme o [Capítulo 04 — Seção 1](04-step0-uboot-env.md#1-preparar-os-scripts-de-boot-no-pendrive). Com a UART aberta e apenas o pendrive conectado, aplique o `aml_autoscript` pelo botão de recovery ou pelo prompt do U-Boot ([Capítulo 04 — Seção 2](04-step0-uboot-env.md#2-aplicar-o-aml_autoscript-no-dispositivo)) e aguarde o Armbian iniciar. **Não reinicie a placa daqui até o fim da extração.**

2. **Identificar a eMMC** (declare `E` em cada sessão de terminal nova; ele não persiste entre reinicializações):

   ```bash
   lsblk -o NAME,SIZE,TYPE,MOUNTPOINT
   E=/dev/mmcblk1    # confirme com o lsblk acima!
   ```

3. **Simular a compactação da tabela e ler os offsets** (`--dry-run` apenas exibe o resultado, sem gravar nada na eMMC):

   ```bash
   sudo ampart "$E" --mode dclone data::-1:4 --dry-run
   ```

   Anote apenas o `offset` (em `human`) da partição `data` (ex.: `132 MiB`), que será usado no `count=` do `dd` no item 5. Os offsets e tamanhos de `reserved` e `env` serão lidos diretamente do arquivo extraído no Passo 2.1. A leitura coluna por coluna dessa saída está explicada no [Capítulo 06 — Passo 2](06-method-2-ampart-dump.md#passo-2--simular-a-nova-tabela-com-ampart---dry-run-e-ler-os-offsets).

4. **Aplicar a tabela compactada na eMMC** (sem `--dry-run`, grava de fato; o bloco abaixo recusa rodar se `E` estiver vazio ou for o disco do sistema atual):

   ```bash
   E=/dev/mmcblk1    # repita a declaração se abriu um novo terminal

   if [ ! -b "$E" ]; then
       echo "ERRO: defina E com o dispositivo da eMMC (ex.: E=/dev/mmcblk1)."
   elif [ "/dev/$(lsblk -no pkname "$(findmnt -n -o SOURCE /)")" = "$E" ]; then
       echo "ERRO: $E é o disco onde o sistema atual está rodando! Operação abortada."
   else
       sudo ampart "$E" --mode dclone data::-1:4
       sudo ampart "$E"
   fi
   ```

5. **Extrair do byte `0` até o início de `data`** (`132 MiB`, ou o `offset` de `data` anotado no item 3):

   ```bash
   E=/dev/mmcblk1    # repita a declaração se abriu um novo terminal

   sudo dd if="$E" of=uboot_placa.img bs=1M count=132 status=progress
   stat -c %s uboot_placa.img    # esperado para 132 MiB: 138412032 bytes
   ```

A partir daqui, **todas as operações de limpeza são feitas sobre o arquivo `uboot_placa.img`**, nunca sobre `$E`.

### Passo 2 — Confirmar os offsets no arquivo e limpar `reserved`, setor `0` e resíduos do `env`

#### 2.1 Ler os offsets direto do arquivo extraído com o `ampart`

O `ampart` também lê a tabela de um arquivo de imagem (somente leitura, sem alterar nada). Rode-o sobre o `uboot_placa.img` **antes da limpeza** (enquanto a tabela `MPT` ainda está presente — vale tanto para o Caso A quanto para o Caso B) para ter, na própria tela, os números exatos que serão usados nos comandos seguintes:

```bash
ampart uboot_placa.img
```

Exemplo da saída esperada (leitura coluna por coluna no [Capítulo 06 — Passo 2](06-method-2-ampart-dump.md#passo-2--simular-a-nova-tabela-com-ampart---dry-run-e-ler-os-offsets)):

```text
ID| name        |  offset (hex)| human  |   size (hex)| human | masks
 0: bootloader               0   0.00M       400000   4.00M    0
    (GAP)                                   2000000  32.00M
 1: reserved           2400000  36.00M      4000000  64.00M    0
    (GAP)                                    800000   8.00M
 2: cache              6c00000 108.00M            0   0.00B    0
    (GAP)                                    800000   8.00M
 3: env                7400000 116.00M       800000   8.00M    0
    (GAP)                                    800000   8.00M
 4: data               8400000 132.00M    39bc00000  14.43G    4
```

Anote os quatro valores em MiB que alimentam as variáveis do próximo bloco (se a sua tabela mostrar números diferentes, use os da sua tabela):

- **Início de `reserved`** (`RESERVED_MIB`, coluna `offset` → `human`): `36`
- **Tamanho de `reserved`** (`RESERVED_SIZE_MIB`, coluna `size` → `human`): `64`
- **Início de `env`** (`ENV_MIB`, coluna `offset` → `human`): `116`
- **Tamanho de `env`** (`ENV_SIZE_MIB`, coluna `size` → `human`): `8`

#### 2.2 Limpar o arquivo

Execute os três comandos do `tools/clean_asset.sh` **sobre o arquivo `uboot_placa.img`** (o script só aceita arquivos comuns, verifica assinaturas antes de gravar e nunca trunca o dump). Os quatro números anotados no item 2.1 entram nas variáveis do topo:

```bash
IMG="uboot_placa.img"
RESERVED_MIB=36         # início de reserved, em MiB (ampart)
RESERVED_SIZE_MIB=64    # tamanho de reserved, em MiB (ampart)
ENV_MIB=116             # início de env, em MiB (ampart)
ENV_SIZE_MIB=8          # tamanho de env, em MiB (ampart)

# 1. Zerar toda a partição reserved: remove EPT, DTBs de fábrica e chaves da doadora
tools/clean_asset.sh reserved "$IMG" "$RESERVED_MIB" "$RESERVED_SIZE_MIB"

# 2. Zerar tudo após o bloco 0 ativo da partição env
tools/clean_asset.sh env "$IMG" "$ENV_MIB" "$ENV_SIZE_MIB"

# 3. Zerar o setor 0 (bytes 0..511): higiene antes do setor 1 (0x200)
tools/clean_asset.sh sector0 "$IMG"
```

#### Por que cada etapa acima existe:
1. **`clean_asset.sh reserved "$IMG" 36 64`**: confirma antes que o magic `MPT` está realmente em `36 MiB` (ou que os `64 MiB` já estão inteiramente zerados, em reexecuções) e zera toda a região `reserved`, abortando sem mexer no arquivo se o offset estiver errado (por isso **não** se executa `tools/clean_asset.sh keys` no Método 3).
2. **`clean_asset.sh env "$IMG" 116 8`**: na HTV H8 havia um segundo bloco de ambiente antigo do Android em `env + 64 KiB` (inerte para o boot, mas contendo `serial`, `cpu_id` e `ethaddr` da doadora). O script valida primeiro o CRC32 do bloco `0` ativo em `116 MiB` para comprovar seu tamanho exato (`64 KiB` na Amlogic, testando `4..512 KiB`) e zera todo o restante dos `8 MiB` garantindo ausência total de dados únicos — abortando sem tocar no arquivo caso o offset/CRC32 falhem ou haja formato redundante.
3. **`clean_asset.sh sector0 "$IMG"`**: qualquer dump bruto pode trazer resíduo de memória ou MBR antiga no setor `0` (na HTV H8, havia palavras `0xdeadbeefdeadbeef` em `0x000–0x1B1`); como o `fdisk` sobrescreve o setor `0` na instalação, zerar os bytes `0–511` é política padrão de higiene (Regra 4 do contrato) — o script recusa rodar, sem alterar o arquivo, nos casos listados na [tabela de diagnóstico do Capítulo 09](09-verification-and-testing.md#3-diagnóstico-de-problemas-troubleshooting) (arquivo menor que `1 MiB`, `env` no byte `0`, `@AML`/`"@ML "` no setor `0` ou setor `1` todo zerado).

#### Conferência imediata do arquivo limpo

```bash
tools/scan_asset.py --env "$ENV_MIB" --dump-env "$IMG"
```

Confirme que o relatório mostra `sector 0 non-zero : 0 bytes`, `MPT at 36 MiB : no`, `key slots non-zero : 0 bytes`, `0 outside the bootloader area []`, `ethaddr`/`serial`/`usid : none`, `CRC ok`, `after block 0 : 0 non-zero bytes in the rest of the 8 MiB` e as variáveis limpas do `aml_autoscript`.

---

## Comportamento Esperado na UART e Impactos Conhecidos

Ao iniciar pela eMMC sem o pendrive conectado após instalar um perfil do Método 3:

- **Indicadores de sucesso no log da UART**:
  - `RD-0:0;CHK:0` e `eMMC boot @ 0` (FIP carregado da área `user`, `boot_seq:0`).
  - `get_ptbl_rsv()...: magic faild MPT` e `dtb&rsv are not exist, no LPT source` (confirma que nenhuma tabela Amlogic foi montada).
  - `_find_partition_by_name()...: do not find match in table env` seguido imediatamente de `Loading Environment ... OK` (confirma leitura do `env` pelo endereço de fallback).
  - Leitura da partição FAT32 da MBR sem `Unrecognized filesystem type`, execução de `emmc_autoscript` e boot do kernel Linux com `root=UUID=...` da eMMC.
- **Avisos normais e inofensivos nesse modo**: mensagens como `"bcb_cmd" not defined`, `"common_dtb_load" not defined`, ausência de `misc`/`logo`/`odm_ext` na tabela e `keymanage_dts_parse ... not a fdt` são consequência direta e esperada da ausência de DTB/tabela proprietária na `reserved`.
- **Impactos conhecidos no dispositivo de destino**:
  - Como o wipe + asset com `reserved` zerada deixam a área `reserved` limpa no dispositivo instalado, chaves UnifyKey eventualmente gravadas nessa área pelo fabricante deixam de existir (na HTV H8 o MAC Ethernet vem de registrador seguro `sec_reg`, portanto permanece íntegro e único).
  - Como o `aml_autoscript` remove as variáveis `update`, `upgrade_key` e `usb_burning`, o modo de gravação via botão pelo *USB Burning Tool* pode não ser acionado pelo U-Boot — mantenha acesso UART disponível ao testar placas novas.

---

## Valores a Obter e Anotar para o Capítulo 08

Com o arquivo `.img` limpo no Passo 2, levante e anote as **cinco informações** abaixo — o Capítulo 08 mostrará passo a passo como transformá-las no arquivo `.conf`:

1. **Arquivo `.img` limpo**: o arquivo resultante do Passo 2 com `reserved`, setor `0` e excedente do `env` zerados (ex.: `uboot_htv_h8.img`, com `138.412.032 bytes` / `132 MiB` no layout padrão).
2. **Método utilizado**: **Método 3** (dump desde o byte `0` com `reserved` zerada).
3. **Marca/modelo comercial e SoC da placa**: conforme identificado no aparelho e confirmado pelo banner da UART / Linux (ex.: `HTV H8` e `S905X4`).
4. **`ASSET_OFFSET` (em setores de `512` bytes)**: **`0`**, pois o dump começa no primeiro byte da eMMC.
5. **`LINUX_START_SECTOR` (em setores de `512` bytes)**: rode o bloco abaixo apontando para o seu arquivo `.img` para calcular o setor onde a partição 1 (`BOOT`) deve começar (fim do asset em MiB + `4 MiB` de margem, respeitando o piso mínimo de `262144` setores / `128 MiB`):

   ```bash
   ASSET="uboot_placa.img"
   ASSET_OFFSET=0

   SIZE=$(stat -c %s "$ASSET")
   END_SECTOR=$(( ASSET_OFFSET + (SIZE + 511) / 512 ))
   END_MIB=$(( (END_SECTOR + 2047) / 2048 ))
   LINUX_START_SECTOR=$(( (END_MIB + 4) * 2048 ))
   [ "$LINUX_START_SECTOR" -lt 262144 ] && LINUX_START_SECTOR=262144

   echo "ASSET_OFFSET=$ASSET_OFFSET"
   echo "LINUX_START_SECTOR=$LINUX_START_SECTOR"
   ```

   *(Para o dump padrão até `data` em `132 MiB`, o cálculo resulta em `(132 + 4) × 2048` = **`278528`** setores, ou `136 MiB`.)*

| O que anotar agora | Onde você obteve neste capítulo | Exemplo real (HTV H8) |
| :--- | :--- | :--- |
| **1. Arquivo `.img` limpo** | Passos 1 e 2 (`dd` + `tools/clean_asset.sh`) | `uboot_htv_h8.img` (`132 MiB`) |
| **2. Método de extração** | Este capítulo | Método 3 (dump desde o byte `0` sem `reserved`) |
| **3. Modelo e SoC** | Identificação da placa / UART | `HTV H8` / `S905X4` |
| **4. `ASSET_OFFSET`** | Início da cópia no Passo 1 (byte `0`) | `0` |
| **5. `LINUX_START_SECTOR`** | Cálculo acima sobre o tamanho do `.img` | `278528` |

Com essas cinco anotações em mãos, prossiga para o [Capítulo 08 — Criação do Perfil (`.conf`) e Empacotamento do Asset](08-profile-configuration.md).

---

[← Anterior: 06 — Método 2 (Dump com `ampart`)](06-method-2-ampart-dump.md) | [Índice da Wiki](README.md) | [Próximo: 08 — Criação do Perfil (`.conf`) →](08-profile-configuration.md)
