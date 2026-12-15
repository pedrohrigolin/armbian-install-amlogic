# 06 — Método 2: Dump até `data` com Limpeza de Chaves (`ampart`)

> **Language / Idioma:** [English](../en/06-method-2-ampart-dump.md) | **[🟢 Português]**

[← Anterior: 05 — Método 1 (`Envs Only`)](05-method-1-envs-only.md) | [Índice da Wiki](README.md) | [Próximo: 07 — Método 3 (`reserved` Zerada) →](07-method-3-zeroed-reserved.md)

---

## Visão Geral

O **Método 2** reorganiza a tabela de partições proprietária da Amlogic com o `ampart` para eliminar as partições do sistema Android (`system`, `vendor`, `product`, `odm`, etc.) e posicionar o início de `data` logo após `env` (`132 MiB`). Em seguida, extrai um recorte contínuo do byte `0` até o início de `data` e remove os contêineres de chaves exclusivas (`AMLSECURITY`) do dispositivo doador.

- **Por que é necessário**: em gerações do U-Boot `2015.01` da Amlogic, sem uma tabela de partições válida na região `reserved`, o bootloader não sabe onde fica a partição `env` (`Using default environment` e falha no `saveenv`) ou perde parâmetros exigidos na inicialização. Com a tabela compactada pelo `dclone`, o U-Boot localiza normalmente o `env` em `116 MiB` e ainda enxerga a partição 1 (FAT32) da MBR criada pelo instalador.
- **Dispositivos validados com este método**: **ATV A5 (`SM1 / S905X3`)**, **BTV B9 (`GXL / S905X`)** e **BTV E10 (`G12A / S905X2`)**.

---

## Passo a Passo

Certifique-se de ter realizado todos os backups obrigatórios da seção 3 do [Capítulo 03](03-preparation-and-backups.md) e de ter o `ampart` instalado no sistema do pendrive.

### Passo 1 — Aplicar o Passo 0 (`aml_autoscript`) sem reiniciar

Execute o [Capítulo 04 — Passo 0](04-step0-uboot-env.md): aplique o `aml_autoscript` dos scripts oficiais (repositório <https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian>, branch `main`, já copiados para o pendrive) por botão de recovery ou UART e aguarde o Armbian iniciar direto pelo pendrive **sem reiniciar a placa**, mantendo o `env` recém-gravado limpo.

### Passo 2 — Simular a nova tabela com `ampart --dry-run` e ler os offsets

*(Referência oficial dos modos e sintaxe do `ampart`: <https://github.com/7Ji/ampart/tree/master/doc> e artigos complementares no blog do autor em <https://7ji.github.io/>.)*

Com o Armbian rodando pelo pendrive, ensaie a compactação das partições passando obrigatoriamente `--dry-run` (que apenas calcula e exibe o layout resultante, sem tocar na eMMC):

```bash
E=/dev/mmcblk1    # confirme com lsblk!
sudo ampart "$E" --mode dclone data::-1:4 --dry-run
```

> [!WARNING]
> Sem a flag `--dry-run`, o `ampart --mode dclone` **grava imediatamente** na eMMC (atualizando a EPT e as cópias do DTB). Sempre confira a simulação primeiro.

Nas placas testadas, o relatório do `ampart` apresenta a estrutura abaixo:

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

#### Como interpretar cada coluna e extrair os números das próximas etapas:

| Coluna / Valor | Significado prático |
| :--- | :--- |
| `offset (hex)` / `human` | Posição exata de início da partição na eMMC (dividir o valor hex por `0x100000` converte bytes para MiB: `0x2400000 = 36 MiB`, `0x7400000 = 116 MiB`, `0x8400000 = 132 MiB`). |
| `size (hex)` / `human` | Tamanho da partição (`0x4000000 = 64 MiB` para `reserved`; `0x800000 = 8 MiB` para `env`; `0` para `cache`). |
| `(GAP)` | Folgas internas exigidas pelo particionador da Amlogic (`32 MiB` após `bootloader` e `8 MiB` entre as demais partições). Já estão embutidas nos `offset`s seguintes; não some manualmente. |
| **Início de `reserved` (`36`)** | Argumento `<reserved_MiB>` que será passado ao `tools/clean_asset.sh keys`. |
| **Início e tamanho de `env` (`116` e `8`)** | Argumentos para auditoria/limpeza do `env` (`116 × 2048 = 237568` setores). |
| **Início de `data` (`132`)** | Quantidade de MiB (`count=132`) a extrair com `dd` desde o byte `0` — captura `bootloader`, `reserved`, `env` e todas as folgas intermediárias, parando exatamente antes da área de dados. |

*(Se na sua placa o `ampart` reportar `reserved`, `env` ou `data` em offsets diferentes de `36`, `116` e `132`, substitua todos os comandos abaixo pelos números reais da sua tabela.)*

> [!NOTE]
> **O DTB dentro de `reserved` não é o DTB do Linux mainline:** as cópias de DTB atualizadas pelo `ampart` dentro de `reserved` (`40 MiB`) são árvores proprietárias de fábrica (*vendor*), mantidas no asset do Método 2 **unicamente** para que o U-Boot `2015.01` monte sua tabela interna (`partitions`) e localize a partição `env`. Na hora de iniciar o Armbian, o `boot.scr` ignora completamente esse DTB da `reserved` e carrega para a RAM o arquivo `.dtb` mainline da partição FAT32 `BOOT` (`fdtfile=` em `/boot/armbianEnv.txt`) — nunca tente extrair o DTB de `reserved` para usar no `armbianEnv.txt`. Veja o comparativo completo no [Capítulo 01 §3](01-boot-and-layout.md#dtb-de-fábrica-na-reserved-asset--u-boot-vs-dtb-do-linux-mainline-bootdtb).

### Passo 3 — Aplicar a tabela na eMMC

Remova `--dry-run` para gravar a nova tabela e liste o estado final para confirmar:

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

### Passo 4 — Extrair do byte `0` até o início de `data`

Extraia exatamente os primeiros `132 MiB` (ou o `offset` de `data` mostrado no Passo 2):

```bash
E=/dev/mmcblk1    # repita a declaração se abriu um novo terminal

sudo dd if="$E" of=uboot_placa.img bs=1M count=132 status=progress
stat -c %s uboot_placa.img    # esperado para 132 MiB: 138412032 bytes
```

A partir daqui, **todas as operações de limpeza são feitas sobre o arquivo `uboot_placa.img`**, nunca sobre `$E`.

### Passo 5 — Confirmar os offsets no arquivo extraído com o `ampart`

O `ampart` também lê a tabela de partições diretamente do arquivo de imagem (somente leitura, sem alterar nada), permitindo confirmar os números exatos antes de executar a limpeza:

```bash
ampart uboot_placa.img
```

Confirme os três valores em MiB que alimentam os comandos do Passo 6 (se a sua tabela mostrar valores diferentes, use os números reais da sua tabela):

- **Início de `reserved`** (coluna `offset` → `human`): `36` (usado no `clean_asset.sh keys`)
- **Início de `env`** (coluna `offset` → `human`): `116` (usado no `clean_asset.sh env` e no `scan_asset.py --env`)
- **Tamanho de `env`** (coluna `size` → `human`): `8` (usado no `clean_asset.sh env`)

### Passo 6 — Remover chaves UnifyKey (`AMLSECURITY`) e resíduos da doadora

Dentro da partição `reserved`, logo após os primeiros `16 KiB` ocupados pela tabela EPT (`MPT`), o firmware armazena contêineres UnifyKey assinados com `AMLSECURITY` contendo dados exclusivos de fábrica do aparelho doador (`mac`, `usid`, `mac_wifi`, `mac_bt`, chaves Widevine/HDCP). Algumas placas possuem uma cópia em `+16 KiB` (ATV A5, BTV E10) e outras possuem **duas cópias** em `+16 KiB` e `+272 KiB` (BTV B9).

Execute o limpador passando o offset inicial da `reserved` em MiB (`36`):

```bash
tools/clean_asset.sh keys uboot_placa.img 36
```

O script executa três garantias automáticas:
1. Confere se os 3 primeiros bytes em `36 MiB` são `MPT` (se não forem, aborta sem modificar o arquivo).
2. Preserva intactos os primeiros `16 KiB` (`MPT`), localiza toda assinatura `AMLSECURITY` no primeiro `1 MiB` de `reserved` e zera `256 KiB` (`262.144 bytes`) a partir de cada contêiner encontrado.
3. Re-varre a região após o `sync` e falha com código de erro caso reste qualquer assinatura.

Por higiene adicional, limpe eventuais cópias antigas do ambiente Android após o bloco `0` ativo da partição `env` (`116 MiB`, tamanho `8 MiB`) e zere os bytes `0..511` (setor `0`) do arquivo:

```bash
tools/clean_asset.sh env uboot_placa.img 116 8
tools/clean_asset.sh sector0 uboot_placa.img
```

*(O modo `env` verifica primeiro o CRC32 do bloco ativo em `116 MiB` para detectar seu tamanho exato — tipicamente `64 KiB` na Amlogic — e só então zera o restante dos `8 MiB`; se o offset ou CRC32 forem inválidos, ou se detectar formato de `env` redundante, ele aborta sem alterar o arquivo. O modo `sector0` remove eventual MBR antiga ou resíduo de memória antes do setor `1`, já que o `fdisk` sobrescreve o setor `0` na instalação — e recusa rodar, sem alterar o arquivo, se ele não parecer um dump completo `ASSET_OFFSET=0`: arquivo menor que `1 MiB`, `env` válido no byte `0` (Método 1), assinatura `@AML` em `0x10` ou `"@ML "` em `0x00` (bootloader já no setor `0`) ou setor `1` todo zerado.)*

#### Conferência imediata antes de sair desta sessão

Enquanto a placa ainda está no boot limpo sem reboot intermediário, confira o arquivo extraído com `scan_asset.py`:

```bash
tools/scan_asset.py --env 116 --dump-env uboot_placa.img
```

Confirme que o relatório mostra `sector 0 non-zero : 0 bytes`, `key slots non-zero : 0 bytes`, `0 outside the bootloader area []`, `ethaddr`/`serial`/`usid : none`, `CRC ok`, `after block 0 : 0 non-zero bytes in the rest of the 8 MiB` e as variáveis limpas do `aml_autoscript`.

---

## Valores a Obter e Anotar para o Capítulo 08

Com a extração e as três etapas de limpeza (`clean_asset.sh keys`, `clean_asset.sh env` e `clean_asset.sh sector0`) concluídas, levante e anote as **cinco informações** abaixo — o Capítulo 08 mostrará passo a passo como transformá-las no arquivo `.conf`:

1. **Arquivo `.img` extraído e limpo**: o arquivo gerado no Passo 4 e limpo no Passo 6 (ex.: `uboot_atv_a5.img`, com `138.412.032 bytes` / `132 MiB` no layout padrão).
2. **Método utilizado**: **Método 2** (dump completo desde o byte `0` preservando a tabela em `reserved`).
3. **Marca/modelo comercial e SoC da placa**: conforme identificado no aparelho e confirmado pelo banner da UART / Linux (ex.: `ATV A5` e `S905X3`).
4. **`ASSET_OFFSET` (em setores de `512` bytes)**: **`0`**, pois o `dd` no Passo 4 copiou desde o primeiro byte da eMMC.
5. **`LINUX_START_SECTOR` (em setores de `512` bytes)**: rode o bloco abaixo apontando para o seu arquivo `.img` para obter o setor exato onde a partição 1 (`BOOT`) deve começar (fim do asset em MiB + `4 MiB` de margem, respeitando o piso mínimo de `262144` setores / `128 MiB`):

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

| O que anotar agora | Onde você obteve neste capítulo | Exemplo real (ATV A5) |
| :--- | :--- | :--- |
| **1. Arquivo `.img` limpo** | Passos 4 a 6 (`dd` + `tools/clean_asset.sh`) | `uboot_atv_a5.img` (`132 MiB`) |
| **2. Método de extração** | Este capítulo | Método 2 (dump desde o byte `0`) |
| **3. Modelo e SoC** | Identificação da placa / UART | `ATV A5` / `S905X3` |
| **4. `ASSET_OFFSET`** | Início da cópia no Passo 4 (byte `0`) | `0` |
| **5. `LINUX_START_SECTOR`** | Cálculo acima sobre o tamanho do `.img` | `278528` |

Com essas cinco anotações em mãos, prossiga para o [Capítulo 08 — Criação do Perfil (`.conf`) e Empacotamento do Asset](08-profile-configuration.md) para montar um perfil de teste em bancada e validar a instalação real na eMMC ([Capítulo 09](09-verification-and-testing.md)):

- Se a placa iniciar normalmente pela eMMC (`eMMC boot @ 0` e leitura do `emmc_autoscript`), o Método 2 está aprovado — basta fechar o perfil definitivo no Capítulo 08!
- Se durante o boot pela eMMC o U-Boot falhar ao ler a partição FAT32 com **`Unrecognized filesystem type`** (e `part list mmc 1` mostrar `Partition Type: AML`), a tabela Amlogic preservada em `reserved` está ocultando a MBR nessa versão de U-Boot — retorne ao [Capítulo 07 — Método 3 (`reserved` Zerada)](07-method-3-zeroed-reserved.md) reaproveitando o mesmo dump extraído.

---

[← Anterior: 05 — Método 1 (`Envs Only`)](05-method-1-envs-only.md) | [Índice da Wiki](README.md) | [Próximo: 07 — Método 3 (`reserved` Zerada) →](07-method-3-zeroed-reserved.md)
