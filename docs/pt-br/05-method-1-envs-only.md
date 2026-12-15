# 05 — Método 1: Somente Variáveis do U-Boot (`Envs Only`)

> **Language / Idioma:** [English](../en/05-method-1-envs-only.md) | **[🟢 Português]**

[← Anterior: 04 — Passo 0 (`aml_autoscript`)](04-step0-uboot-env.md) | [Índice da Wiki](README.md) | [Próximo: 06 — Método 2 (Dump com `ampart`) →](06-method-2-ampart-dump.md)

---

## Visão Geral

O **Método 1** produz um asset enxuto de **`8 MiB`** contendo exclusivamente a região do ambiente (`env`) do U-Boot.

- **Como funciona**: após zerar toda a área `user` da eMMC (`/dev/mmcblkX`), o SoC passa a iniciar pelo bootloader de fábrica preservado nas partições físicas de hardware `boot0`/`boot1` (`eMMC boot @ 1`). Ao aplicar o `aml_autoscript`, o `saveenv` grava apenas o bloco do `env` sobre um disco inteiramente preenchido com zeros — permitindo mapear com `tools/find_nonzero.py` exatamente em qual setor deixou de ser zero e em qual setor voltou a ser zero, sem adivinhar endereços nem procurar nomes de variáveis no escuro.
- **Requisitos da placa**: o U-Boot presente em `boot0`/`boot1` precisa (1) subir normalmente sem FIP nem DTB de fábrica na área `user` e (2) gravar e reler o `env` em um endereço fixo de fallback quando não há tabela de partições Amlogic.
- **Dispositivos validados até o momento**: **HTV H8 (`SC2 / S905X4`, perfil `htv_h8_envs_only.conf`)**. Placas com U-Boot `2015.01` (como ATV A5, BTV B9 e BTV E10) falham na persistência sem tabela de partições e devem usar o [Método 2](06-method-2-ampart-dump.md).

> [!NOTE]
> **Não confunda o DTB de fábrica da `user`/`reserved` com o DTB do Linux mainline:** quando dizemos acima que a área `user` fica sem DTB, trata-se apenas do DTB proprietário da Amlogic que ficava gravado em `reserved` (`40 MiB`) para uso do U-Boot/Android original. O DTB utilizado pelo kernel Linux do Armbian é um arquivo `.dtb` independente guardado na partição FAT32 `BOOT` (`/boot/dtb/`, configurado via `fdtfile=` em `armbianEnv.txt`) e continua sendo carregado normalmente na RAM pelo `boot.scr` — veja o comparativo completo no [Capítulo 01 §3](01-boot-and-layout.md#dtb-de-fábrica-na-reserved-asset--u-boot-vs-dtb-do-linux-mainline-bootdtb).

---

## Passo a Passo

Certifique-se de já ter concluído todos os backups da seção 3 do [Capítulo 03](03-preparation-and-backups.md) e confirmado a variável `E` (ex.: `E=/dev/mmcblk1`).

### Passo 1 — Zerar integralmente a área `user` da eMMC

Com o Armbian rodando pelo pendrive, preencha toda a área `user` com zeros:

```bash
E=/dev/mmcblk1    # confirme com lsblk antes de executar!

if [ ! -b "$E" ]; then
    echo "ERRO: defina E com o dispositivo da eMMC (ex.: E=/dev/mmcblk1)."
elif [ "/dev/$(lsblk -no pkname "$(findmnt -n -o SOURCE /)")" = "$E" ]; then
    echo "ERRO: $E é o disco onde o sistema atual está rodando! Operação abortada."
else
    sudo dd if=/dev/zero of="$E" bs=4M status=progress conv=fsync,nocreat
fi
```

As partições de hardware `${E}boot0` e `${E}boot1` permanecem intactas. A partir deste instante, **todos os bytes da área `user` valem `0x00`**.

> [!TIP]
> **Alternativa rápida (`blkdiscard -z`)**: em placas cujo chip eMMC e kernel suportem `BLKZEROOUT`, `sudo blkdiscard -z "$E"` pode zerar a área `user` em segundos garantindo leitura `0x00`. **Nunca use `blkdiscard` sem `-z` neste método**: em chips eMMC com `ERASED_MEM_CONT=1`, blocos descartados retornam `0xFF` em vez de `0x00`, fazendo o `tools/find_nonzero.py` marcar todos os setores como não-zero. Na dúvida, mantenha o `dd` acima.

### Passo 2 — Aplicar o Passo 0 (`aml_autoscript`) sem reiniciar

Desligue completamente o dispositivo (`sudo poweroff` e retire da tomada). Em seguida, ligue-o novamente com a UART aberta e **apenas o pendrive do Armbian** conectado:

1. A BootROM falhará na checagem da área `user` zerada (`CHK:1`) e carregará o U-Boot a partir de `boot0` (`eMMC boot @ 1`).
2. Com a área `user` vazia, um de dois comportamentos ocorrerá:
   - **Execução automática**: o U-Boot detecta `bad CRC` no `env` / ausência de sistema na eMMC (ex.: `try upgrade as booting failure`, observado na HTV H8), busca e executa automaticamente o `aml_autoscript` do pendrive, gravando as novas variáveis e iniciando o Armbian; **ou**
   - **Parada / falha de boot**: o U-Boot não executa o script sozinho, exigindo disparo manual.
   - **Recomendação**: mesmo em placas que executem sozinhas, **o ideal é interromper o autoboot na UART (`Enter`/`Espaço`) e executar o `aml_autoscript` manualmente** (Opção B do [Capítulo 04 — Passo 0](04-step0-uboot-env.md#2-aplicar-o-aml_autoscript-no-dispositivo): `usb reset` → `fatload usb 0 $loadaddr aml_autoscript` → `autoscr $loadaddr`), para manter controle total do processo e confirmar visualmente no log o banner oficial e o `saveenv`.
3. O `aml_autoscript` gravará o ambiente (`saveenv`) e chamará `run start_autoscript`, iniciando o Armbian direto pelo pendrive. **Não reinicie a placa agora** — extraia o arquivo primeiro no Passo 3, enquanto o `env` recém-gravado ainda está 100% limpo.

### Passo 3 — Mapear as faixas não-zero, extrair o asset e auditar (antes de qualquer reboot)

Com o Armbian rodando pelo pendrive logo após o Passo 2 — **sem montar, particionar ou escrever nada em `$E`** —, o processo é dividido em três ações explícitas:

#### 3.1 Mapear onde deixou de ser zero e onde voltou a ser zero

Como você desligou e ligou a placa novamente no Passo 2, a variável `$E` não existe mais nesta nova sessão do terminal. Reconfirme a eMMC pelo `lsblk`, defina `E` novamente e execute o scanner somente leitura `tools/find_nonzero.py` (por padrão ele varre os primeiros `256 MiB` da eMMC alinhados em setores de `512 bytes`, sem alterar nenhum byte):

```bash
lsblk -o NAME,SIZE,TYPE,MOUNTPOINT
E=/dev/mmcblk1    # confirme com lsblk nesta nova sessão!
sudo tools/find_nonzero.py "$E"
```

Exemplo real na HTV H8:

```text
=== /dev/mmcblk1: scanned 256.00 MiB (524288 sectors of 512 bytes)
  Found 1 non-zero range(s):

  [1] Non-zero sectors : 237568 .. 237573  (back to zero at sector 237574)
      Offset on disk   : 0x07400000 .. 0x07400bff  (116.0000 MiB .. 116.0029 MiB)
      Non-zero span    : 6 sector(s) (3072 bytes)
      Profile values (8 MiB / 16384 sectors from start):
        ASSET_OFFSET=237568
        LINUX_START_SECTOR=262144
      Suggested dd command:
        sudo dd if=/dev/mmcblk1 of=uboot_<board>_envs_only.img bs=512 skip=237568 count=16384 status=progress
```

- **Anote já os valores de `ASSET_OFFSET` e `LINUX_START_SECTOR`** exibidos em `Profile values` antes de seguir para o Passo 4 (o teste de reboot limpará a tela do terminal e você usará esses dois números depois no `.conf`).
- **Se imprimir `Found 0 non-zero ranges`**: o `saveenv` não gravou nada na área `user` — restaure o backup e siga para o [Método 2](06-method-2-ampart-dump.md).
- **Se houver mais de uma faixa listada** (por exemplo, 1 setor residual gravado pelo bootloader no setor `0` e outra faixa em `116 MiB`): ambas aparecem numeradas na tela (`[1]`, `[2]`, ...), sem que um resíduo inicial esconda o ambiente real.

#### 3.2 Extrair manualmente os `8 MiB` (`16384` setores de 512 B)

Copie e execute o comando `dd` impresso na linha `Suggested dd command` do scanner (ajustando apenas o nome do arquivo em `of=` — note que `skip=` usa exatamente o valor de `ASSET_OFFSET` mostrado acima, ex.: `237568`):

```bash
E=/dev/mmcblk1    # repita a declaração se abriu um novo terminal

sudo dd if="$E" of=uboot_placa_envs_only.img bs=512 skip=237568 count=16384 status=progress
stat -c %s uboot_placa_envs_only.img    # esperado: 8388608 bytes (8 MiB)
```

*(Usar `bs=512` garante alinhamento idêntico ao `dd bs=512 seek=$ASSET_OFFSET` do instalador; manter `count=16384` cobre o tamanho padrão de `8 MiB` da partição `env`, preservando os `64 KiB` exigidos pelo cálculo de CRC32 do U-Boot e comprimindo os zeros finais para ~10 KiB no `.img.gz`.)*

#### 3.3 Auditar imediatamente o arquivo extraído (antes do reboot)

Antes de reiniciar ou prosseguir, verifique imediatamente o arquivo recém-extraído usando `tools/scan_asset.py --env 0 --dump-env` (ou via `strings` caso queira uma conferência rápida antes de copiar para o PC):

```bash
tools/scan_asset.py --env 0 --dump-env uboot_placa_envs_only.img
```

Confirme na saída que o bloco exibe `64 KiB block, ... CRC ok`, `after block 0 : 0 non-zero bytes in the rest of the 8 MiB`, `ethaddr`/`serial`/`usid : none`, e que as variáveis impressas pertencem ao `aml_autoscript` da branch `main` (`bootcmd=run start_autoscript`, `start_autoscript`, `start_emmc_autoscript`, `start_usb_autoscript`, `bootdelay=1`, etc.).

*(Alternativa rápida diretamente no console sem Python/script:)*

```bash
strings uboot_placa_envs_only.img
```

Se o arquivo não contiver as variáveis (ou se você escolheu uma faixa residual por engano), verifique a próxima faixa listada pelo `find_nonzero.py`. Copie imediatamente o arquivo `uboot_placa_envs_only.img` validado para local seguro.

### Passo 4 — Teste obrigatório de persistência em reboot

Ter encontrado o `env` no Passo 3 prova que o `saveenv` escreveu na eMMC, mas ainda é necessário provar que, em um novo boot a frio, o U-Boot de `boot0` **relê esse mesmo endereço** em vez de descartá-lo:

1. Execute `sudo reboot` e interrompa o autoboot na UART.
2. No prompt do U-Boot, execute:

   ```text
   printenv bootcmd
   ```

3. **Resultado esperado**: `bootcmd=run start_autoscript` (e no log inicial antes do prompt: `Loading Environment ... OK`, sem `Using default environment`).
   - **Se passou**: a placa suporta o Método 1! Como você já extraiu `uboot_<placa>_envs_only.img` **antes** deste reboot (no Passo 3), o arquivo salvo não foi contaminado por variáveis de vídeo gravadas neste segundo boot.
   - **Se as variáveis sumiram** (`Using default environment`): o bootloader dessa placa não consegue localizar o `env` sem a tabela Amlogic. Descarte o arquivo extraído, restaure o backup completo da eMMC ([Capítulo 03](03-preparation-and-backups.md#41-recuperação-padrão--restaurar-o-backup-dd-pelo-pendrive)) e utilize o [Método 2](06-method-2-ampart-dump.md).

---

## Valores a Obter e Anotar para o Capítulo 08

Com a extração e o teste de persistência concluídos, ainda não é hora de se preocupar com a sintaxe interna do `.conf`. Apenas levante e anote estas **cinco informações** obtidas aqui — o Capítulo 08 mostrará exatamente onde cada uma entra:

1. **Arquivo `.img` extraído e validado no Passo 3**: o caminho do arquivo de `8 MiB` (`8.388.608 bytes`) salvo antes do reboot (ex.: `uboot_htv_h8_envs_only.img`).
2. **Método utilizado**: anote que este asset veio do **Método 1 (`Envs Only`)** (isso definirá uma regra obrigatória de sufixo para os nomes no próximo capítulo).
3. **Marca/modelo comercial e SoC da placa**: conforme identificado no aparelho e confirmado pelo banner da UART / Linux nos capítulos anteriores (ex.: `HTV H8` e `S905X4`).
4. **`ASSET_OFFSET` (em setores de `512` bytes)**: o setor inicial anotado em `Profile values` na saída do `tools/find_nonzero.py` no Passo 3.1 (ex.: `237568`).
5. **`LINUX_START_SECTOR` (em setores de `512` bytes)**: também já anotado da linha `LINUX_START_SECTOR=` do `tools/find_nonzero.py` no Passo 3.1. Se quiser conferi-lo manualmente no terminal a partir do arquivo extraído e do `ASSET_OFFSET`:

   ```bash
   ASSET="uboot_placa_envs_only.img"
   ASSET_OFFSET=237568       # setor inicial reportado pelo tools/find_nonzero.py

   SIZE=$(stat -c %s "$ASSET")
   END_SECTOR=$(( ASSET_OFFSET + (SIZE + 511) / 512 ))
   END_MIB=$(( (END_SECTOR + 2047) / 2048 ))
   LINUX_START_SECTOR=$(( (END_MIB + 4) * 2048 ))
   [ "$LINUX_START_SECTOR" -lt 262144 ] && LINUX_START_SECTOR=262144

   echo "ASSET_OFFSET=$ASSET_OFFSET"
   echo "LINUX_START_SECTOR=$LINUX_START_SECTOR"
   ```

   *(Na HTV H8: início em `237568` (`116 MiB`) + `8 MiB` de arquivo = fim em `124 MiB` → `124 + 4 = 128 MiB` → `262144` setores.)*

| O que anotar agora | Onde você obteve neste capítulo | Exemplo real (HTV H8) |
| :--- | :--- | :--- |
| **1. Arquivo `.img` extraído** | Passo 3.2 (`dd bs=512 count=16384`) | `uboot_htv_h8_envs_only.img` (`8 MiB`) |
| **2. Método de extração** | Este capítulo | Método 1 (`Envs Only`) |
| **3. Modelo e SoC** | Identificação da placa / UART | `HTV H8` / `S905X4` |
| **4. `ASSET_OFFSET`** | Passo 3.1 (`tools/find_nonzero.py`) | `237568` |
| **5. `LINUX_START_SECTOR`** | Passo 3.1 (`tools/find_nonzero.py` ou cálculo acima) | `262144` |

Com essas cinco anotações em mãos, prossiga para o [Capítulo 08 — Criação do Perfil (`.conf`) e Empacotamento do Asset](08-profile-configuration.md).

---

[← Anterior: 04 — Passo 0 (`aml_autoscript`)](04-step0-uboot-env.md) | [Índice da Wiki](README.md) | [Próximo: 06 — Método 2 (Dump com `ampart`) →](06-method-2-ampart-dump.md)
