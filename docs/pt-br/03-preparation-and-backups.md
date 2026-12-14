# 03 — Preparação, Backups e Opções de Recuperação

> **Language / Idioma:** [English](../en/03-preparation-and-backups.md) | **[🟢 Português]**

[← Anterior: 02 — UART / Console Serial](02-uart-and-serial.md) | [Índice da Wiki](README.md) | [Próximo: 04 — Passo 0 (`aml_autoscript`) →](04-step0-uboot-env.md)

---

Todos os métodos de extração compartilham a mesma preparação de hardware, o mesmo conjunto de backups e o mesmo plano de recuperação. Leia este capítulo inteiro — especialmente as opções de recuperação da [seção 4](#4-opções-de-recuperação-conheça-antes-de-começar) — antes de executar qualquer escrita na eMMC.

## 1. Pré-requisitos

1. **Conexão Serial UART 3.3V testada e gravando log em arquivo** — consulte o guia completo de fiação, velocidades (`115200` / `921600`) e ferramentas (`picocom`, `picocom-launcher`, etc.) no [Capítulo 02 — Conexão UART / Console Serial](02-uart-and-serial.md).
2. **Um único pendrive (ou cartão SD)** conectado ao dispositivo, contendo uma imagem do Armbian que já inicie normalmente na placa pela mídia externa e espaço livre para armazenar os backups (ou envie os backups pela rede via `ssh`). Manter apenas uma mídia USB conectada evita que o U-Boot leia `usb 0` no dispositivo errado.
3. **Scripts de boot oficiais do projeto**: copie no seu computador os scripts compilados (`aml_autoscript`, `emmc_autoscript`, `s905_autoscript`) da branch `main` de <https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian> para a **raiz da partição FAT32 (`BOOT`)** do pendrive com o Armbian — veja como usá-los sem alterar a eMMC antes da hora na [seção 3.1](#31-como-iniciar-pelo-pendrive-pela-primeira-vez-sem-alterar-o-env-original) e detalhes completos no [Capítulo 04](04-step0-uboot-env.md).
4. **Utilitário [`ampart`](https://github.com/7Ji/ampart)** compilado dentro do Armbian do pendrive (necessário nos Métodos 2 e 3; requer rede na placa ou binário pré-copiado):

   ```bash
   sudo apt-get update && sudo apt-get install -y git build-essential python3
   git clone https://github.com/7Ji/ampart.git
   cd ampart && make && sudo make install
   ```

5. **Utilitários da pasta `tools/`** deste repositório (`find_nonzero.py`, `clean_asset.sh`, `scan_asset.py`): ainda no seu computador, copie a pasta `tools/` para dentro da partição `ext4` (`ROOTFS`) do pendrive (ou envie depois pela rede com `scp -r tools/ usuario@<ip-da-placa>:~/`). O `find_nonzero.py` roda diretamente na placa no Método 1; já `clean_asset.sh` e `scan_asset.py` podem rodar tanto na placa quanto no seu computador após transferir o `.img` extraído via `scp`.

---

## 2. Limpeza Prévia no Recovery do Android (Recomendado)

Se o Android original ainda estiver funcional no dispositivo doador, é **recomendado (porém não obrigatório)** entrar no menu de recovery de fábrica antes de iniciar os passos abaixo e executar todas as opções de limpeza disponíveis (*Wipe data / factory reset* e *Wipe cache partition*). Isso reduz resíduos de uso anterior na eMMC antes do backup e da extração.

---

## 3. Primeiro Boot pelo Pendrive, Identificação da eMMC e Backups Obrigatórios

### 3.1 Como iniciar pelo pendrive pela primeira vez sem alterar o `env` original

Em um dispositivo ainda com o Android de fábrica, ligá-lo normalmente sobe o Android da eMMC; já apertar o botão físico de recovery quando o `aml_autoscript` da `main` está no pendrive faz o U-Boot executar o script e gravar (`saveenv`) o novo ambiente **antes** de você fazer os backups.

Para subir o Armbian pelo pendrive **sem escrever nenhum byte na eMMC**, mantenha a UART aberta ([Capítulo 02](02-uart-and-serial.md)), plugue apenas o pendrive do Armbian, interrompa o autoboot no terminal serial (`Enter` ou `Espaço`) e carregue o **`s905_autoscript` diretamente na RAM**:

```text
usb start
for usbdev in 0 1 2 3; do if fatload usb ${usbdev} 1020000 s905_autoscript; then setenv devtype usb; setenv devnum ${usbdev}; autoscr 1020000; fi; done
```

*(Se o U-Boot da placa não tiver `autoscr`, substitua `autoscr 1020000` por `source 1020000`. Caso não consiga usar a UART nessa primeira subida e inicie pelo botão físico de recovery, os backups abaixo ainda preservam integralmente o bootloader, `boot0`, `boot1` e `reserved` — apenas o bloco `env` dentro de `backup_emmc_full.img.gz` já conterá as variáveis padronizadas em vez do ambiente original do Android.)*

*(Da mesma forma, se você usou a Opção 2 do [Capítulo 02 §6.1](02-uart-and-serial.md#61-quando-o-firmware-vem-com-bootdelay0) — o `aml_autoscript` mínimo para destravar `bootdelay` —, aquele script já executou `saveenv`, portanto o `env` dentro de `backup_emmc_full.img.gz` conterá o `bootdelay` alterado em vez do valor puro de fábrica; todo o restante, como bootloader, `boot0`, `boot1` e `reserved`, permanece original.)*

### 3.2 Identificar a eMMC e gerar os quatro backups obrigatórios

Com o Armbian iniciado pelo pendrive, identifique o dispositivo de bloco da eMMC interna (geralmente `/dev/mmcblk1` ou `/dev/mmcblk2`, mas **sempre confirme** para não confundir com o próprio pendrive/SD):

```bash
lsblk -o NAME,SIZE,TYPE,MOUNTPOINT
findmnt -n -o SOURCE /    # mostra a partição raiz em uso (NÃO é a eMMC)
```

Defina a variável `E` apontando para a eMMC e gere os **quatro arquivos de backup** antes de qualquer comando destrutivo:

```bash
E=/dev/mmcblk1            # ajuste conforme o lsblk da sua placa

# 1. Área user completa (comprimida para caber no pendrive ou enviar via rede)
sudo dd if="$E" bs=1M status=progress | gzip -9 > backup_emmc_full.img.gz

# 2. Partições físicas de hardware boot0 e boot1 (ficam fora de $E!)
sudo dd if="${E}boot0" of=boot0.bin bs=1M
sudo dd if="${E}boot1" of=boot1.bin bs=1M

# 3. Cópia isolada da partição reserved (36 MiB .. 100 MiB no layout padrão)
sudo dd if="$E" of=reserved_36_100M.bak bs=1M skip=36 count=64
sync
```

> [!IMPORTANT]
> Copie esses quatro arquivos para fora do dispositivo doador (para o seu PC via `scp`) antes de prosseguir. O dump de `$E` **não inclui** `${E}boot0` nem `${E}boot1`, e imagens geradas com `dd` são restauradas via Linux (elas **não** abrem no *Amlogic USB Burning Tool* — veja abaixo).

### 3.3 Dados de hardware para registrar agora (para futuros Pull Requests)

Se você pretende enviar o novo perfil em pull request, já aproveite esta etapa para anotar e guardar junto aos backups no seu PC:
- Do log inicial da UART: **`Board ID`**, data de **`BL2 Built`** e o **banner de versão do U-Boot** (ex.: `U-Boot 2015.01` ou `2019.01`).
- No seu computador, mantenha preservados `backup_emmc_full.img.gz`, `boot0.bin` e `boot1.bin` para o comparativo `user × boot0 × boot1` no [Capítulo 09](09-verification-and-testing.md#23-comparativo-user--boot0--boot1-para-registro-em-pr).

---

## 4. Opções de Recuperação (Conheça Antes de Começar)

Em operações de escrita bruta na eMMC o risco de falha grave nunca é zero, mas ele cai drasticamente quando você guarda os backups da seção 3 e confere duas vezes cada parâmetro `of=`. Conheça desde já os caminhos de recuperação — e verifique antes se você dispõe dos requisitos caso queira contar com o *USB Burning Tool* como recurso extra:

### 4.1 Recuperação padrão — Restaurar o backup `dd` pelo pendrive

Como as partições físicas de hardware `${E}boot0` e `${E}boot1` não são alteradas pelos procedimentos, na imensa maioria das falhas a placa continua subindo o U-Boot normalmente e iniciando o Armbian pelo pendrive/SD. Para devolver o dispositivo exatamente ao estado original de fábrica (ou recomeçar do zero):

```bash
gunzip -c backup_emmc_full.img.gz | sudo dd of="$E" bs=1M status=progress conv=fsync
```

Se apenas o bootloader da área `user` tiver sido zerado/corrompido e você quiser restaurá-lo a partir da `boot0` sem sobrescrever o setor `0` (MBR):

```bash
sudo dd if="${E}boot0" of="$E" bs=512 skip=1 seek=1 count=8191 conv=fsync
```

### 4.2 Casos críticos — Modo *Maskrom* (curto na eMMC) e *Amlogic USB Burning Tool*

Em cenários raros nos quais um binário inválido gravado na área `user` passe na checagem inicial da BootROM e trave antes de abrir o U-Boot (impedindo até o boot pelo pendrive), existem dois recursos de resgate em nível de hardware/BootROM:

1. **Inibição temporária da eMMC (*curto na eMMC / modo maskrom*)**:
   - Ao impedir momentaneamente a leitura da eMMC no instante em que a fonte é conectada, a BootROM falha ao ler o chip interno e salta para as interfaces externas — permitindo iniciar pelo pendrive/SD (para rodar o `dd` da seção 4.1) ou entrar em modo *maskrom* pela porta USB OTG.
   - **Atenção**: não existe pino universal entre modelos. A posição exata (geralmente ponto de `CLK` ou `D0` da memória até `GND`) depende do encapsulamento da eMMC/PCB de cada placa; nunca tente fechar contato às cegas, pois atingir linhas de alimentação (`VCC`/`VCCQ`) queima o componente.

2. ***Amlogic USB Burning Tool* (especialmente útil em conjunto com o modo *maskrom*)**:
   - É uma excelente ferramenta de recuperação completa para placas Amlogic (sobretudo combinada ao modo *maskrom*, já que o [Capítulo 04 — Passo 0](04-step0-uboot-env.md) remove as variáveis `update`/`upgrade_key`/`usb_burning` que acionavam o modo USB pelo botão no U-Boot).
   - **Porém, não conte com ela sem verificar ANTES estas 3 exigências obrigatórias**:
     1. **Cabo USB OTG apropriado**: quase sempre um cabo **USB-A macho para USB-A macho** conectado na porta USB específica que opera como OTG na placa (nem todas as portas USB do aparelho têm barramento OTG).
     2. **Computador com Windows instalado**: infelizmente o *USB Burning Tool* oficial depende de aplicação e drivers exclusivos de Windows.
     3. **ROM stock oficial da placa no formato próprio da Amlogic** (*AML Upgrade Package* `.img`): **backups bit a bit feitos com `dd` (como `backup_emmc_full.img.gz`) e backups gerados por custom recovery (como o TWRP) não funcionam** no *USB Burning Tool*.

Se você reunir esses três itens de antemão, terá uma segunda rede de segurança independente além do backup `dd` via pendrive.

---

[← Anterior: 02 — UART / Console Serial](02-uart-and-serial.md) | [Índice da Wiki](README.md) | [Próximo: 04 — Passo 0 (`aml_autoscript`) →](04-step0-uboot-env.md)
