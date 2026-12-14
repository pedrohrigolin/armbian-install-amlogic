# 10 (Bônus) — Adicionando SBCs Amlogic em Imagens de Partição Dupla (Guia Teórico)

> **Language / Idioma:** [English](../en/10-bonus-adding-sbcs.md) | **[🟢 Português]**

[← Anterior: 09 — Auditoria, Validação e Diagnóstico](09-verification-and-testing.md) | [Índice da Wiki](README.md)

---

> [!WARNING]
> **Procedimento teórico — ainda não testado em nenhuma SBC física.**
>
> 1. **Base teórica por análise de código**: todo este guia (incluindo o fluxo para `GXL` e posteriores e a exceção prevista para `GXBB`) foi deduzido diretamente da leitura do `armbian-install` oficial, dos scripts `/usr/lib/u-boot/platform_install.sh` dos pacotes `linux-u-boot-*` do Armbian, da inspeção hexadecimal de `u-boot.bin` e do comportamento do `armbian-install-amlogic.sh`. Use por sua conta e risco, preferencialmente acompanhando o primeiro boot via UART ([Capítulo 02](02-uart-and-serial.md)).
> 2. **Exclusivo para uso local (PRs de SBCs não são aceitos)**: o foco do projeto são dispositivos comerciais Amlogic originalmente embarcados com Android. Por não dispor de SBCs dedicadas para validar hardware e padronizar critérios de revisão, o repositório **não aceita pull requests adicionando perfis de SBCs**.

---

## 1. Visão Geral e Pré-requisitos

Imagens oficiais padrão do Armbian usam partição única (`ext4`) e já funcionam normalmente com o `armbian-install` oficial. O problema aparece quando você usa uma **imagem customizada com tabela de partição dupla** (`p1` FAT32 `BOOT` + `p2` `ext4` `ROOTFS`): o `armbian-install` oficial recria o disco com uma única partição `ext4` (descartando a partição `BOOT` separada e gravando um `/etc/fstab` sem `/boot` em `vfat`). O `armbian-install-amlogic` cria as duas partições nativamente, copia cada uma de forma independente e atualiza o `/etc/fstab` e o `rootdev=UUID=...` em `armbianEnv.txt`.

Na maioria das SBCs sem SPI NOR Flash configurada para boot (como a **Banana Pi M2 Pro**), o wipe da Fase 1 apaga o início da eMMC — logo, usar o modo `Generic` deixaria o disco sem bootloader. Por isso é necessário gerar um `.conf` local com o U-Boot mainline da própria imagem.

### Pré-requisitos antes de começar

1. **SoC Amlogic `GXL` (`S905X`) ou mais recente** (`S905X`, `S912`, `S905X2`/`S905Y2`, `S905X3`, `S922X`/`A311D` — veja na [seção 4.3](#43-exceção-teórica-prevista--família-gxbb-s905-de-1ª-geração) por que o `GXBB` / `S905` de 1ª geração exige uma etapa extra após o instalador).
2. **Mídia de origem já em partição dupla (`p1` FAT32 + `p2` `ext4`) com `boot.scr` + `armbianEnv.txt` na FAT32**: o `armbian-install-amlogic` monta `p1` e `p2` do sistema em execução e atualiza `rootdev=UUID=...` exclusivamente em `armbianEnv.txt` (imagens que dependam apenas de `extlinux.conf` ou `boot.ini` sem `armbianEnv.txt` não têm o UUID trocado automaticamente).
3. **SPI NOR Flash livre ou desativada**: se a SBC tiver um chip SPI com outro bootloader (como Petitboot), verifique a chave física de boot ou o estado da SPI para que a eMMC não seja ignorada.

---

## 2. Passo a Passo

Em SBCs com U-Boot mainline do Armbian **não** existem tabela `reserved`, chaves `AMLSECURITY`, `ampart` nem `aml_autoscript` (os Capítulos 03 a 07 não se aplicam): o binário limpo do bootloader já vem pronto dentro da própria imagem.

### Passo 1 — Inspecionar o `/usr/lib/u-boot/platform_install.sh` da imagem

Com o sistema da SBC rodando pela mídia externa (ou com a partição `ext4` da imagem montada no seu PC Linux), leia o script de instalação do U-Boot:

```bash
cat /usr/lib/u-boot/platform_install.sh
```

Nas imagens `meson64` analisadas (`S905X`, `S905X2`/`S905Y2`, `S905X3`), a saída segue exatamente este formato:

```bash
DIR=/usr/lib/linux-u-boot-current-<placa>
write_uboot_platform ()
{
    dd if=$1/u-boot.bin of=$2 bs=1 count=442 conv=fsync 2>&1;
    dd if=$1/u-boot.bin of=$2 bs=512 skip=1 seek=1 conv=fsync 2>&1
}
```

Anote dois dados dessa leitura:
- De `DIR=`: o diretório onde fica o arquivo **`u-boot.bin`** (use sempre o binário apontado dentro de `write_uboot_platform`, nunca `u-boot-dtb.img`).
- Da segunda linha (`dd ... bs=512 skip=1 seek=1`): **`skip=1`** indica quantos setores iniciais (`512` bytes) pular ao recortar o arquivo; **`seek=1`** indica em qual setor da eMMC esse recorte deve ser gravado — esse será o seu **`ASSET_OFFSET`**. *(Se a sua SBC específica usar outro nome de binário ou outro `skip`/`seek` em setores de `512` bytes, use exatamente os números exibidos no `platform_install.sh` dela.)*

### Passo 2 — Extrair o asset a partir do `u-boot.bin`

Carregue o diretório `DIR` e recorte o binário exatamente a partir do setor indicado pelo `skip` do Passo 1:

```bash
# Se estiver rodando na própria SBC:
source /usr/lib/u-boot/platform_install.sh
# (Se estiver com a partição ext4 montada no PC, defina DIR="/caminho/montado/usr/lib/linux-u-boot-...")

# 1. Extrai do setor 1 (byte 512) até o final do u-boot.bin
dd if="$DIR/u-boot.bin" of=uboot_minha_sbc.img bs=512 skip=1

# 2. Confere o tamanho em bytes e verifica o cabeçalho @AML logo no offset +0x0010
stat -c %s uboot_minha_sbc.img
hexdump -C -n 64 uboot_minha_sbc.img
```

Como o setor `0` (`512` bytes iniciais) foi pulado com `skip=1`, o cabeçalho `@AML` (`40 41 4d 4c`, que originalmente ficava em `0x210`) passa a aparecer cravado em `0x00000010` logo após os `16` bytes iniciais do *nonce*:

```text
00000000  17 de e0 7e 88 15 7d f2  10 8e e5 61 07 07 68 ef  |...~..}....a..h.|
00000010  40 41 4d 4c f0 ff 00 00  40 00 01 01 00 00 00 00  |@AML....@.......|
```

### Passo 3 — Obter `ASSET_OFFSET` e calcular `LINUX_START_SECTOR`

1. **`ASSET_OFFSET`**:
   É o valor do `seek=` (em setores de `512` bytes) que aparece no `platform_install.sh`. Para `bs=512 skip=1 seek=1`, **`ASSET_OFFSET=1`**: quando o instalador rodar `dd if="$ASSET_FILE" of="$TARGET_DISK" bs=512 seek=1 conv=notrunc,nocreat`, ele reproduzirá exatamente a gravação a partir do setor `1` (`0x200`) sem tocar no setor `0` da MBR.

   *(Equivalência com a [seção 5.1 do Capítulo 01](01-boot-and-layout.md#51-cálculo-de-asset_offset): com o recorte `skip=1`, o magic `@AML` fica em `0x010`, logo o início da imagem no arquivo é `0x010 - 0x010 = 0`, e `(512 - 0) / 512 = 1` → `ASSET_OFFSET=1`.)*

2. **`LINUX_START_SECTOR`**:
   Aplica-se exatamente a mesma regra de margem do projeto ([seção 5.2 do Capítulo 01](01-boot-and-layout.md#52-cálculo-de-linux_start_sector)): arredonda-se o fim do asset para cima em MiB, soma-se **`4 MiB` de margem de segurança** e converte-se para setores (`× 2048`). A única diferença é o piso mínimo: nos aparelhos Android o piso é `262144` (`128 MiB`) para acomodar `reserved`/`env` de fábrica, enquanto em SBCs mainline essa área não existe e o `armbian-install` oficial utiliza `FIRSTSECTOR=32768` (**`16 MiB`**). Como `validate_layout()` aceita qualquer setor `>= 2048` após o fim do asset, usamos o piso de **`32768`**:

   ```bash
   ASSET="uboot_minha_sbc.img"
   ASSET_OFFSET=1            # valor do seek= (em setores de 512 B) visto no Passo 1

   SIZE=$(stat -c %s "$ASSET")
   END_SECTOR=$(( ASSET_OFFSET + (SIZE + 511) / 512 ))
   END_MIB=$(( (END_SECTOR + 2047) / 2048 ))
   LINUX_START_SECTOR=$(( (END_MIB + 4) * 2048 ))
   [ "$LINUX_START_SECTOR" -lt 32768 ] && LINUX_START_SECTOR=32768

   echo "ASSET_OFFSET=$ASSET_OFFSET"
   echo "LINUX_START_SECTOR=$LINUX_START_SECTOR"
   ```

   *(Para um `u-boot.bin` mainline típico de `~1` a `2 MiB`: `END_MIB = 2` → `(2 + 4) × 2048 = 12288` → entra o piso de `16 MiB` → **`LINUX_START_SECTOR=32768`**. Caso alguma placa traga um bootloader maior que `12 MiB`, o script eleva o setor automaticamente evitando qualquer sobreposição com a partição `BOOT`.)*

---

## 3. Valores a Obter e Anotar para o Capítulo 08

Com o arquivo extraído no Passo 2 e os dois offsets obtidos no Passo 3, anote estas **cinco informações** exatamente no mesmo formato dos métodos anteriores:

| O que anotar agora | Onde você obteve neste capítulo | Exemplo ilustrativo (Banana Pi M2 Pro) |
| :--- | :--- | :--- |
| **1. Arquivo `.img` extraído** | Passo 2 (`dd bs=512 skip=1`) | `uboot_bananapi_m2_pro.img` (`~1–2 MiB`) |
| **2. Método / Tipo de perfil** | Perfil local de SBC (identificador sem sufixo `_envs_only`) | Uso local (`bananapi_m2_pro`) |
| **3. Modelo e SoC** | Identificação da SBC | `Banana Pi M2 Pro` / `S905X3` |
| **4. `ASSET_OFFSET`** | Passo 1 e Passo 3 (`seek=` em setores de `512 B`) | `1` |
| **5. `LINUX_START_SECTOR`** | Passo 3 (cálculo com piso `32768`) | `32768` |

Com essas cinco anotações em mãos, siga exatamente o roteiro do [Capítulo 08 — Criação do Perfil (`.conf`) e Empacotamento do Asset](08-profile-configuration.md): lá você montará o arquivo `.conf` linha por linha (podendo usar `ASSET_SHA256=""` no primeiro teste de bancada e depois fechar o `.img.gz` com o hash definitivo) e o injetará na mídia com `install-to-device.sh`, `install-to-system.sh` ou `install-to-image.sh`.

---

## 4. Entendendo a Lógica Técnica por Trás

### 4.1 Por que `u-boot.bin` e não `u-boot-dtb.img`?

Dentro de `$DIR` costumam existir outros binários de build do U-Boot:
- **`u-boot-dtb.img`** começa com os bytes `27 05 19 56` (cabeçalho legado `mkimage`): é apenas o estágio BL33 desencriptado e **não** inicia pela BootROM Amlogic.
- **`u-boot.bin`** já é o pacote FIP completo empacotado no formato `u-boot.bin.sd.bin`, pronto para a BootROM, contendo um bloco inicial de `512` bytes (`0x000–0x1FF`, para o setor `0`) seguido pela imagem `@AML` iniciando exatamente no byte `512` (`0x200` / setor `1`).

### 4.2 Por que o primeiro `dd` (`count=442`) do Armbian não faz falta de `GXL` em diante?

O `armbian-install` oficial cria as partições primeiro (`parted`) e grava o bootloader por último (`write_uboot_platform`). Como a tabela de partições já existe naquele ponto, ele grava `0..441` (`bs=1 count=442`), pula os bytes da tabela MBR (`442..511`) e grava o restante a partir do setor `1` (`skip=1 seek=1`).

No `armbian-install-amlogic`, a ordem da Fase 1 é **`wipe → wipefs → injeção do asset → fdisk` (`o`)**. Conforme documentado na [seção 2.2 do Capítulo 01](01-boot-and-layout.md#22-anatomia-do-setor-0-dosmbr-e-ação-do-fdisk), o comando `o` do `fdisk` zera os bytes `0..439` e grava o identificador de disco e a tabela MBR em `440..511`, **preservando intacto tudo do setor `1` (`byte 512`) em diante**. Como nas gerações `GXL` (`S905X`) e posteriores (`GXM`, `AXG`, `G12A`, `G12B`, `SM1`) a BootROM lê a eMMC sempre a partir do **setor `1` (`byte 512`)**, os primeiros `442` bytes do setor `0` são ignorados e apenas o trecho a partir de `skip=1` é necessário.

### 4.3 Exceção teórica prevista — Família `GXBB` (`S905` de 1ª geração)

Conforme a [seção 2.1 do Capítulo 01](01-boot-and-layout.md#21-onde-a-bootrom-procura-o-bootloader), a família **`GXBB` (`S905` de 1ª geração, como a Odroid C2)** é a única exceção documentada: enquanto lê o cartão SD do setor `1`, a BootROM lê a **eMMC** a partir do **setor `0` (`bytes 0..441`)**. Como o `fdisk` roda depois da injeção do asset e zera os bytes `0..439`, prevê-se que uma SBC `GXBB` exigirá regravar manualmente os primeiros `440` bytes de `u-boot.bin` na eMMC após o término do instalador (e antes de reiniciar):

```bash
# Previsão teórica exclusiva para GXBB (S905 de 1ª geração), após o término do instalador:
sudo dd if="$DIR/u-boot.bin" of=/dev/mmcblkX bs=1 count=440 conv=fsync
```

---

[← Anterior: 09 — Auditoria, Validação e Diagnóstico](09-verification-and-testing.md) | [Índice da Wiki](README.md)
