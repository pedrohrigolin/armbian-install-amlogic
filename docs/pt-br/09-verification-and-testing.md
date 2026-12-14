# 09 — Auditoria com `tools/`, Validação em Hardware e Diagnóstico

> **Language / Idioma:** [English](../en/09-verification-and-testing.md) | **[🟢 Português]**

[← Anterior: 08 — Criação do Perfil (`.conf`)](08-profile-configuration.md) | [Índice da Wiki](README.md) | [Próximo: 10 (Bônus) — Adicionando SBCs →](10-bonus-adding-sbcs.md)

---

Nenhum asset deve ser adicionado ao repositório ou enviado em pull request sem passar pelas verificações estáticas da pasta `tools/` e pelo roteiro de validação em hardware descrito abaixo.

## 1. Auditoria Estática com `tools/`

Referência rápida dos utilitários da pasta `tools/`:

| Utilitário | Modo | Sintaxe | Função principal |
| :--- | :--- | :--- | :--- |
| `tools/find_nonzero.py` | Somente leitura | `tools/find_nonzero.py [--limit-mib N] <disco_ou_img>` | Mapeia setores de `512 B` não-zero na eMMC após o wipe do Método 1 e sugere `ASSET_OFFSET`, `LINUX_START_SECTOR` e comando `dd`. |
| `tools/clean_asset.sh keys` | Modifica `.img` | `tools/clean_asset.sh keys <asset.img> <reserved_MiB>` | Confere `MPT` em `<reserved_MiB>` e zera `256 KiB` em cada contêiner `AMLSECURITY` encontrado (Método 2). |
| `tools/clean_asset.sh reserved` | Modifica `.img` | `tools/clean_asset.sh reserved <asset.img> <reserved_MiB> <reserved_size_MiB>` | Confere `MPT` em `<reserved_MiB>` (ou zeros se já limpo) e zera toda a partição `reserved` (Método 3). |
| `tools/clean_asset.sh env` | Modifica `.img` | `tools/clean_asset.sh env <asset.img> <env_MiB> <env_size_MiB>` | Valida o CRC32 do bloco `0` (`4..512 KiB`) em `<env_MiB>` e zera o restante de `<env_size_MiB>`. |
| `tools/clean_asset.sh sector0` | Modifica `.img` | `tools/clean_asset.sh sector0 <asset.img>` | Zera o setor `0` (`bytes 0..511`) como higiene em assets `ASSET_OFFSET=0`; recusa arquivo menor que `1 MiB`, `Envs Only` (`env` no byte `0`), `@AML` em `0x10` / `"@ML "` em `0x00` e setor `1` todo zerado. |
| `tools/scan_asset.py` | Somente leitura | `tools/scan_asset.py [--env MiB [--dump-env]] <asset.img[.gz]> ...` | Audita higiene do setor `0`, `MPT`, slots de chave, `AMLSECURITY`, vazamento de `ethaddr`/`serial`/`usid`, CRC32/sobra do `env` e lista variáveis (`--dump-env`, que exige `--env`). |

Os scripts `tools/find_nonzero.py` e `tools/scan_asset.py` aceitam tanto arquivos `.img` descomprimidos quanto `.img.gz` compactados em `armbian-install-amlogic/assets/` (`find_nonzero.py` também lê dispositivos de bloco como `/dev/mmcblk1`).

Mesmo que o checkpoint no final do capítulo do método já tenha passado, rode esta auditoria novamente sobre o arquivo final colocado em `armbian-install-amlogic/assets/` (inclusive o `.img.gz` fechado), pois é ele que será injetado e publicado.

### 1.1 Verificar ausência de chaves e dados únicos (`scan_asset.py`)

Os valores usados nos comandos de exemplo (`36` para início de `reserved`, `116` para início de `env`, `8` para tamanho de `env` e `132` para início de `data` / tamanho do dump) refletem o layout Amlogic mais comum já anotado no capítulo do método escolhido. Se a sua placa usar outros números, substitua-os pelos da sua tabela — em assets do Método 2 (ou no dump do Método 3 antes de zerar `reserved`), você também pode conferi-los a qualquer momento direto no PC rodando `ampart uboot_placa.img`.

- **Para assets dos Métodos 2 e 3** (onde `env` começa em `116 MiB` no layout padrão; ajuste se o seu `ampart` indicar outro offset):

  ```bash
  tools/scan_asset.py --env 116 uboot_placa.img
  ```

- **Para assets do Método 1 (`Envs Only`)** (onde o `env` começa no byte `0` do próprio arquivo):

  ```bash
  tools/scan_asset.py --env 0 uboot_placa_envs_only.img
  ```

#### Saídas esperadas:

- **Método 2** (`MPT at 36 MiB : yes`, pois a tabela Amlogic foi mantida):

  ```text
  === uboot_placa.img: 138412032 bytes (132.0 MiB)
    sector 0 non-zero   : 0 bytes
    MPT at 36 MiB       : yes
    key slots non-zero  : 0 bytes
    AMLSECURITY         : 1 found, 0 outside the bootloader area []
    ethaddr             : none
    serial              : none
    usid                : none
    env block 0         : 64 KiB block, 2656 bytes used (38 variables), CRC ok
    after block 0       : 0 non-zero bytes in the rest of the 8 MiB
  ```

- **Método 3** (`MPT at 36 MiB : no`, pois `reserved` inteira foi zerada; `sector 0 non-zero : 0 bytes` e demais linhas iguais a `0` / `none` / `CRC ok`).
- **Método 1 (`Envs Only`)** (`sector 0 : n/a (U-Boot env at byte 0, ASSET_OFFSET > 0)`, `ends before 36 MiB : no reserved region`, `0 outside the bootloader area []`, `none`, `CRC ok`, `0 non-zero bytes in the rest of the 8 MiB`).

> [!NOTE]
> `scan_asset.py` verifica `MPT` e os slots de chave assumindo o início padrão de `reserved` em `36 MiB`. Em placas com `AMLSECURITY` dentro dos primeiros `4 MiB`, trata-se apenas da string de código do próprio binário do U-Boot — o que precisa ser `0` é **`outside the bootloader area []`** e **`key slots non-zero : 0 bytes`**.

### 1.2 Inspecionar as variáveis salvas no ambiente (`scan_asset.py --dump-env`)

Adicione `--dump-env` para extrair e imprimir em ordem alfabética todas as entradas `CHAVE=VALOR` do bloco `0` do `env` (aceita tanto `.img` quanto `.img.gz`):

- **Métodos 2 e 3 (`env` em `116 MiB` no layout padrão)**:

  ```bash
  tools/scan_asset.py --env 116 --dump-env uboot_placa.img
  ```

- **Método 1 (`Envs Only`, onde o `env` começa no byte `0`)**:

  ```bash
  tools/scan_asset.py --env 0 --dump-env uboot_placa_envs_only.img
  ```

Em vez de garimpar strings no meio de `132 MiB`, o `--dump-env` permite conferir de forma limpa que o fluxo de boot do `aml_autoscript` (`bootcmd=run start_autoscript`, `start_autoscript`, `start_emmc_autoscript`, etc.) está presente e que nenhuma variável exclusiva da unidade ou variável de estado HDMI gravada em um reboot acidental foi parar no asset. A aceitação final de pull requests também inclui inspeção manual do binário pelo mantenedor (`strings`, `hexdump`, `binwalk`, etc.).

### 1.3 Conferir tamanho descomprimido

```bash
# Tamanho descomprimido (ex.: 138412032 bytes para 132 MiB; 8388608 bytes para 8 MiB Envs Only)
stat -c %s uboot_placa.img

# Equivalente para arquivo já compactado em armbian-install-amlogic/assets/:
gzip -dc uboot_placa.img.gz | wc -c
```

*(A higiene do setor `0` prevista na Regra 4 do [Capítulo 01](01-boot-and-layout.md#4-contrato-do-asset-6-regras-do-projeto) já é conferida automaticamente pela linha `sector 0 non-zero : 0 bytes` do `tools/scan_asset.py` — equivalente a `head -c 512 uboot_placa.img | tr -d '\000' | wc -c` igual a `0`. Caso precise rodar `tools/clean_asset.sh sector0` em um asset, execute-o **antes** de compactar em `.img.gz` e de calcular o `ASSET_SHA256`.)*

---

## 2. Validação em Hardware Real

1. Certifique-se de já ter montado o `.conf` e injetado o perfil na mídia conforme a [seção 5 do Capítulo 08](08-profile-configuration.md#5-como-injetar-o-perfil-na-mídia-de-instalação).
2. No dispositivo alvo, execute `sudo armbian-install-amlogic`, selecione o novo perfil, conclua a instalação na eMMC, desligue o aparelho e **remova o pendrive/SD**.

### 2.1 Conferência no U-Boot (via UART)

Energize o dispositivo com a UART gravando o log e interrompa o autoboot no primeiro teste:

```text
keyman init 0x1234
keyman query exist mac
keyman query exist usid
printenv bootcmd ethaddr
run start_emmc_autoscript
```

- **Origem do FIP no log inicial**: deve mostrar `eMMC boot @ 0` nos Métodos 2 e 3, ou `eMMC boot @ 1` no Método 1.
- **Chaves UnifyKey**: no Método 2, `keyman query exist mac` e `keyman query exist usid` devem responder `is NOT Exist` (provando que nenhuma chave da doadora foi gravada). No Método 3, `keyman` falha por ausência de DTB/tabela, o que é esperado.
- **Variáveis**: `bootcmd=run start_autoscript`. `ethaddr` pode aparecer em memória quando o próprio U-Boot o deriva em tempo de execução a partir do Chip ID ou de registrador seguro (`from chipid` / `from sec_reg`).

### 2.2 Conferência no Linux e teste de múltiplos reboots

Após o Armbian subir pela eMMC sem mídia externa:

```bash
findmnt -n -o SOURCE /                        # deve apontar para a partição p2 da eMMC
grep '^INSTALLED=true$' /etc/armbian-image-release
ip link show eth0
cat /sys/class/net/eth0/addr_assign_type      # 0 = firmware/permanente; 3 = derivado de machine-id pelo systemd
cat /etc/machine-id
```

Em seguida, execute **três ciclos completos de `sudo reboot` sem interromper o autoboot na UART**, verificando que:
1. O dispositivo inicia todas as vezes de forma autônoma pela eMMC.
2. `/etc/machine-id` e o endereço MAC de `eth0` permanecem **estáveis e idênticos** entre os três boots.

### 2.3 Comparativo `user` × `boot0` × `boot1` para registro em PR

1. **No seu computador (na pasta onde você guardou os backups do Capítulo 03)**, compare os três dumps e gere os hashes SHA-256 para o PR:

   ```bash
   gunzip -c backup_emmc_full.img.gz | head -c $((4 * 1048576)) > user_4M.bin
   cmp -i 512 user_4M.bin boot0.bin && echo "user == boot0 (a partir do setor 1)"
   cmp -i 512 boot0.bin boot1.bin   && echo "boot0 == boot1 (a partir do setor 1)"
   sha256sum user_4M.bin boot0.bin boot1.bin
   ```

2. **Opcional — Na placa já iniciada pelo Armbian instalado na eMMC** (para confirmar que o asset com `ASSET_OFFSET=0` foi gravado byte a byte do setor `1` em diante, descobrindo o dispositivo da eMMC e o tamanho do asset automaticamente):

   ```bash
   EMMC_DEV="/dev/$(lsblk -no pkname "$(findmnt -n -o SOURCE /)")"
   ASSET_SIZE=$(stat -c %s uboot_placa.img)
   sudo cmp -i 512:512 -n $((ASSET_SIZE - 512)) uboot_placa.img "$EMMC_DEV" && echo "Asset íntegro na eMMC ($EMMC_DEV)"
   ```

---

## 3. Diagnóstico de Problemas (Troubleshooting)

*(Para procedimentos de restauração do backup `dd`, cópia do FIP de `boot0`, modo maskrom e requisitos do Amlogic USB Burning Tool, consulte a [seção 4 do Capítulo 03](03-preparation-and-backups.md#4-opções-de-recuperação-conheça-antes-de-começar).)*

| Sintoma observado | Causa | Ação recomendada |
| :--- | :--- | :--- |
| UART não mostra `=== [aml_autoscript] Applying U-Boot environment (mainline-only) ===` nem `Saving Environment to aml-storage... OK` / `Saving Environment to MMC... OK` | `aml_autoscript` da branch `main` não foi aplicado (ou outro script rodou no lugar) | Confira se os scripts corretos estão na raiz da FAT32 e reaplique conforme o [Capítulo 04 — Passo 0](04-step0-uboot-env.md). |
| `tools/find_nonzero.py` informa `Found 0 non-zero ranges` (Método 1) | `aml_autoscript` não rodou, `$E` aponta para o disco errado ou o `saveenv` não gravou na área `user` sem tabela de partições | Confirme primeiro os marcos da UART do [Capítulo 04](04-step0-uboot-env.md#como-confirmar-na-uart-que-o-script-foi-aplicado) e o disco `$E`; se estiverem certos, restaure o backup e utilize o [Método 2](06-method-2-ampart-dump.md). |
| Variáveis somem após reboot no Método 1 (`Using default environment` + falha em `saveenv`) | U-Boot sem endereço de fallback para `env` (típico de `2015.01`) | Descarte o Método 1 nessa placa, restaure o backup e use o [Método 2](06-method-2-ampart-dump.md). |
| `clean_asset.sh keys` aborta com `no MPT at 36 MiB` | Offset de `reserved` diferente de `36 MiB` nessa placa, ou `reserved` já foi zerada (Método 3) | Confira o offset de `reserved` no relatório do `ampart`; no Método 3 não se roda `clean_asset.sh keys`. |
| `clean_asset.sh reserved` aborta com `no MPT at ...` | Offset `<reserved_MiB>` ou tamanho `<reserved_size_MiB>` não corresponde ao `ampart` (e a região não está zerada) | Confirme início e tamanho de `reserved` com `ampart uboot_placa.img` antes de executar. |
| `clean_asset.sh env` aborta (`no U-Boot environment found`, `invalid ... CRC32` ou `redundant ... detected`) | Offset `<env_MiB>` incorreto, `env` corrompido ou U-Boot com ambiente redundante ativo | Confirme o offset exato da partição `env` no `ampart` (se você o rodar manualmente em um asset do Método 1, o offset é `0`); se for formato redundante, inspecione o binário manualmente antes de limpar. |
| `clean_asset.sh sector0` aborta recusando o arquivo | Travas de proteção acionadas: arquivo `< 1 MiB`, `env` no byte `0` (Método 1 `Envs Only`), assinatura `@AML`/`"@ML "` no setor `0` (`ASSET_OFFSET=1` ou boot em setor `0`), ou setor `1` todo zerado | Não zere o setor `0` nesse arquivo; revise se ele realmente é um dump completo `ASSET_OFFSET=0` do Método 2 ou 3. |
| `scan_asset.py` mostra `sector 0 non-zero` maior que `0` (com `ASSET_OFFSET=0`) | Resíduo de memória (ex.: `0xdeadbeef...` visto na HTV H8) ou MBR antiga da doadora nos bytes `0..511`; **não** invalida o asset em `GXL`+, pois o `fdisk` sobrescreve o setor `0` | Para seguir a política de higiene (Regra 4), rode `tools/clean_asset.sh sector0 uboot_placa.img`, recalcule o `ASSET_SHA256` e gere novamente o `.img.gz`. |
| `scan_asset.py --dump-env` mostra variáveis extras de vídeo/HDMI (ex.: `colorattribute`, `dolby_status`, `hdmichecksum`) ou restos do Android | Houve um reboot entre o `aml_autoscript` e a extração, ou variáveis foram digitadas à mão | Reaplique o `aml_autoscript` da branch `main` ([Capítulo 04 — Passo 0](04-step0-uboot-env.md)) e extraia imediatamente sem reiniciar. |
| `keyman query exist mac` retorna `Exist` após instalar (Método 2) | Contêiner `AMLSECURITY` não foi limpo no asset | Rode `tools/clean_asset.sh keys` no asset, confira com `tools/scan_asset.py` (`key slots non-zero : 0 bytes`), reinjete o perfil na mídia e reinstale na eMMC. |
| Endereço MAC de `eth0` ou `/etc/machine-id` muda entre os 3 reboots da seção 2.2 | Ambiente/partição sem persistência ou interface gerando MAC aleatório sem endereço permanente/derivado | Confira `addr_assign_type` e o `ethaddr` no log da UART; não feche o perfil até estabilizar e registre o comportamento no PR se persistir. |
| `Unrecognized filesystem type` ao carregar da FAT32 no U-Boot (`part list mmc 1` mostra `AML`) | Tabela Amlogic em `reserved` está ocultando a MBR | Se o U-Boot tiver fallback de `env`, aplique o [Método 3](07-method-3-zeroed-reserved.md) zerando a partição `reserved` inteira. |
| `do not find match in table env` seguido de `Loading Environment ... OK` (Método 3) | Mensagem normal quando não há tabela Amlogic | Nenhuma ação necessária: o U-Boot leu o `env` do endereço fixo de fallback. |
| `Force loop cfg` no BL2 após zerar `reserved` | SoC/BL2 depende de estruturas presentes em `reserved` (visto na ATV A5) | Recupere o dispositivo pela [seção 4 do Capítulo 03](03-preparation-and-backups.md#4-opções-de-recuperação-conheça-antes-de-começar), não use o Método 3 nesse modelo e mantenha o [Método 2](06-method-2-ampart-dump.md). |
| Dispositivo não inicia após a instalação (sem log na UART ou travado no BL2) | Asset incompatível com o lote/SoC, `ASSET_OFFSET` incorreto ou gravação corrompida | Siga os procedimentos de recuperação da [seção 4 do Capítulo 03](03-preparation-and-backups.md#4-opções-de-recuperação-conheça-antes-de-começar). |
| Perfil aparece com o nome do arquivo `.conf` em vez do `BOARD_NAME` no menu | `BOARD_NAME` sem aspas duplas, com aspas simples ou com espaços ao redor de `=` | Use `BOARD_NAME="Nome da Placa"` conforme a [seção 2 do Capítulo 08](08-profile-configuration.md#2-regras-sintáticas-do-arquivo-conf). |
| Erro ao selecionar o perfil no menu ou caminhos/números quebrados no `.conf` | Espaços ao redor de `=` (o `source` tenta executar a variável como comando) ou quebras de linha Windows (`CRLF`) | Remova espaços ao redor de `=` e converta o `.conf` para `LF` (`dos2unix placa.conf` ou `sed -i 's/\r$//' placa.conf`). |
| Injetor ou instalador acusa `asset not found` mesmo com `.img.gz` na pasta | `ASSET_FILE` foi escrito terminando em `.img.gz` em vez de `.img` | Remova o `.gz` de `ASSET_FILE` no `.conf` ([seção 3.4 do Capítulo 08](08-profile-configuration.md#34-asset_file--usando-o-nome-base-definido-na-seção-1)). |
| Instalador aborta com `Pre-flight validation failed:` / `overlaps the first partition` | `LINUX_START_SECTOR` menor que o fim do asset | Recalcule `LINUX_START_SECTOR` pela fórmula da seção 5.2 do [Capítulo 01](01-boot-and-layout.md) (se o erro sob `Pre-flight validation failed:` citar `gzip` ou SHA-256, veja a linha de `ASSET_SHA256` abaixo e teste `gzip -t` no `.img.gz`). |
| Instalador ou injetor aborta em `ASSET_SHA256` | Hash calculado sobre o `.img.gz` em vez do `.img` descomprimido, ou asset alterado sem atualizar o hash | Recalcule sobre o `.img` (`gzip -dc uboot_placa.img.gz \| sha256sum`) ou use `ASSET_SHA256=""` apenas durante testes locais de bancada ([seção 6 do Capítulo 08](08-profile-configuration.md#6-ciclo-prático-teste-de-bancada-asset_sha256-vs-fechamento-definitivo)). |
| Autoboot do U-Boot não interrompe na UART | `bootdelay` curto/zero, fio `RX` sem contato ou taxa de baud incorreta | Consulte a seção 6 do [Capítulo 02 — UART / Console Serial](02-uart-and-serial.md#6-interrompendo-o-autoboot-e-diagnóstico-rápido-da-serial). |

---

[← Anterior: 08 — Criação do Perfil (`.conf`)](08-profile-configuration.md) | [Índice da Wiki](README.md) | [Próximo: 10 (Bônus) — Adicionando SBCs →](10-bonus-adding-sbcs.md)
