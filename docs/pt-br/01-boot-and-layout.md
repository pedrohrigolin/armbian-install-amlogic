# 01 — Arquitetura de Boot, Layout da eMMC e Contrato do Asset

> **Language / Idioma:** [English](../en/01-boot-and-layout.md) | **[🟢 Português]**

[← Índice da Wiki](README.md) | [Próximo: 02 — Conexão UART / Console Serial →](02-uart-and-serial.md)

---

Em dispositivos de consumo baseados em SoCs Amlogic, parte do processo de inicialização segue especificações públicas do U-Boot e parte depende de customizações fechadas de cada fabricante — verificadas por inspeção de dumps e testes de boot em hardware real. Este capítulo separa explicitamente o que é **documentado** em código aberto do que foi determinado **empiricamente**.

## Resumo Rápido (Visão de 1 Minuto)

- **Cadeia de boot (`user → boot0 → boot1`)**: ao falhar o bootloader na área `user` (`/dev/mmcblkX`), o SoC tenta as partições físicas `boot0` e `boot1`, que o wipe do instalador nunca apaga.
- **Setor `0` vs. Setor `1`**: na MBR (DOS), o `fdisk` zera `0–439` e grava partições em `440–511`; em SoCs `GXL` (`S905X`) e posteriores, o bootloader Amlogic inicia no setor `1` (`byte 512`), permitindo que ambos convivam (a família `GXBB`/`S905` de 1ª geração lê a eMMC a partir do setor `0` e, por isso, possui suporte incerto / não validado).
- **Partições proprietárias e dois DTBs distintos**: `reserved` (`36 MiB`) guarda a tabela Amlogic (`MPT`), cópias do **DTB proprietário de fábrica** (usado apenas pelo U-Boot/Android legado, nunca pelo kernel do Armbian) e chaves exclusivas de fábrica (`AMLSECURITY`) que nunca podem ser clonadas; `env` (`116 MiB`) guarda as variáveis do U-Boot. Já o **DTB do Linux mainline** fica separado, como arquivo `.dtb` na partição FAT32 `BOOT` (`/boot/dtb/`).
- **Ordem da Fase 1 no instalador**: sempre **`wipe` → `wipefs` → injeção do asset → `fdisk`**.
- **Offsets do perfil**: `ASSET_OFFSET` posiciona o início do asset na eMMC; `LINUX_START_SECTOR` posiciona a partição 1 (`BOOT`) com margem segura após o fim do asset.

*Este capítulo funciona como referência de arquitetura — se quiser ir direto para a preparação física da bancada, siga para o [Capítulo 02 — Conexão UART / Console Serial](02-uart-and-serial.md) e volte às seções abaixo quando precisar consultar detalhes de setores ou cabeçalhos.*

## Convenções de Medida

Todos os cálculos do projeto utilizam unidades binárias exatas e setores de 512 bytes:

- `1 setor` = `512 bytes`
- `1 KiB` = `1.024 bytes` (`2 setores`)
- `1 MiB` = `1.048.576 bytes` (`2.048 setores`)
- Conversão direta: **`setores = MiB × 2048`** (ex.: `116 MiB = 237568 setores`; `136 MiB = 278528 setores`).
- Contagem de bytes: sempre baseada em zero (`byte 0` é o primeiro byte), **exceto** na saída textual do utilitário `cmp`, que numera o primeiro byte como `byte 1`.

---

## 1. Cadeia de Boot na eMMC (`user` → `boot0` → `boot1`)

Um chip eMMC expõe ao sistema operacional não apenas a área principal de armazenamento (`/dev/mmcblkX`, chamada **área `user`**), mas também duas partições físicas independentes de boot em hardware: `/dev/mmcblkXboot0` e `/dev/mmcblkXboot1` (tipicamente de `4 MiB` cada).

1. **Ordem de busca da BootROM (BL1)** *(documentado na documentação de boot Amlogic do U-Boot e confirmado em UART)*: ao energizar o SoC, o código imutável gravado no silício (BootROM) procura o pacote de firmware (**FIP** — *Firmware Image Package*, contendo BL2, BL30/31/32 e o U-Boot como BL33) primeiro na **área `user`**. Se a verificação de integridade (`CHK`) falhar, a BootROM tenta automaticamente **`boot0`** e, em seguida, **`boot1`**.
2. **O wipe do instalador só atinge a área `user`**: operações sobre `/dev/mmcblkX` (`blkdiscard`, `dd`, `wipefs`, `fdisk`) não tocam em `boot0` nem em `boot1` (e o instalador as ignora na seleção de discos).
3. **Evidência em log de UART (HTV H8)**:
   - Com FIP válido na área `user`: `RD-0:0;CHK:0`, `eMMC boot @ 0`, `boot_seq:0`.
   - Com os primeiros `4 MiB` da área `user` zerados (ou eMMC inteira zerada): `RD-0:0;CHK:1;RD-1:0;CHK:0`, `eMMC boot @ 1`, `boot_seq:1` — a checagem na área `user` falha (`CHK:1`) e o SoC inicia normalmente pela cópia intacta em `boot0` (idêntica à área `user` do byte `512` em diante na unidade medida).

> [!NOTE]
> O bootloader que sobrevive a um wipe total da área `user` reside nas **partições físicas `boot0`/`boot1` da própria eMMC**, e não em SPI Flash externa.

---

## 2. Setor 0 (MBR) vs. Setor 1 (Bootloader Amlogic)

### 2.1 Onde a BootROM procura o bootloader

De acordo com o código-fonte do U-Boot mainline (`amlimage.c`, no repositório oficial do U-Boot) e as discussões de suporte Amlogic *(documentado)*:

- **Família `GXBB` (`S905` de 1ª geração, sem sufixo `X`/`W`/`L`/`D`/`X2`/`X3`/`X4`)**: a BootROM lê a partir do **setor `0` (`byte 0`)** na eMMC e do setor `1` no cartão SD.
- **Família `GXL` (`S905X`/`W`/`L`/`D`) e posteriores (`GXM`, `G12A`, `G12B`, `SM1`, `SC2`, etc.)**: a BootROM lê a imagem de boot a partir do **setor `1` (`byte 512` / `0x200`)**, tanto na eMMC quanto no SD, deixando o **setor `0` (`bytes 0–511`)** livre para a tabela de partições MBR.

> [!WARNING]
> **Família `GXBB` (`S905` de 1ª geração) — suporte incerto / não validado.** Como o instalador executa o `fdisk` **após** a injeção do asset (`wipe → wipefs → injeção → fdisk`) e o `fdisk` zera os bytes `0–439`, prevê-se pela arquitetura de boot que qualquer dado exigido pelo `GXBB` no início da área `user` seja apagado na etapa de particionamento (portanto, zerar o setor `0` no asset nem sequer agrava o cenário). Sem esses bytes na área `user`, o aparelho pode depender de fallback em `boot0`/`boot1`, falhar ao iniciar pela eMMC ou exigir regravação dos `440` bytes após o `fdisk` (veja a exceção teórica na [seção 4.3 do Capítulo 10](10-bonus-adding-sbcs.md#43-exceção-teórica-prevista--família-gxbb-s905-de-1ª-geração)). Como nenhuma unidade `GXBB` foi testada em hardware real até o momento, todo suporte a essa família permanece incerto.

### 2.2 Anatomia do Setor 0 (DOS/MBR) e ação do `fdisk`

| Faixa de bytes | Tamanho | Conteúdo | O que o `fdisk` (comando `o` + `w`) faz |
| :--- | :--- | :--- | :--- |
| `0–439` (`0x000–0x1B7`) | `440 B` | Área de bootstrap x86 (não usada pela Amlogic) | **Zera integralmente** ao recriar o rótulo DOS (testado com `util-linux 2.39.3`) |
| `440–443` (`0x1B8–0x1BB`) | `4 B` | Identificador de disco (*Disk ID*) | Grava um identificador novo |
| `444–445` (`0x1BC–0x1BD`) | `2 B` | Reservado | Zera |
| `446–509` (`0x1BE–0x1FD`) | `64 B` | Tabela de 4 partições primárias (`4 × 16 B`) | Grava as entradas `p1` (BOOT) e `p2` (ROOT) |
| `510–511` (`0x1FE–0x1FF`) | `2 B` | Assinatura MBR (`55 AA`) | Grava `55 AA` |

Do **byte `512` (setor `1`) em diante**, o `fdisk` não altera absolutamente nada. Por isso, nos SoCs `GXL` e posteriores, qualquer dado encontrado no setor `0` de um dump bruto (lixo de memória ou MBR antiga da placa doadora) **nunca chega ao dispositivo instalado** — zerar os `512` bytes iniciais no asset com `tools/clean_asset.sh sector0` é puramente uma política de higiene e determinismo, não um critério de validade do bootloader.

> [!CAUTION]
> **Nunca use tabela de partições GPT na eMMC com bootloader de fábrica.** O cabeçalho primário da GPT reside obrigatoriamente no **LBA 1 (`setor 1`, bytes `512–1023`)** e a tabela de entradas ocupa os setores seguintes (`LBA 2–33`), sobrescrevendo exatamente o cabeçalho do bootloader Amlogic e impedindo o boot pela área `user`. O particionamento deve ser sempre **MBR (DOS)**.

### 2.3 Formato documentado `@AML` (GXL, G12A, SM1) vs. Caso empírico SC2 (HTV H8)

A inspeção hexadecimal dos assets do projeto mostra dois padrões distintos a partir do `byte 512` (`0x200`):

#### Padrão 1 — Formato Amlogic Boot Image (`@AML`) *(documentado no `amlimage.c` do U-Boot mainline e observado em ATV A5, BTV B9 e BTV E10)*

Nos dumps de A5 (SM1), B9 (GXL) e E10 (G12A), os bytes `0x000–0x1FF` (setor 0) são todos zero, e a imagem começa exatamente em `0x200`:

| Bytes na eMMC | Deslocamento na imagem | Conteúdo | Evidência |
| :--- | :--- | :--- | :--- |
| `0x200–0x20F` (`512–527`) | `+0x00` (`16 B`) | *Nonce* de 16 bytes | **Documentado** (posição/tamanho em `amlimage.c`); função exata não especificada publicamente — preservar intacto |
| `0x210–0x24F` (`528–591`) | `+0x10` (`64 B`) | Cabeçalho de 64 bytes iniciado pelo magic `@AML` (`40 41 4D 4C`), `header_size = 0x40`, versão `1.1` | **Documentado** (`HEADER_MAGIC = 0x4c4d4140`, `HEADER_OFFSET = 0x10`, `HEADER_SIZE = 0x40`) |
| `0x250–0x26F` (`592–623`) | `+0x50` (`32 B`) | Digest SHA-256 de 32 bytes | **Documentado** (`digest_offset = 0x40` relativo ao início do cabeçalho) |
| `0x270–0x11FF` | até `+0x1000` | Preenchimento com zeros | **Documentado** (`PAYLOAD_OFFSET = 0x1000`) |
| `0x1200+` | `+0x1000+` | Payload inicial (BL2) e demais estágios do FIP | **Documentado / Observado** (FIP lido em `0xC200` na B9 e `0x10200` em A5/E10) |

#### Padrão 2 — Formato sem `@AML` em SC2 / S905X4 *(observado e validado empiricamente na HTV H8)*

No dump bruto da HTV H8 (SoC SC2 / S905X4, que segundo o `Kconfig` do U-Boot da Amlogic utiliza uma arquitetura mais recente de *advanced boot loader*):

- **Setor 0 (`0x000–0x1B1`)** *(observado)*: continha palavras de 64 bits com sentinelas `0xdeadbeefdeadbeef` (aparentando estado residual de memória, e não cabeçalho de boot). **Achado empírico**: zerar integralmente os bytes `0–511` mantém o boot pela área `user` (`eMMC boot @ 0`) funcionando sem alterações — prática padronizada na Regra 4 (`tools/clean_asset.sh sector0`).
- **Setor 1 (`0x200+`)** *(observado / empírico)*: não há *nonce* de 16 bytes seguido de `@AML` em `0x210`; em `0x200` aparecem os bytes `40 4D 4C 20` (`"@ML "`) seguidos de blocos de alta entropia. Não há documentação pública para esse cabeçalho, portanto `ASSET_OFFSET=0` na HTV H8 fundamenta-se em **validação empírica de boot real**, não na fórmula de `@AML`.

---

## 3. Layout Proprietário da Amlogic na eMMC (`ampart`)

Nos firmwares Android da Amlogic, o espaço da área `user` é descrito por uma tabela proprietária (**EPT/MPT**), lida pelo U-Boot a partir de duas fontes redundantes dentro da região `reserved`: a estrutura binária iniciada pelo magic `MPT` e o nó `partitions` dentro das cópias do DTB do fabricante.

Após compactar as partições do Android com `ampart --mode dclone data::-1:4`, o mapa observado nas placas testadas é:

| Região | Início (hex / MiB) | Tamanho | Papel e conteúdo interno |
| :--- | :--- | :--- | :--- |
| `bootloader` | `0x0` (`0 MiB`) | `4 MiB` | Cópia do FIP na área `user` (setor 0 = MBR; setor 1+ = bootloader) |
| *(folga / GAP)* | `0x400000` (`4 MiB`) | `32 MiB` | Espaço reservado pelo layout da Amlogic |
| `reserved` | `0x2400000` (`36 MiB`) | `64 MiB` | **`+0` (`36 MiB`)**: tabela EPT (magic `MPT`).<br>**`+16 KiB`**: 1º slot de chaves UnifyKey (assinatura `AMLSECURITY`; na BTV B9 há 2ª cópia em **`+272 KiB`**).<br>**`+4 MiB` (`40 MiB`)**: cópias do DTB de fábrica. |
| *(folga / GAP)* | `0x6400000` (`100 MiB`) | `8 MiB` | Folga antes de `cache` |
| `cache` | `0x6C00000` (`108 MiB`) | `0 MiB` | Reduzida a zero pelo `dclone` |
| *(folga / GAP)* | `0x6C00000` (`108 MiB`) | `8 MiB` | Folga antes de `env` |
| `env` | `0x7400000` (`116 MiB`) | `8 MiB` | Ambiente do U-Boot: os primeiros `64 KiB` guardam o bloco ativo (CRC32 de 4 bytes + strings `chave=valor\0`); após `+64 KiB` pode restar cópia antiga inerte da doadora |
| *(folga / GAP)* | `0x7C00000` (`124 MiB`) | `8 MiB` | Folga antes de `data` |
| `data` | `0x8400000` (`132 MiB`) | Restante | Onde começaria a área de dados do Android (`132 MiB = 138.412.032 bytes`) |

### DTB de fábrica na `reserved` (asset / U-Boot) vs. DTB do Linux mainline (`/boot/dtb/`)

Um ponto essencial para não se confundir durante a extração e os testes é que **existem dois artefatos completamente distintos chamados de "DTB" (*Device Tree Blob*)** convivendo no ecossistema dessas placas — e eles **não são intercambiáveis**:

| Característica | DTB proprietário de fábrica (`reserved` / Asset) | DTB do Linux mainline (`/boot/dtb/` / Armbian) |
| :--- | :--- | :--- |
| **Onde fica armazenado** | Área bruta da eMMC dentro da partição proprietária `reserved` (tipicamente a partir de `reserved + 4 MiB`, ou `40 MiB`), fora de qualquer partição MBR. | Arquivo comum (`.dtb`) dentro do sistema de arquivos **FAT32** da Partição 1 (`BOOT`), em `/boot/dtb/amlogic/meson-*.dtb`, apontado por `fdtfile=` em `/boot/armbianEnv.txt`. |
| **Faz parte do asset do instalador?** | **Apenas no Método 2** (preservado junto com `reserved`). Nos **Métodos 1 e 3** ele é inteiramente apagado/zerado. | **Nunca.** Pertence exclusivamente à imagem do sistema Armbian, nunca ao asset do perfil `.conf`. |
| **Quem lê e para que serve** | Lido pelo **U-Boot de fábrica** para montar o nó `partitions` (fonte secundária da tabela Amlogic) e o nó `unifykey` (`keyman`) — e, no sistema original, entregue ao kernel Android legado da Amlogic (`Linux 3.14` / `4.9` / `5.4`). | Carregado para a RAM pelo script `boot.scr` do Armbian e entregue via `booti` exclusivamente ao **kernel Linux mainline (`6.x`)** para descrever CPU, RAM, rede, USB, armazenamento e vídeo. |
| **Compatibilidade** | Árvore *vendor* proprietária da Amlogic (nós e *bindings* específicos do Android); **incompatível com kernel Linux mainline**. | Árvore oficial *mainline* do kernel Linux; **não contém** o nó proprietário `partitions` esperado pelo U-Boot de fábrica. |

*(Observação adicional: além desses dois, o próprio binário compilado do U-Boot — estágio BL33 dentro do FIP — também pode embutir uma árvore FDT mínima de controle interno para inicializar seus próprios drivers antes de ler a eMMC.)*

> [!IMPORTANT]
> **Três consequências práticas diretas para o seu trabalho na bancada:**
> 1. **O kernel do Armbian nunca recebe o DTB da `reserved`:** ao iniciar o Armbian (por USB, SD ou eMMC), o `boot.scr` lê `fdtfile=` no `armbianEnv.txt`, carrega o arquivo `.dtb` mainline da partição FAT32 para a memória RAM (`$dtb_mem_addr`) e inicia o Linux com ele — ignorando qualquer DTB gravado na área bruta da eMMC.
> 2. **Apagar ou zerar os DTBs da `reserved` (Métodos 1 e 3) não deixa o Linux sem DTB:** remover `reserved` afeta unicamente a tabela proprietária vista pelo U-Boot de fábrica; toda a detecção de periféricos no Armbian continua vindo normalmente de `/boot/dtb/` na partição `BOOT`.
> 3. **Não tente extrair o DTB de `40 MiB` do dump/Android para usar como `fdtfile=` no Armbian:** passar um DTB *vendor* do Android para um kernel mainline impede o Linux de iniciar. No **Método 2**, as cópias do DTB de fábrica permanecem na `reserved` **unicamente** para que o U-Boot `2015.01` consiga montar sua tabela interna e localizar a partição `env`.

### Interação entre a tabela Amlogic, o `env` e a partição FAT32

- **Em U-Boots `2015.01` (ATV A5, BTV B9, BTV E10)**: sem a tabela Amlogic (`reserved` ausente/zerada), o U-Boot **não encontra o `env`** (`Using default environment` e `saveenv` falha com `get partition info failed`). Em compensação, com a tabela reduzida pelo `dclone` (contendo `data` em `132 MiB`), esse U-Boot continua enxergando normalmente a partição 1 (FAT32) da MBR → **usa-se o Método 2**.
- **Em U-Boot `2019.01` (HTV H8)**: ocorre o inverso. Enquanto **qualquer** fonte da tabela Amlogic (EPT `MPT` ou DTB em `reserved`) estiver válida, `fatload mmc 1` consulta a tabela Amlogic em vez da MBR e falha com `Unrecognized filesystem type`. Porém, quando **ambas** estão zeradas (`magic faild MPT`, `no LPT source`), o U-Boot faz fallback para a MBR (enxergando a FAT32) **e** ainda lê/grava o `env` em seu offset fixo de fallback (`116 MiB`) → **usam-se o Método 1 ou o Método 3**.

---

## 4. Contrato do Asset (6 Regras do Projeto)

O instalador principal executa a Fase 1 sempre nesta sequência: **wipe → `wipefs` → injeção do asset → `fdisk`**.

Independentemente do modo de limpeza escolhido pelo usuário no instalador, toda a área anterior à primeira partição (`0` até `OFFSET_START`) é apagada antes de o asset ser gravado:

- **Auto (recomendado)**: usa apagamento rápido via hardware (`blkdiscard -z` ou `blkdiscard`) no disco inteiro quando suportado; caso contrário, apaga o início e o fim com `dd`, mede a velocidade e só limpa o restante se o disco tiver até `24 GiB` e a operação levar até `10 minutos`.
- **Full**: apaga o disco inteiro (via apagamento rápido quando suportado, ou zerando cada byte com `dd`).
- **Partial**: apaga apenas o primeiro `1 GiB` (ou até `OFFSET_START`, se for maior) e os últimos `500 MiB` do disco — os dados antigos no restante do disco não são apagados.

Todo asset publicado no repositório deve obedecer às seis regras abaixo:

| # | Regra | Motivo técnico |
| :--- | :--- | :--- |
| **1** | **Ordem fixa `wipe → injeção → fdisk`**: o asset é gravado como está em `ASSET_OFFSET` (`dd bs=512 seek=ASSET_OFFSET conv=notrunc,nocreat`) antes do particionamento. | Se o `fdisk` rodasse antes de um asset com `ASSET_OFFSET=0`, o setor 0 zerado do asset apagaria a MBR recém-criada. |
| **2** | **Terminar estritamente antes de `LINUX_START_SECTOR`**: `(ASSET_OFFSET × 512) + tamanho_do_asset ≤ LINUX_START_SECTOR × 512`. | `validate_layout()` verifica essa inequação antes do wipe e aborta a instalação em caso de sobreposição com a partição BOOT. |
| **3** | **Exceção do setor 0 (`bytes 0–511`)**: em assets com `ASSET_OFFSET=0`, os bytes `0–439` são zerados e os bytes `440–511` são reescritos pelo `fdisk`. Do byte `512` (setor 1) em diante nada é tocado. | O setor 0 pertence à tabela MBR; o bootloader deve começar a partir do setor 1 (`0x200`). |
| **4** | **Setor `0` zerado (política de higiene)**: em assets com `ASSET_OFFSET=0`, zerar os bytes `0–511` com `tools/clean_asset.sh sector0 asset.img` **antes** de calcular o `ASSET_SHA256` e confirmar `sector 0 non-zero : 0 bytes` no `tools/scan_asset.py`. | Em `GXL` e posteriores, o bootloader começa no setor `1` e o `fdisk` reescreve o setor `0` na instalação; logo, resíduos ali **não** invalidam o asset, mas zerá-los mantém o arquivo determinístico e evita publicar lixo de memória ou MBR antiga da doadora (equivalente manual: `dd if=/dev/zero of=asset.img bs=512 count=1 conv=notrunc` / `head -c 512 asset.img \| tr -d '\000' \| wc -c`). Não se aplica quando `ASSET_OFFSET > 0` (Método 1 `Envs Only` ou SBC com `ASSET_OFFSET=1`); para `GXBB`/`S905`, veja o aviso da Seção 2.1. |
| **5** | **Zero dados exclusivos do dispositivo doador**: sem contêineres UnifyKey (`AMLSECURITY`), sem `ethaddr`/`serial`/`usid` e sem blocos residuais de `env` antigo. | Como o wipe apaga a faixa inicial do disco de destino (incluindo suas chaves), qualquer chave presente no asset seria clonada para todos os dispositivos instalados, gerando colisão de MAC e de identidade. |
| **6** | **Ambiente do U-Boot gerado exclusivamente pelo `aml_autoscript` oficial**: sem digitação manual na UART e sem reboot intermediário antes da extração. | Garante a presença das variáveis de boot padronizadas da branch `main` e a remoção das variáveis legadas do firmware Android (verificado via `tools/scan_asset.py --dump-env` e análise manual na revisão do PR). |

### Convenção obrigatória de nomes

- **Asset completo (Métodos 2 e 3)**: perfil `<placa>.conf`, asset `uboot_<placa>.img` (compactado como `uboot_<placa>.img.gz`) e `BOARD_NAME="<Modelo> (<SoC>)"`.
- **Asset somente de variáveis (Método 1)**: perfil `<placa>_envs_only.conf`, asset `uboot_<placa>_envs_only.img[.gz]` e `BOARD_NAME` terminado obrigatoriamente em **`(Envs Only)`** — ex.: `"HTV H8 (S905X4) (Envs Only)"`.

---

## 5. Cálculo de `ASSET_OFFSET` e `LINUX_START_SECTOR`

Os dois parâmetros do perfil são independentes: `ASSET_OFFSET` posiciona o **início** do asset na eMMC; `LINUX_START_SECTOR` posiciona a **partição 1 (BOOT)** após o **fim** da região gravada pelo asset.

> [!NOTE]
> Esta seção apresenta apenas a regra geral da arquitetura. O passo a passo prático de como levantar os endereços na placa e obter cada valor na extração real é detalhado nos capítulos específicos de cada método ([Capítulo 05 — Método 1](05-method-1-envs-only.md), [Capítulo 06 — Método 2](06-method-2-ampart-dump.md) e [Capítulo 07 — Método 3](07-method-3-zeroed-reserved.md)), e a montagem do arquivo `.conf` é documentada no [Capítulo 08](08-profile-configuration.md).

### 5.1 Cálculo de `ASSET_OFFSET`

- **Métodos 2 e 3 (dump copiado a partir do byte `0` da eMMC)**: `ASSET_OFFSET=0`.
  - Caso um dump de bootloader no formato `@AML` tenha sido extraído pulando setores iniciais (ex.: com `skip=1`), o início da imagem no arquivo é `pos_magic - 16` e o offset em setores na eMMC deve satisfazer:
    `ASSET_OFFSET = (512 - inicio_da_imagem_no_asset) / 512`
    *(Ex.: `@AML` em `0x210` → início em `0x200 = 512` → `ASSET_OFFSET = 0`; `@AML` em `0x010` → início em `0` → `ASSET_OFFSET = 1`.)*
  - Em SoCs sem magic `@AML` documentado (como SC2 na HTV H8), extrai-se sempre desde o byte `0` (`ASSET_OFFSET=0`) e valida-se o boot em hardware real.
- **Método 1 (`Envs Only`)**: `ASSET_OFFSET` é o setor exato da eMMC onde começa o bloco do `env` (ex.: `116 MiB × 2048 = 237568`).

### 5.2 Cálculo de `LINUX_START_SECTOR`

Regra do projeto: arredonda-se o fim da região gravada para cima em MiB, soma-se **`4 MiB` de margem de segurança**, converte-se para setores (`× 2048`) e aplica-se o **piso mínimo de `128 MiB` (`262144` setores)**:

```bash
ASSET="uboot_placa.img"   # arquivo descomprimido
ASSET_OFFSET=0            # em setores de 512 bytes (ex.: 0 ou 237568)

SIZE=$(stat -c %s "$ASSET")
END_SECTOR=$(( ASSET_OFFSET + (SIZE + 511) / 512 ))
END_MIB=$(( (END_SECTOR + 2047) / 2048 ))
LINUX_START_SECTOR=$(( (END_MIB + 4) * 2048 ))
[ "$LINUX_START_SECTOR" -lt 262144 ] && LINUX_START_SECTOR=262144

echo "LINUX_START_SECTOR=$LINUX_START_SECTOR"
```

| Cenário | Conta | `LINUX_START_SECTOR` |
| :--- | :--- | :--- |
| **Método 1 (`htv_h8_envs_only`)** | `ASSET_OFFSET = 237568` (`116 MiB`) + `8 MiB` de asset = fim em `124 MiB`; `124 + 4 = 128 MiB` (`≥ 128 MiB`) | **`262144`** (`128 MiB`) |
| **Métodos 2 e 3 (`atv_a5`, `btv_b9`, `btv_e10`, `htv_h8`)** | `ASSET_OFFSET = 0` + `132 MiB` de asset = fim em `132 MiB`; `132 + 4 = 136 MiB` | **`278528`** (`136 MiB`) |
| **Modo Genérico do instalador (sem perfil)** | Padrão interno `OFFSET_START` do `armbian-install-amlogic.sh` (`132 MiB` de layout típico de fábrica + `4 MiB` de margem) | **`278528`** (`136 MiB`) |

---

[← Índice da Wiki](README.md) | [Próximo: 02 — Conexão UART / Console Serial →](02-uart-and-serial.md)
