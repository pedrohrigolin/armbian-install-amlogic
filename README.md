# Armbian Installer for Amlogic Devices

[![Version](https://img.shields.io/badge/Version-v2.0.0-purple.svg)](https://github.com/pedrohrigolin/armbian-install-amlogic/releases/latest)
[![License: GPL-2.0-or-later](https://img.shields.io/badge/License-GPL--2.0--or--later-blue.svg)](LICENSE)
[![Shell Script](https://img.shields.io/badge/Shell_Script-Bash-green.svg)](https://www.gnu.org/software/bash/)
[![Armbian](https://img.shields.io/badge/Armbian-Focused-orange.svg)](https://www.armbian.com/)
[![Amlogic](https://img.shields.io/badge/Amlogic-Focused-blue.svg)](https://en.wikipedia.org/wiki/Amlogic)

> **Language / Idioma:** [English](README.en.md) | **[🟢 Português]**

Instalador automatizado para transferir o **Armbian** (em formato de partição dupla, iniciado por pendrive ou cartão SD) para o armazenamento interno (**eMMC**) ou para outros discos de destino (**SATA, NVMe, USB e cartão SD**) em dispositivos baseados em **SoCs Amlogic**, com suporte especializado para aparelhos com bootloader travado de fábrica — como **TV Boxes originalmente embarcadas com Android**.

> [!NOTE]
> **Novo por aqui e quer apenas instalar?** Vá direto ao [Guia Rápido (Como Usar em 2 Etapas)](#-guia-rápido-como-usar-em-2-etapas) e confira se o seu aparelho está na lista de [Dispositivos Suportados](#-dispositivos-suportados-e-modos-de-operação). Se quiser entender a arquitetura de boot, os mecanismos de segurança ou portar um novo dispositivo, as seções seguintes e a [Wiki Técnica](docs/pt-br/README.md) detalham todo o processo.

- **O que é:** um instalador interativo (`bash` + `dialog`) acompanhado de três scripts injetores que copiam o Armbian que já está rodando por mídia externa para a memória interna (**eMMC**) ou para outro disco conectado ao aparelho.
- **Para quem é e para que serve:** dispositivos Amlogic com bootloader de fábrica (como **TV Boxes com Android**) — e também **SBCs Amlogic** quando utilizadas com imagens de **partição dupla** (`BOOT` em FAT32 + `ROOTFS` em `ext4`, procedimento teórico ainda não testado em SBC física). Nesses cenários, o instalador oficial do Armbian (`armbian-install` / `nand-sata-install`) não funciona porque recria o disco em uma única partição `ext4`.
- **Propósito:** tornar a instalação na eMMC segura, auditável e repetível (inclusive na gravação em lote de múltiplas unidades a partir do mesmo pendrive, regenerando identidades de rede e sistema), com perfis validados por modelo e documentação aberta para adicionar novos aparelhos.
- **Fora do escopo oficial:** outras distribuições além do Armbian; pull requests de perfis para **SBCs** com U-Boot mainline (documentadas apenas como guia teórico para uso local no [Capítulo 10 da Wiki](docs/pt-br/10-bonus-adding-sbcs.md)); e a família `GXBB` (`S905` de 1ª geração), cujo suporte permanece incerto e não testado em hardware físico. Por padrão, PRs nesses cenários não são aceitos — caso queira discutir ou propor algo relacionado, abra antes um tópico em **[GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions)**.

```mermaid
flowchart LR
    A["Imagem Armbian (partição dupla)"] -->|"Etapa 1: install-to-*.sh"| B["Pendrive/SD com instalador, perfis e assets"]
    B -->|"Etapa 2: boot no aparelho + armbian-install-amlogic"| C["eMMC (ou outro disco) com Armbian"]
```

> [!WARNING]
> **Operação destrutiva e substituição do Android:** tanto a ativação inicial do *multiboot* (que reescreve as variáveis de inicialização do U-Boot) quanto a instalação na **eMMC** (que apaga integralmente os dados e partições do disco selecionado) fazem com que **o Android original deixe de iniciar**. Faça backup de tudo o que for importante **antes** de ativar o *multiboot* ou confirmar a instalação — caso esteja portando ou testando um modelo novo, execute obrigatoriamente os backups completos da eMMC descritos no **[Capítulo 03 da Wiki](docs/pt-br/03-preparation-and-backups.md)**.

---

## 📑 Sumário

- [🚀 Guia Rápido (Como Usar em 2 Etapas)](#-guia-rápido-como-usar-em-2-etapas)
  - [Antes de começar](#antes-de-começar)
  - [Glossário rápido](#glossário-rápido)
  - [Visão geral dos scripts](#visão-geral-dos-scripts)
  - [Etapa 1 — Preparar a mídia do Armbian (Injeção)](#etapa-1--preparar-a-mídia-do-armbian-injeção)
  - [Etapa 2 — Instalar o Armbian no dispositivo (`armbian-install-amlogic`)](#etapa-2--instalar-o-armbian-no-dispositivo-armbian-install-amlogic)
- [📋 Dispositivos Suportados e Modos de Operação](#-dispositivos-suportados-e-modos-de-operação)
  - [Perfis validados](#perfis-validados)
  - [Instalação com Perfil vs. Modo Genérico (`Generic / Standard`)](#instalação-com-perfil-vs-modo-genérico-generic--standard)
- [💻 Compatibilidade de Software e Ambientes Testados](#-compatibilidade-de-software-e-ambientes-testados)
  - [Compatibilidade técnica do instalador com o Armbian (pelo código e ferramentas)](#compatibilidade-técnica-do-instalador-com-o-armbian-pelo-código-e-ferramentas)
  - [Ambientes Armbian oficialmente testados em hardware real](#ambientes-armbian-oficialmente-testados-em-hardware-real)
  - [Compatibilidade geral dos componentes (PC Host, Injetores e `tools/`)](#compatibilidade-geral-dos-componentes-pc-host-injetores-e-tools)
  - [Outras distribuições Linux ARM (fora do Armbian)](#outras-distribuições-linux-arm-fora-do-armbian)
- [🔍 Contexto e Motivação](#-contexto-e-motivação)
  - [Por que o instalador oficial do Armbian falha em partição dupla](#por-que-o-instalador-oficial-do-armbian-falha-em-partição-dupla)
  - [Por que criar duas partições não basta em bootloaders travados (O papel dos Assets)](#por-que-criar-duas-partições-não-basta-em-bootloaders-travados-o-papel-dos-assets)
  - [Ecossistema de preparação da mídia Armbian](#ecossistema-de-preparação-da-mídia-armbian)
- [✨ Funcionalidades e Garantias de Segurança (v2.0)](#-funcionalidades-e-garantias-de-segurança-v20)
- [🧩 Detalhamento dos Injetores e Extras Opcionais](#-detalhamento-dos-injetores-e-extras-opcionais)
  - [Comparativo técnico dos três injetores](#comparativo-técnico-dos-três-injetores)
  - [Formato do asset na injeção: `.img.gz` ou `.img`?](#formato-do-asset-na-injeção-imggz-ou-img)
  - [Extras opcionais (`extras/`)](#extras-opcionais-extras)
- [🔧 Arquitetura Interna, Estrutura de Arquivos e Pipeline](#-arquitetura-interna-estrutura-de-arquivos-e-pipeline)
  - [Estrutura do repositório e caminhos instalados](#estrutura-do-repositório-e-caminhos-instalados)
  - [Anatomia dos arquivos de perfil (`.conf`)](#anatomia-dos-arquivos-de-perfil-conf)
  - [Layout MBR criado no disco de destino](#layout-mbr-criado-no-disco-de-destino)
  - [Fluxo interno detalhado do `armbian-install-amlogic.sh`](#fluxo-interno-detalhado-do-armbian-install-amlogicsh)
- [📚 Documentação Técnica (Wiki) e Novos Dispositivos](#-documentação-técnica-wiki-e-novos-dispositivos)
- [🩺 Logs, Diagnóstico e Solução de Problemas](#-logs-diagnóstico-e-solução-de-problemas)
  - [Onde ficam os logs](#onde-ficam-os-logs)
  - [Solução rápida de problemas comuns](#solução-rápida-de-problemas-comuns)
- [❓ Perguntas Frequentes (FAQ)](#-perguntas-frequentes-faq)
- [🙏 Agradecimentos](#-agradecimentos)
- [📄 Licença e Aviso Legal](#-licença-e-aviso-legal)

---

## 🚀 Guia Rápido (Como Usar em 2 Etapas)

### Antes de começar

1. **Confirme o suporte ao seu aparelho:** verifique se o seu modelo consta em [Dispositivos Suportados](#-dispositivos-suportados-e-modos-de-operação) ou se o seu caso se enquadra no modo `Generic / Standard` (leia o aviso de risco na Etapa 2 antes de usá-lo).
2. **Tenha um pendrive ou cartão SD com Armbian em partição dupla que já inicie no aparelho:**
   - Para converter uma imagem oficial padrão do Armbian (partição única) para o layout de partição dupla (`BOOT` FAT32 + `ROOTFS` `ext4`) já com os scripts necessários, utilize o [**`pedrohrigolin/armbian-amlogic-image-repacker`**](https://github.com/pedrohrigolin/armbian-amlogic-image-repacker).
   - Os scripts de boot utilizados na partição FAT32 (`aml_autoscript`, `s905_autoscript`, `emmc_autoscript` e `boot.scr`) estão em [**`pedrohrigolin/amlogic-bootscripts-Armbian`**](https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian) (branch `main`), onde também está documentada a configuração de `armbianEnv.txt` e escolha do **DTB** da placa.
   - Se o aparelho ainda estiver com o Android original e nunca iniciou por mídia externa, ative o *multiboot* uma única vez (via botão físico de *recovery* ou console UART, conforme instruções do repositório de *bootscripts* ou do [Capítulo 04 da Wiki](docs/pt-br/04-step0-uboot-env.md)). **Atenção:** ativar o *multiboot* altera as variáveis do U-Boot na eMMC de forma persistente e já substitui a inicialização do Android de fábrica — se precisar preservar o estado original, faça os backups antes dessa etapa.
3. **Entenda por que existem 2 etapas:** as imagens do Armbian não trazem o `armbian-install-amlogic` embutido. Na **Etapa 1 (Injeção)** você copia o instalador, os perfis e os assets para dentro da sua mídia Armbian; na **Etapa 2 (Instalação)** você inicia o aparelho por essa mídia e executa o instalador para gravar o sistema na eMMC. Toda a injeção é automatizada pelos scripts abaixo — não é necessário copiar arquivos nem ajustar permissões manualmente.

### Glossário rápido

- **Perfil (`.conf`)**: arquivo de configuração específico de um modelo de aparelho (define nome no menu, setor inicial das partições Linux, caminho do asset, deslocamento de gravação e hash SHA-256).
- **Asset (`.img.gz` / `.img`)**: imagem binária gravada nos setores iniciais do disco **antes** das partições Linux, contendo o ambiente padronizado do U-Boot (`env`) e, quando exigido pela placa, o bootloader e a estrutura inicial validados para boot na eMMC.
- **Injetor (`install-to-*.sh`)**: script auxiliar que instala o `armbian-install-amlogic`, os perfis selecionados, os assets e as extras opcionais dentro do pendrive/SD, de um arquivo `.img` ou de um Armbian já em execução.
- **Multiboot**: configuração persistente de variáveis do U-Boot (gravada pelo `aml_autoscript`) que faz o aparelho procurar e executar `s905_autoscript` / `emmc_autoscript` em USB, SD ou eMMC em vez de iniciar o Android. Depois de ativado, o Android de fábrica não inicia mais.
- **Bootloader travado (*locked*)**: firmware de inicialização gravado de fábrica pelo fabricante do aparelho que depende de offsets fixos, tabela proprietária Amlogic ou variáveis específicas de ambiente para localizar o sistema operacional.
- **Dispositivo doador**: unidade física da qual um asset foi originalmente extraído em bancada (todos os assets publicados passam por sanitização para remover chaves, seriais e endereços MAC exclusivos dessa unidade).
- **DTB (*Device Tree Blob*)**: arquivo `.dtb` do **kernel Linux mainline** localizado na partição FAT32 `BOOT` (`/boot/dtb/amlogic/*.dtb`) e referenciado em `/boot/armbianEnv.txt` (`fdtfile=...`) para descrever o hardware da placa ao Linux. **Não confundir** com o *DTB proprietário de fábrica* gravado na região bruta `reserved` da eMMC (presente apenas em assets do Método 2 para o U-Boot `2015.01` localizar sua tabela interna, incompatível com kernel mainline e jamais entregue ao Armbian — veja o [Capítulo 01 §3 da Wiki](docs/pt-br/01-boot-and-layout.md#dtb-de-fábrica-na-reserved-asset--u-boot-vs-dtb-do-linux-mainline-bootdtb)).

### Visão geral dos scripts

| Script | Onde você executa | Função |
| :--- | :--- | :--- |
| [`install-to-device.sh`](install-to-device.sh) | PC Linux | Injeta o instalador e os perfis diretamente em um pendrive ou cartão SD **já gravado** com Armbian (**opção mais prática**). |
| [`install-to-image.sh`](install-to-image.sh) | PC Linux | Injeta o instalador e os perfis dentro de um arquivo `.img` do Armbian **antes** de gravá-lo no pendrive ou cartão SD. |
| [`install-to-system.sh`](install-to-system.sh) | Dentro do Armbian (no aparelho) | Injeta no sistema Armbian já iniciado pelo pendrive/SD (instala `dialog` via `apt` automaticamente se faltar). |
| [`armbian-install-amlogic.sh`](armbian-install-amlogic.sh) | No aparelho alvo (`/usr/bin/armbian-install-amlogic`) | Transfere o Armbian em execução para a eMMC (ou outro disco alvo), criando o layout MBR duplo e gravando o asset do perfil. |

### Etapa 1 — Preparar a mídia do Armbian (Injeção)

No seu computador Linux (ou dentro do próprio Armbian rodando no aparelho, caso prefira a Opção C), clone o repositório e execute **um** dos três injetores:

```bash
git clone https://github.com/pedrohrigolin/armbian-install-amlogic.git
cd armbian-install-amlogic
```

#### Opção A — Direto em pendrive ou cartão SD já gravado (Recomendado no PC)

Monte automaticamente a partição `ROOTFS` da mídia plugada no computador e injete os arquivos sem precisar regravar a imagem:

```bash
sudo ./install-to-device.sh
# ou informe o dispositivo de bloco diretamente:
sudo ./install-to-device.sh /dev/sdX
```

#### Opção B — Em arquivo de imagem `.img` antes de gravar no pendrive/SD

Ideal se você quer deixar um arquivo `.img` mestre já preparado no PC para gravar vários pendrives ou cartões SD depois:

```bash
sudo ./install-to-image.sh /caminho/para/Armbian.img
```

Após concluir a injeção na imagem, grave o arquivo `.img` normalmente no seu pendrive ou cartão SD com sua ferramenta habitual.

#### Opção C — Dentro do Armbian já em execução no aparelho

Se você já iniciou o aparelho pelo pendrive/SD e tem acesso à rede (ou copiou o repositório para a mídia), injete diretamente no sistema ativo:

```bash
sudo ./install-to-system.sh
```

**O que você escolherá no menu interativo de qualquer injetor:**
1. **Perfis (`Select Device Profiles`)**: marque com `Espaço` um ou mais modelos de dispositivos (ou marque apenas a opção de instalação genérica caso não vá utilizar perfil específico);
2. **Formato de cada asset**: **`Compressed (.img.gz)`** (recomendado — ocupa mais de 90% menos espaço na mídia e é descomprimido em tempo real durante a instalação) ou **`Uncompressed (.img)`**;
3. **Extras opcionais (`Extras`)**: aviso de login no terminal (`MOTD`), wrapper de proteção antes do `armbian-install`/`nand-sata-install` oficial e atalho **Instalar Sistema** no menu gráfico.

### Etapa 2 — Instalar o Armbian no dispositivo (`armbian-install-amlogic`)

1. Inicie o aparelho pelo pendrive ou cartão SD preparado na Etapa 1 e execute o instalador via terminal/SSH (ou pelo atalho **Instalar Sistema** no menu de aplicativos do ambiente gráfico):

   ```bash
   sudo armbian-install-amlogic
   ```

2. Siga as **5 telas interativas**:
   1. **Disco de destino (`Select target disk`)**: selecione a eMMC interna (tipicamente `/dev/mmcblk1` ou `/dev/mmcblk2`) ou outro disco conectado (SATA, NVMe, USB, SD). Por segurança, o disco de onde o sistema atual está rodando é ocultado automaticamente;
   2. **Perfil do dispositivo (`Select Device Model`)**: escolha o perfil exato do seu modelo (ou a opção `Generic / Standard Installation (No U-Boot Mod)` — registrada internamente como `Generic / Standard` — apenas nos casos descritos abaixo);
   3. **Modo de limpeza (`Wipe mode`)**: escolha **`Auto`** (recomendado), **`Full`** ou **`Partial`**;
   4. **Confirmação final (`!!! CRITICAL WARNING !!!`)**: revise o disco alvo, o perfil selecionado e o modo de limpeza. Ao confirmar, a pré-validação confere matematicamente os limites de setores e o hash `ASSET_SHA256` antes de apagar qualquer byte;
   5. **Conclusão (`Installation Complete`)**: aguarde a cópia e configuração automática dos UUIDs. Ao final, aceite desligar o aparelho, **remova o pendrive/cartão SD** e ligue-o novamente para iniciar direto da eMMC.

3. **Como confirmar que o sistema iniciou pelo disco instalado:** após o primeiro boot sem o pendrive/SD, confira no terminal que a raiz (`/`) está montada na partição `p2` do disco de destino e que o marcador de instalação está ativo:

   ```bash
   findmnt -n -o SOURCE /                        # ex.: /dev/mmcblk1p2 ou /dev/mmcblk2p2
   grep '^INSTALLED=true$' /etc/armbian-image-release
   ```

> [!WARNING]
> **Cuidado ao selecionar `Generic / Standard Installation (No U-Boot Mod)`:** o modo genérico **não grava bootloader nem ambiente U-Boot** no disco de destino — ele apenas limpa o disco e cria as partições `BOOT` e `ROOTFS` a partir de `136 MiB`. Se o seu aparelho tem bootloader travado de fábrica (como a maioria das TV Boxes com Android) e ainda não possui perfil na lista, o wipe da eMMC apagará o ambiente original e **o aparelho poderá não iniciar pela eMMC** (tela preta ou loop de boot). Para modelos ainda não suportados, crie um perfil dedicado seguindo a [Wiki Técnica](docs/pt-br/README.md).

---

## 📋 Dispositivos Suportados e Modos de Operação

### Perfis validados

Todos os perfis oficiais abaixo foram extraídos, sanitizados, auditados com `tools/scan_asset.py` e validados em hardware real com múltiplos ciclos de reinicialização a frio e a quente:

| Dispositivo | SoC / Placa de referência | Perfil (`.conf`) | Método | `ASSET_OFFSET` | `LINUX_START_SECTOR` | Características técnicas |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **ATV A5** | Amlogic SM1 (`S905X3`) — `sm1_ac214_v1` | `atv_a5.conf` | Método 2 | `0` | `278528` (`136 MiB`) | Dump até `data` com tabela Amlogic preservada e chaves limpas |
| **BTV B9** | Amlogic GXL (`S905X`) — `gxl_p212_v1` | `btv_b9.conf` | Método 2 | `0` | `278528` (`136 MiB`) | Dump até `data` com 2 slots `AMLSECURITY` limpos; MAC via `machine-id` |
| **BTV E10** | Amlogic G12A (`S905X2`) — `g12a_u21x_v1` | `btv_e10.conf` | Método 2 | `0` | `278528` (`136 MiB`) | Dump até `data` com tabela Amlogic preservada e chaves limpas |
| **HTV H8** | Amlogic SC2 (`S905X4`) — `sc2_ah212` | `htv_h8.conf` | Método 3 | `0` | `278528` (`136 MiB`) | Dump com `reserved` zerada; inclui FIP validado na área `user` |
| **HTV H8 (`Envs Only`)** | Amlogic SC2 (`S905X4`) — `sc2_ah212` | `htv_h8_envs_only.conf` | Método 1 | `237568` (`116 MiB`) | `262144` (`128 MiB`) | Grava apenas o `env` (`8 MiB`); usa bootloader original de `boot0`/`boot1` |
| **`Generic / Standard`** | `GXL` (`S905X`) e posteriores | Sem perfil | — | — | `278528` (`136 MiB`) | **Sem gravação de asset**; exclusivo para bootloaders já desbloqueados/independentes |

- **Identificação comercial e revisões de placa:** os nomes comerciais (**ATV**, **BTV**, **HTV**) correspondem à serigrafia/rótulo externo do aparelho. Fabricantes de TV Boxes frequentemente lançam revisões internas distintas de PCB, eMMC ou DRAM mantendo o mesmo nome comercial — se você testar um perfil oficial em outra revisão ou lote do mesmo modelo, relate o resultado em **[GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions)**.
- **Qual perfil da HTV H8 escolher?** Ambos funcionam de forma idêntica no uso diário: `htv_h8_envs_only.conf` grava apenas `8 MiB` de variáveis e confia no bootloader original presente nas partições físicas `boot0`/`boot1` (`eMMC boot @ 1`), enquanto `htv_h8.conf` grava também o bootloader (FIP) validado na área `user` (`eMMC boot @ 0`), oferecendo proteção extra contra diferenças de `boot0` entre lotes de fábrica.
- **Família `GXBB` (`S905` de 1ª geração, sem sufixo `X`/`W`/`L`/`D`/`X2`/`X3`/`X4`):** não testada em hardware físico até o momento e com **suporte incerto**, pois na família `GXBB` prevê-se que a BootROM leia o cabeçalho de boot na eMMC a partir do setor `0` (conflitando com a tabela MBR gravada pelo `fdisk` — detalhes no [Capítulo 01 §2.1](docs/pt-br/01-boot-and-layout.md#21-onde-a-bootrom-procura-o-bootloader)). Antes de qualquer PR envolvendo essa família, abra uma conversa em **[GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions)**.

### Instalação com Perfil vs. Modo Genérico (`Generic / Standard`)

- **Instalação com Perfil (recomendada para todos os modelos suportados):** carrega automaticamente o `LINUX_START_SECTOR` seguro calculado para a placa, valida o hash `ASSET_SHA256` do asset antes do wipe e grava no offset exato o ambiente U-Boot (e bootloader, nos Métodos 2 e 3) necessário para que o firmware de fábrica encontre `emmc_autoscript` na partição FAT32 após a limpeza da eMMC.
- **Modo `Generic / Standard`:** realiza todo o fluxo de wipe, particionamento duplo (`BOOT` FAT32 em `278528` setores / `136 MiB` + `ROOTFS` `ext4`), cópia via `rsync`, geração de `fstab`/`armbianEnv.txt` e renovação de identidade (`machine-id`/MAC/SSH), mas **não injeta nenhum asset**. Só deve ser usado quando o bootloader reside fora da área apagada (por exemplo, em SPI NOR Flash configurada) ou quando você está instalando em um disco secundário (SATA/NVMe/USB) mantendo o bootloader funcional em outra mídia.

> [!TIP]
> **Quer usar este instalador em uma SBC Amlogic (Banana Pi M2 Pro, Radxa Zero, Odroid C4/N2, Libre Computer Le Potato) com imagem de partição dupla?**
> Na maioria das SBCs sem SPI Flash dedicada, o wipe da eMMC apaga o U-Boot mainline — logo, o modo `Generic / Standard` sozinho deixaria a placa sem bootloader. Por padrão, o repositório não aceita PRs de perfis de SBCs (se quiser discutir um caso específico antes, use o **[GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions)**), mas o **[Capítulo 10 (Bônus) da Wiki](docs/pt-br/10-bonus-adding-sbcs.md)** documenta como extrair o `u-boot.bin` da própria imagem Armbian e montar um perfil `.conf` local *(procedimento teórico, ainda não testado em SBC física)*.

---

## 💻 Compatibilidade de Software e Ambientes Testados

Abaixo estão separados **o piso técnico real exigido pelo código e pelas flags dos utilitários** (o que determina desde qual geração do Debian/Ubuntu o instalador é compatível) e **os sistemas já validados em placa física**.

### Compatibilidade técnica do instalador com o Armbian (pelo código e ferramentas)

#### 1. Pisos mínimos de ferramentas exigidos pelo `armbian-install-amlogic.sh`

Inspeção direta de todas as construções Bash e flags de linha de comando invocadas pelo instalador principal:

| Ferramenta / Pacote | Versão mínima exigida | Recurso / flag do código que define o piso | Observação técnica |
| :--- | :--- | :--- | :--- |
| **`util-linux`** | **`>= 2.27`** | `findmnt --mountpoint` (guarda de desmontagem em `cleanup_mounts`); `fdisk -l` com colunas `Start / End / Sectors` (`>= 2.26`); `wipefs --all --force` (`>= 2.22.2`); `lsblk -p` (`>= 2.21`); `blockdev --flushbufs` | Recursos mais novos são detectados dinamicamente e **não** elevam o piso: coluna `MOUNTPOINTS` no `lsblk` (`>= 2.37`, com fallback para `MOUNTPOINT`), `blkdiscard --force` (`>= 2.36`) e `blkdiscard -z` (`>= 2.29`, ambos testados via `--help` com fallback para `dd`). |
| **`bash`** | **`>= 4.0`** | `mapfile`, transformação de caixa `${var^^}` / `${var,,}`, `compgen -G` e substituição de processo `< <(...)` | Não utiliza construções do Bash `4.3+` (`local -n`, `wait -n`) nem do `5.0+` (`EPOCHSECONDS`). |
| **`coreutils`** | **GNU `>= 8.20`** *(ou **`uutils >= 0.8.0`**)* | `dd status=none` (introduzido no GNU `8.20`), `iflag=count_bytes,skip_bytes,fullblock`, `oflag=direct,seek_bytes` e `conv=notrunc,nocreat,fsync`, além de `stat -c%s`, `readlink -f`, `date +%s.%N`, `sort -k1,1nr` e `od -An -tx1` | Compatível tanto com **GNU `coreutils`** quanto com **`uutils coreutils`** em Rust (Ubuntu 25.10 / 26.04+). `numfmt --to=iec-i` (`>= 8.21`) possui fallback interno em texto puro caso não esteja disponível. |
| **`rsync`** | **`>= 3.0.0`** | Flags `-A` (`--acls`) e `-X` (`--xattrs`) na cópia de `ROOTFS` | Presente em todas as distribuições modernas. |
| **`dialog`** | **`>= 1.2`** | `--no-tags`, `--extra-button`, `--colors` e `--defaultno` | Todas as bases compatíveis distribuem `dialog 1.3`. |
| **GNU `grep`** | Com PCRE (`-P`) | `grep -oP 'BOARD_NAME="\K[^"]+'` na leitura do menu de perfis | Padrão no pacote `grep` do Debian e Ubuntu (não compatível com `busybox grep`). |
| **`openssh-client`** *(opcional)* | **`>= 7.2`** | `ssh-keygen -A -f <prefix_path>` na regeneração das chaves SSH do host | Opcional: se ausente ou se falhar, o instalador restaura automaticamente as chaves originais sem abortar a instalação. |

*(Demais utilitários verificados pelo script — `awk` compatível tanto com `mawk` quanto `gawk`, `pv -n -s`, `partprobe`, `udevadm settle --timeout`, `mkfs.vfat -F 32 -n`, `mkfs.ext4 -F -q -L`, `pigz`/`gzip`, `cmp -s -n`, `dpkg-query` e `apt-get` — utilizam apenas opções clássicas anteriores aos pisos acima.)*

#### 2. Equivalência por base Debian / Ubuntu no Armbian

Cruzando os pisos acima com as versões oficiais dos pacotes de cada distribuição:

| Família | Compatível pelo código | Versões de pacotes nas releases de corte | Incompatível / Observações |
| :--- | :--- | :--- | :--- |
| **Debian** | **Debian 9 (*Stretch*) em diante** (`9`, `10`, `11`, `12`, `13`) | O Debian 9 já entrega `util-linux 2.29.2`, `bash 4.4`, `coreutils 8.26`, `rsync 3.1.2`, `dialog 1.3` e `openssh 7.4p1` (todos acima do piso). | **Debian 8 (*Jessie*) não é compatível** (`util-linux 2.25.2`, sem `findmnt --mountpoint`, e `openssh 6.7`). |
| **Ubuntu** | **Ubuntu 16.04 LTS (*Xenial*) e 18.04 LTS (*Bionic*) em diante** (`16.04`, `18.04`, `20.04`, `22.04`, `24.04`, `25.10`, `26.04`) | O Ubuntu 16.04 entrega `util-linux 2.27.1`, `bash 4.3`, `coreutils 8.25`, `rsync 3.1.1`, `dialog 1.3` e `openssh 7.2p2` (exatamente no piso); o **Ubuntu 18.04** já sobe para `util-linux 2.31.1`, `bash 4.4.18`, `coreutils 8.28` e `openssh 7.6p1`. | **Ubuntu 25.10 e 26.04 LTS (`uutils coreutils`):** essas releases substituem parte do GNU `coreutils` (`dd`, `stat`, `date`, `numfmt`, `od`, `sha256sum`, `sort`, `tr`, `readlink`) pelo `rust-coreutils` (`uutils >= 0.8.0`) — **compatibilidade validada em placa física no Ubuntu 26.04 LTS**. |

#### 3. Requisitos estruturais da imagem Armbian e adaptações entre gerações

- **Estrutura e arquitetura da imagem**: imagens Armbian `arm64` / `aarch64` (Minimal/CLI/Server ou Desktop `XFCE`/`GNOME`/`KDE`/`Cinnamon`) operando em **partição dupla MBR** (`p1` FAT32 `BOOT` em `/boot` + `p2` `ext4` `ROOTFS` em `/`) com `/boot/armbianEnv.txt` + `boot.scr` + scripts de [`amlogic-bootscripts-Armbian`](https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian) (incluindo ativação automática de `soc_fixup=gxl-` em SoCs `GXL`/`GXBB`). Imagens padrão em partição única `ext4` devem ser convertidas antes com o [`armbian-amlogic-image-repacker`](https://github.com/pedrohrigolin/armbian-amlogic-image-repacker) (`btrfs`/`f2fs`, GPT/UEFI na eMMC travada ou imagens sem `armbianEnv.txt` não são suportadas diretamente).
- **Adaptação transparente entre gerações antigas e novas do Armbian**:
  - Detecta `fdisk` por binário (incluso em `util-linux` no Ubuntu antigo vs. pacote separado no Debian 11+);
  - Desfaz fixações de MAC Ethernet nas **três gerações de rede do Armbian**: **NetworkManager** (`cloned-mac-address=`, 2018–2024+), **`systemd-networkd`** (`MACAddress=` em `[Link]`, 2021–2024) e **Netplan** (`/etc/netplan/20-eth-fixed-mac.yaml`, introduzido em junho de 2024), além de `armbianEnv.txt`;
  - Marca `INSTALLED=true` em `/etc/armbian-image-release`, respeita `/etc/default/armbian-motd` e guarda logs persistentes em `/var/lib/armbian-install-amlogic/logs/` (fora do `/var/log` em RAM do `armbian-ramlog`).

### Ambientes Armbian oficialmente testados em hardware real

Separadamente da compatibilidade técnica por código acima, os ambientes abaixo já foram **efetivamente executados e validados em placa física** (instalação completa + múltiplos ciclos de boot pela eMMC):

| Base do Sistema (*Userland*) | Série do Kernel Linux | Escopo validado no teste real |
| :--- | :--- | :--- |
| **Debian 13 (*Trixie*)** | **`6.18.x`** | *Userland* Debian moderno (`util-linux 2.41.x`, GNU `coreutils 9.7`, `systemd` atual) + kernel mainline `6.18.x`. |
| **Ubuntu 26.04 LTS (*Resolute*)** | **`6.18.x`** | *Userland* Ubuntu LTS com **`uutils coreutils`** (`rust-coreutils 0.8+`, `util-linux 2.41.x`) + kernel mainline `6.18.x`. |
| **Ubuntu 24.04 LTS (*Noble*)** | **`6.18.x`** | *Userland* Ubuntu LTS (`util-linux 2.39.3`, GNU `coreutils`, stack de rede moderna) + kernel mainline `6.18.x`. |
| **Ubuntu 20.04 LTS (*Focal*)** | **`6.18.x`** | *Userland* legado (`util-linux 2.34`, `bash 5.0`, GNU `coreutils 8.30`) combinado com kernel mainline `6.18.x`. |
| **Ubuntu 22.04 LTS (*Jammy*)** | **`5.15.x`** | *Userland* Ubuntu LTS intermediário (`util-linux 2.37.2`) operando sobre kernel LTS `5.15.x`. |

*(Demais bases compatíveis pelo código — como Ubuntu 16.04/18.04/25.10 e Debian 9/10/11/12 — atendem integralmente aos pisos de ferramentas verificados na subseção anterior, mas não passaram por bateria dedicada em placa física. Caso teste uma delas, compartilhe o relato em [GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions).)*

### Compatibilidade geral dos componentes (PC Host, Injetores e `tools/`)

| Componente | Onde executa (SO / Distro) | Pisos técnicos verificados no código |
| :--- | :--- | :--- |
| **`install-to-device.sh`** | **Qualquer distribuição Linux no PC** (`x86_64`, `aarch64`, etc. — Debian, Ubuntu, Fedora, Arch, openSUSE, Mint) | **`Bash >= 4.0`** (`declare -A`, `${var,,}`), **`util-linux >= 2.27`** (`findmnt --mountpoint`, `lsblk -s`/`-p`, `blkid`, `blockdev`, `fdisk`), **`coreutils`** (GNU `>= 8.20` ou `uutils >= 0.8.0`: `stat -f -c`, `readlink -f`, `sha256sum`), `dialog >= 1.2` e `pigz`/`gzip`. Não usa `apt` nem `grep -P`. **Exclusivo para Linux** (não roda nativamente em Windows/macOS). |
| **`install-to-image.sh`** | **Qualquer distribuição Linux no PC** (`x86_64`, `aarch64`, etc.) | **`Bash >= 4.0`** (`declare -A`, `${var,,}`), **`util-linux >= 2.21`** (`losetup -fP --show`, `blkid`, `fdisk`, `mountpoint`), **`coreutils`** (GNU `>= 8.20` ou `uutils >= 0.8.0`: `stat -f -c`, `od -An -tx1`, `sha256sum`), `dialog >= 1.2` e `pigz`/`gzip`. Não usa `apt` nem `grep -P`. **Exclusivo para Linux** *(em Windows/macOS, grave a imagem e use o `install-to-system.sh` na placa)*. |
| **`install-to-system.sh`** | Dentro do Armbian na placa (Debian 9+ / Ubuntu 16.04+) | **`Bash >= 4.0`** (`declare -A`, `${var,,}`), `dpkg-query` + `apt-get` (instala `dialog` automaticamente se faltar), **`coreutils`** (GNU `>= 8.20` ou `uutils >= 0.8.0`: `stat -f -c`, `sha256sum`) e `pigz`/`gzip`. |
| **`extras/`** (`motd-notice`, `installer-warning`, `.desktop`) | Dentro do Armbian (mídia viva ou sistema instalado) | `Bash`, `readlink -f`, `/usr/local/bin` antes de `/usr/bin` e `/usr/sbin` no `$PATH`, `/etc/update-motd.d/` e, para o atalho gráfico, ambiente desktop compatível com Freedesktop (`XFCE`, `GNOME`, `KDE`, `Cinnamon`). |
| **`tools/`** (`find_nonzero.py`, `scan_asset.py`, `clean_asset.sh`) | Qualquer distribuição Linux (PC ou placa) | **`Python >= 3.6`** (uso de *f-strings*; **100% biblioteca padrão** — `argparse`, `gzip`, `os`, `re`, `struct`, `sys`, `zlib`, zero pacotes `pip`), **`Bash >= 4.0`** e **`coreutils`** (GNU `>= 8.20` ou `uutils >= 0.8.0`: `dd` com `skip_bytes`, `count_bytes`, `seek_bytes`, `fullblock`, `status=none` e `stat -c%s`). |

### Outras distribuições Linux ARM (fora do Armbian)

O instalador **não suporta outras distribuições prontas de fábrica** porque acopla sua etapa final às convenções do Armbian (`/boot/armbianEnv.txt`, `/etc/armbian-image-release` e limpeza dos arquivos de fixação de MAC gerados pelo primeiro boot do Armbian). Outras distribuições baseadas em Debian 9+ ou Ubuntu 16.04+ que utilizem o mesmo layout (`BOOT` FAT32 + `ROOTFS` `ext4`) podem ser adaptadas a partir deste código por desenvolvedores experientes, ajustando a geração da configuração de boot (`extlinux.conf` / `uEnv.txt` no lugar de `armbianEnv.txt`) e validando os scripts do U-Boot correspondentes.

---

## 🔍 Contexto e Motivação

### Por que o instalador oficial do Armbian falha em partição dupla

As imagens oficiais distribuídas pelo **Armbian** utilizam uma **única partição `ext4`** contendo tanto `/boot` quanto o restante do sistema de arquivos raiz. Por outro lado, dispositivos Amlogic equipados com bootloader de fábrica — **especialmente TV Boxes originalmente embarcadas com Android** (SoCs `S905X`, `S905W`, `S905L`, `S905X2`, `S905Y2`, `S905X3`, `S905X4` e similares) — dependem da cadeia de scripts `aml_autoscript` / `s905_autoscript` / `emmc_autoscript` interpretada pelo U-Boot original do fabricante, que exige ler os arquivos de inicialização a partir de uma partição **FAT32** separada:

```text
Partição 1 (p1): BOOT   (FAT32, 512 MiB) → kernel (Image / uInitrd / uImage), dtb/, boot.scr, armbianEnv.txt, emmc_autoscript
Partição 2 (p2): ROOTFS (ext4, restante) → sistema de arquivos raiz Linux (/)
```

Quando uma imagem do Armbian é adaptada para essa estrutura de **duas partições**, surge um problema geral de compatibilidade: **o instalador oficial do Armbian (`armbian-install` / `nand-sata-install`) deixa de funcionar**. Como ele foi projetado assumindo layout de partição única, executá-lo recria o disco alvo sem a partição FAT32 `BOOT` separada (ou gera um `/etc/fstab` sem o ponto de montagem `/boot` em `vfat`), quebrando a inicialização.

Esse problema **não se restringe às TV Boxes com Android — ele afeta também as SBCs Amlogic** (como Banana Pi M2 Pro, Radxa Zero, Odroid C4/N2 e Le Potato). Embora essas SBCs rodem nativamente imagens Armbian padrão em partição única `ext4`, qualquer projeto ou distribuição derivada que utilize uma **imagem Armbian em partição dupla** (`FAT32 + ext4`) esbarra na mesma limitação do `armbian-install` oficial e precisa de um instalador capaz de criar, copiar e configurar os dois sistemas de arquivos separadamente.

### Por que criar duas partições não basta em bootloaders travados (O papel dos Assets)

Em uma TV Box Amlogic com bootloader de fábrica, limpar a eMMC e criar as partições `BOOT` (FAT32) e `ROOTFS` (`ext4`) **não é suficiente** para o sistema iniciar:

1. **O firmware original armazena estruturas vitais nos primeiros megabytes da área `user` da eMMC** (tipicamente entre `0` e `132 MiB`): uma cópia do bootloader (FIP), a tabela de partições proprietária da Amlogic (`EPT`/`MPT` e cópias do DTB dentro da região `reserved`) e a partição `env` onde ficam salvas as variáveis do U-Boot (incluindo o *multiboot* que ensina o aparelho a procurar `s905_autoscript` e `emmc_autoscript`).
2. **Durante a limpeza (wipe) ou o particionamento MBR da eMMC**, essas regiões são apagadas ou invalidadas.
3. **Cada geração de SoC e U-Boot de fábrica reage de um jeito diferente a essa limpeza**:
   - Em algumas placas (como a **HTV H8** com SoC SC2 / U-Boot `2019.01`), a BootROM carrega o bootloader de backup gravado em `boot0`/`boot1` e o U-Boot consegue ler o `env` em um endereço fixo de fallback (`116 MiB`) — bastando reinjetar o bloco de `8 MiB` de variáveis padronizadas (**Método 1 — `Envs Only`**);
   - Em placas com U-Boot `2015.01` (como **ATV A5**, **BTV B9** e **BTV E10**), o U-Boot **exige** a tabela proprietária Amlogic intacta para localizar o `env`, mas convive pacificamente com a MBR no setor `0` — sendo necessário reinjetar os primeiros `132 MiB` compactados via `ampart` e sanitizados de chaves do doador (**Método 2**);
   - Em outros firmwares `2019.01`, a simples presença de qualquer tabela Amlogic em `reserved` faz o U-Boot **ignorar a MBR e ocultar a partição FAT32** (`Unrecognized filesystem type`) — exigindo manter o bootloader na área `user` mas zerar integralmente a região `reserved` para forçar o fallback para a MBR (**Método 3**).

Os **assets** empacotados em `armbian-install-amlogic/assets/` encapsulam exatamente a solução validada para cada modelo — sempre com variáveis U-Boot padronizadas para boot mainline puro (sem resíduos do Android) e livres de dados individuais da placa doadora (`AMLSECURITY`, MAC Ethernet, número de série).

### Ecossistema de preparação da mídia Armbian

Este repositório atua como a etapa final de instalação no disco interno, trabalhando em conjunto com dois projetos complementares:

- [**`pedrohrigolin/armbian-amlogic-image-repacker`**](https://github.com/pedrohrigolin/armbian-amlogic-image-repacker) — utilitário automatizado que converte imagens oficiais padrão do Armbian (partição única `ext4`) para o formato de **partição dupla (`BOOT` FAT32 + `ROOTFS` `ext4`)** pronto para mídias USB/SD em dispositivos Amlogic;
- [**`pedrohrigolin/amlogic-bootscripts-Armbian`**](https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian) (branch `main`) — conjunto padronizado de scripts de inicialização (`aml_autoscript`, `s905_autoscript`, `emmc_autoscript`, `boot.scr` e `gxl-fixup.scr`) que habilita o *multiboot* limpo em SD, USB e eMMC.

---

## ✨ Funcionalidades e Garantias de Segurança (v2.0)

- **Pré-validação matemática e criptográfica (`validate_layout`)**: antes de apagar qualquer setor do disco de destino, o instalador confirma a existência do asset, testa a integridade do arquivo comprimido (`gzip -t`), valida o hash `ASSET_SHA256` diretamente sobre o fluxo descomprimido e verifica matematicamente que `(ASSET_OFFSET × 512) + tamanho_descomprimido ≤ LINUX_START_SECTOR × 512` — impedindo qualquer sobreposição entre o asset e a partição `BOOT`.
- **Lista estrita e inteligente de discos (`disk_skip_reason`)**: exibe apenas dispositivos de bloco elegíveis dos tipos `mmcblk<N>`, `sd<X>` e `nvme<N>n<M>` (onde `sd<X>` cobre discos **SATA**, drives USB e leitores de cartão). Ignora automaticamente — listando o motivo exato em `Skipped:` — partições físicas de boot da eMMC (`mmcblk*boot*`, `rpmb`), dispositivos virtuais (`loop`, `zram`, `nbd`, `dm-*`), o disco onde o sistema atual está rodando, leitores sem mídia, discos somente leitura, unidades com setor lógico diferente de `512` bytes (`4Kn`) e discos maiores que `2 TiB` (limite do formato MBR). Se o disco escolhido tiver partições montadas ou `swap` ativo, oferece desmontagem assistida e `swapoff` antes de iniciar.
- **Três modos de limpeza (wipe) com medição real de velocidade**:
  - **`Auto` (recomendado)**: utiliza descarte rápido via hardware (`blkdiscard -z` com garantia de zeros, ou `blkdiscard`) no disco inteiro sempre que o controlador suportar; quando não suportado, limpa o início e o fim com `dd`, mede a taxa real de escrita fora do cache inicial e só zera o restante do disco se ele tiver até `24 GiB` e o tempo estimado ficar em até `10 minutos` (discos de até `2 GiB` são sempre zerados por completo);
  - **`Full`**: limpa o disco inteiro (via descarte de hardware quando disponível, ou zerando cada byte via `dd`);
  - **`Partial`**: limpa apenas a região inicial — o maior valor entre `1 GiB` e o início da partição 1 (`LINUX_START_SECTOR × 512` bytes) — e os últimos `500 MiB` do disco (rápido em discos grandes, mantendo dados antigos fora dessas extremidades).
- **Clonagem segura em lote (identidade única para cada aparelho instalado)**: instalar dezenas de aparelhos a partir do mesmo pendrive não gera clones idênticos na rede:
  - **Reset de `machine-id`**: esvazia `/etc/machine-id` e converte `/var/lib/dbus/machine-id` em symlink para `/etc/machine-id` (sem seguir links no host), fazendo o `systemd` gerar um ID exclusivo no primeiro boot da eMMC (evitando duplicação de DHCP Client ID e de MAC derivado);
  - **Remoção cirúrgica de MACs fixados na mídia viva**: desfaz endereços MAC literais gravados pelo primeiro boot do Armbian no pendrive (`/etc/netplan/20-eth-fixed-mac.yaml`, `cloned-mac-address` em perfis do NetworkManager, `MACAddress=` na seção `[Link]` de `/etc/systemd/network/*.network` e linhas `ethaddr=`/`eth1addr=` em `armbianEnv.txt`), verifica `MACAddressPolicy=persistent` em `99-default.link` e registra no log a origem real do MAC da placa (`sysfs` / `addr_assign_type`);
  - **Regeneração das chaves SSH do host**: gera um novo par de chaves `/etc/ssh/ssh_host_*` exclusivo para o aparelho instalado via `ssh-keygen -A` (com backup temporário e rollback automático caso a geração falhe, sem tocar em chaves de usuário como `authorized_keys`);
  - **Marcação de sistema instalado**: grava `INSTALLED=true` em `/etc/armbian-image-release`.
- **Resolução resiliente de dependências**: instala automaticamente pacotes ausentes via `apt-get` com timeout curto (`30s` HTTP/HTTPS e `1` tentativa extra, evitando travamentos longos em redes sem internet), prioriza `pigz` (descompressão paralela) com fallback testado para `gzip` e verifica todos os binários exigidos no `$PATH` antes de adquirir o lock.
- **Robustez de terminal e desmontagem garantida**: janelas `dialog` dimensionadas dinamicamente com clamp ao tamanho real do terminal (`dialog_size`, funcional inclusive em console serial UART `80x24`), trava atômica de instância única (`flock`), tratamento de sinais (`SIGINT`/`SIGTERM`/`SIGHUP`) preservando o código de saída e rotina `cleanup_mounts` auditada com `findmnt` antes de remover diretórios temporários.

---

## 🧩 Detalhamento dos Injetores e Extras Opcionais

### Comparativo técnico dos três injetores

| Característica | `install-to-device.sh` | `install-to-image.sh` | `install-to-system.sh` |
| :--- | :--- | :--- | :--- |
| **Alvo da injeção** | Mídia já gravada (`/dev/sdX`, `/dev/mmcblkX`, `/dev/nvmeXnY`) | Arquivo `.img` bruto via `losetup -fP` | Sistema Armbian em execução (`/`) |
| **Ambiente de execução** | Qualquer distribuição Linux no PC | Qualquer distribuição Linux no PC | Debian/Ubuntu/Armbian rodando na placa |
| **Dependências verificadas** | `awk`, `blkid`, `blockdev`, `clear`, `dialog`, `fdisk`, `find`, `findmnt`, `lsblk`, `mount`, `mountpoint`, `readlink`, `sed`, `sha256sum`, `stat`, `sync`, `tput`, `tr`, `umount`, `pigz`/`gzip` | `awk`, `blkid`, `clear`, `dialog`, `fdisk`, `find`, `losetup`, `mount`, `mountpoint`, `sha256sum`, `stat`, `sync`, `tput`, `umount`, `pigz`/`gzip` | Instala `dialog` automaticamente via `apt-get` se ausente; exige `pigz`/`gzip` e `sha256sum` |
| **Validações de escrita** | Espaço livre na `ROOTFS` da mídia + `ASSET_SHA256` na origem e após gravação (com rollback automático) | Espaço livre na `ROOTFS` da imagem + `ASSET_SHA256` na origem e após gravação (com rollback) | Espaço livre em `/` + `ASSET_SHA256` na origem e após gravação (com rollback) |

*(Nos três injetores, qualquer perfil que possua `ASSET_SHA256` preenchido tem o fluxo descomprimido validado tanto no repositório local quanto no arquivo final gravado no destino — seja `.img.gz` ou `.img`. Em caso de divergência ou falha de escrita, o par `.conf` + asset daquele perfil é removido automaticamente para nunca deixar um perfil quebrado na mídia.)*

### Formato do asset na injeção: `.img.gz` ou `.img`?

Ao selecionar perfis que possuem asset, o injetor pergunta em qual formato você deseja armazená-los dentro da mídia:

- **`Compressed (.img.gz)` (recomendado na quase totalidade dos casos)**: reduz um dump de `132 MiB` para poucos megabytes (economia típica superior a 90%), permitindo carregar todos os perfis do repositório no mesmo pendrive/SD sem desperdiçar espaço. Durante a instalação na eMMC, o `armbian-install-amlogic` descomprime o stream em tempo real via `pigz` (ou `gzip`) direto para o `dd`, com impacto de tempo imperceptível na prática.
- **`Uncompressed (.img)`**: grava o binário já expandido (`8 MiB` no Método 1 ou `132 MiB` nos Métodos 2 e 3) dentro de `/etc/armbian-install-amlogic/assets/`. Útil apenas em cenários específicos de teste ou caso se deseje eliminar qualquer processamento de descompressão na placa alvo, exigindo atenção ao espaço livre da partição raiz da mídia.

### Extras opcionais (`extras/`)

Os componentes da pasta `extras/` são os únicos arquivos instalados fora de `/usr/bin/armbian-install-amlogic` e `/etc/armbian-install-amlogic/`. Por isso, os três injetores exibem uma tela dedicada (**`Extras`**) antes da confirmação final:

- **Aviso no login (`extras/motd-notice`)**: instalado em `/etc/update-motd.d/36-armbian-install-amlogic`, exibe um lembrete no terminal indicando `sudo armbian-install-amlogic` enquanto o sistema roda pela mídia externa. **Silencia-se automaticamente** no sistema instalado assim que `INSTALLED=true` é gravado em `/etc/armbian-image-release` (e pode ser silenciado manualmente na mídia adicionando `armbian-install-amlogic` a `MOTD_DISABLE` em `/etc/default/armbian-motd`).
- **Wrapper de aviso para o instalador oficial (`extras/installer-warning`)**: instalado em `/usr/local/bin/armbian-install` e `/usr/local/bin/nand-sata-install` (apenas para os nomes que existirem no sistema alvo). Como `/usr/local/bin` precede `/usr/bin` e `/usr/sbin` no `$PATH`, os binários originais do Armbian permanecem intactos e atualizações de pacotes via `apt` não desfazem a proteção. Ao executar `armbian-install` sem argumentos em um terminal interativo, exibe um alerta recomendando `sudo armbian-install-amlogic` (com `Exit` por padrão e fallback em modo texto caso `dialog` não esteja disponível); chamadas não-interativas ou com parâmetros passam direto ao binário original.
  - *Limitação conhecida:* o novo módulo interno de armazenamento do `armbian-config` executa sua rotina própria sem invocar `/usr/local/bin/armbian-install`, portanto não é interceptado por este wrapper — o aviso exibido no login (`motd-notice`) atua como mitigação para orientar o usuário logo ao abrir a sessão.
- **Atalho no menu de aplicativos (`extras/armbian-install-amlogic.desktop` + `.svg`)**: instalado em `/usr/share/applications/` e `/usr/share/icons/hicolor/scalable/apps/`, adiciona o lançador **Instalar Sistema** / **Install System** em ambientes gráficos (XFCE, GNOME, KDE, Cinnamon), abrindo `sudo /usr/bin/armbian-install-amlogic` em terminal dedicado.

**Comportamento da pergunta e remoção manual:**
- Na tela `Extras`, **`Install`** é a opção padrão; escolher **`Skip`** apenas deixa de instalar as extras na execução atual (**não** apaga extras já instaladas em uma injeção anterior); pressionar **`ESC`** cancela toda a injeção imediatamente sem modificar nada no destino. Nos caminhos compartilhados com o sistema (`/usr/local/bin/{armbian-install,nand-sata-install}` e `/etc/update-motd.d/36-armbian-install-amlogic`), o injetor confere um marcador interno próprio antes de sobrescrever, garantindo que scripts pré-existentes de terceiros nunca sejam substituídos (já o `.desktop` e o `.svg` usam nomes exclusivos do projeto).
- Para remover manualmente todas as extras de um sistema ou imagem, basta apagar os cinco caminhos:
  ```bash
  sudo rm -f \
    /usr/local/bin/armbian-install \
    /usr/local/bin/nand-sata-install \
    /etc/update-motd.d/36-armbian-install-amlogic \
    /usr/share/applications/armbian-install-amlogic.desktop \
    /usr/share/icons/hicolor/scalable/apps/armbian-install-amlogic.svg
  ```

---

## 🔧 Arquitetura Interna, Estrutura de Arquivos e Pipeline

### Estrutura do repositório e caminhos instalados

```text
<repositório>/
├── armbian-install-amlogic.sh          → instalado em /usr/bin/armbian-install-amlogic
├── install-to-device.sh                # Injetor para pendrive/SD já gravado (PC Linux)
├── install-to-image.sh                 # Injetor para arquivo .img bruto (PC Linux)
├── install-to-system.sh                # Injetor para Armbian já em execução
├── armbian-install-amlogic/
│   ├── profiles/*.conf                 → copiados para /etc/armbian-install-amlogic/profiles/
│   └── assets/*.img.gz                 → copiados para /etc/armbian-install-amlogic/assets/
├── extras/
│   ├── motd-notice                     → /etc/update-motd.d/36-armbian-install-amlogic
│   ├── installer-warning               → /usr/local/bin/{armbian-install,nand-sata-install}
│   ├── armbian-install-amlogic.desktop → /usr/share/applications/
│   └── armbian-install-amlogic.svg     → /usr/share/icons/hicolor/scalable/apps/
├── tools/                              # Utilitários de bancada para engenharia de assets
│   ├── find_nonzero.py                 # Mapeia setores não-zero após wipe (Método 1)
│   ├── clean_asset.sh                  # Sanitização segura (keys, reserved, env, sector0)
│   └── scan_asset.py                   # Auditoria estática read-only + --dump-env
├── docs/
│   ├── pt-br/                          # Wiki Técnica completa em Português (11 documentos: índice + Caps. 01–10)
│   ├── en/                             # Wiki Técnica completa em Inglês (11 documentos: índice + Caps. 01–10)
│   └── images/                         # Fotos reais de pontos UART nos PCBs
├── CONTRIBUTING.md / CONTRIBUTING.en.md
├── LICENSE                             # GNU GPL-2.0-or-later
├── VERSION                             # Versão SemVer canônica (sincronizada pelo CI com os 4 scripts)
└── README.md / README.en.md
```

### Anatomia dos arquivos de perfil (`.conf`)

Cada perfil em `armbian-install-amlogic/profiles/<identificador>.conf` declara seis variáveis `CHAVE=VALOR`:

| Variável | Exemplo | Função no instalador |
| :--- | :--- | :--- |
| `BOARD_NAME` | `"ATV A5 (S905X3)"` | Nome exibido no menu de seleção e no resumo `CRITICAL WARNING` (perfis do Método 1 trazem o sufixo `(Envs Only)`). |
| `AUTHOR` | `"Pedro Rigolin"` | Identificação de quem extraiu e validou o perfil em hardware real. |
| `ASSET_OFFSET` | `0` ou `237568` | Deslocamento inicial de gravação do asset no disco alvo, em **setores de `512` bytes** (`0` nos Métodos 2 e 3; setor do `env` no Método 1). |
| `LINUX_START_SECTOR` | `278528` (`136 MiB`) | Setor inicial da Partição 1 (`BOOT`), calculado com margem mínima de `+4 MiB` após o fim do asset e piso de `262144` setores (`128 MiB`). |
| `ASSET_FILE` | `"/etc/armbian-install-amlogic/assets/uboot_atv_a5.img"` | Caminho base `.img` do asset no sistema instalado — o instalador resolve automaticamente `.img` ou `.img.gz` de forma transparente. |
| `ASSET_SHA256` | `"a3f5..."` (64 hex) | Hash SHA-256 calculado sobre o asset **descomprimido (`.img`)**; verificado nos injetores e antes do wipe (vazio `""` apenas em testes locais de bancada). |

### Layout MBR criado no disco de destino

A sequência exata na Fase 1 (`wipe → wipefs → injeção do asset → fdisk`) produz o seguinte mapa de setores em discos `GXL` e posteriores:

```text
Setor 0 (bytes 0..511)
  └─ Tabela de partições DOS/MBR criada pelo fdisk (o + w)
       │
Setor ASSET_OFFSET .. fim do asset
  ├─ Métodos 2 e 3: gravado a partir do setor 0 (ASSET_OFFSET=0); o setor 0 do asset vem zerado
  │                 por higiene e depois recebe a MBR do fdisk, de modo que o bootloader começa
  │                 efetivamente no setor 1 (0x200)
  ├─ Método 1 (Envs Only): gravado diretamente no setor do env (ex.: setor 237568 = 116 MiB)
  └─ Generic / Standard: nenhum asset gravado (região permanece limpa após o wipe)
       │
       ▼  (margem mínima de +4 MiB após o fim do asset; piso mínimo de 262144 setores = 128 MiB)
Setor LINUX_START_SECTOR (ex.: 262144 = 128 MiB no Método 1; 278528 = 136 MiB nos Métodos 2/3/Genérico)
  ├─ Partição 1 (p1): BOOT   — FAT32 (tipo 0x0c, bootável), 512 MiB (1048576 setores), label BOOT
  └─ Partição 2 (p2): ROOTFS — ext4  (tipo 0x83), todo o espaço restante do disco, label ROOTFS
```

### Fluxo interno detalhado do `armbian-install-amlogic.sh`

```mermaid
flowchart TD
    A["Início (root + cd /)"] --> B["Dependências via apt + checagem de binários no PATH + flock"]
    B --> C["Menus dialog: Disco Alvo → Perfil (.conf ou Generic / Standard) → Modo de Wipe"]
    C --> D["Pré-validação (validate_layout): limites em setores, gzip -t e ASSET_SHA256"]
    D --> E["Confirmação CRITICAL WARNING + desmontagem/swapoff assistidos"]
    E --> F["Fase 1: Wipe (Auto / Full / Partial) → wipefs -a → Injeção do Asset → fdisk MBR + verificação"]
    F --> G["Fase 2: Formatação mkfs.vfat (BOOT) e mkfs.ext4 (ROOTFS)"]
    G --> H["Fase 3: Montagem e cópia rsync + pv de BOOT e ROOTFS"]
    H --> I["Fase 4: Novos UUIDs em armbianEnv.txt (ou menu DTB) e /etc/fstab"]
    I --> J["Fase 4 (cont.): reset machine-id, limpeza de MACs fixos, novas chaves SSH e INSTALLED=true"]
    J --> K["Fase 5: sync, cleanup_mounts (findmnt), log persistente e opção de desligar"]
```

Resumo técnico de cada etapa executada pelo script (seguindo a numeração exata registrada nos logs):
1. **Inicialização, dependências e seleções**: posiciona o diretório de trabalho em `/` (evitando manter pontos de montagem ocupados), instala pacotes faltantes via `apt-get` (`pv`, `ncurses-bin`, `dialog`, `dosfstools`, `e2fsprogs`, `util-linux`, `fdisk`, `parted`, `rsync`, `udev` e `pigz`/`gzip`), valida todos os executáveis no `$PATH`, adquire trava exclusiva em `/tmp/armbian-install-amlogic.lock`, filtra discos elegíveis, carrega o perfil escolhido e executa `validate_layout` antes da confirmação final.
2. **Fase 1 (`DISK WIPE & PARTITIONING`)**: executa o modo de wipe escolhido seguido de `wipefs -a`; injeta o asset em `bs=512 seek="$ASSET_OFFSET" conv=notrunc,nocreat` (via pipe `pigz -dc`/`gzip -dc` quando comprimido); cria a tabela **DOS/MBR** com `fdisk`, notifica o kernel (`partprobe` + `udevadm settle`) e confere se os setores iniciais e tamanhos relidos batem exatamente com o layout calculado.
3. **Fase 2 (`FORMATTING`)**: formata a partição 1 em FAT32 (`mkfs.vfat -F 32 -n BOOT`) e a partição 2 em `ext4` (`mkfs.ext4 -L ROOTFS`).
4. **Fase 3 (`MOUNTING & COPYING`)**: monta origem e destino em diretório temporário isolado e copia `BOOT` (`rsync -rtHL` compatível com FAT32) e `ROOTFS` (`rsync -aAX` preservando permissões, ACLs e atributos estendidos com barra de progresso `pv`), excluindo pseudo-sistemas de arquivos (`/dev`, `/proc`, `/sys`, `/run`, `/tmp`, `/mnt`, `/media`) e artefatos temporários.
5. **Fase 4 (`CONFIGURATION & UUIDs`)**: lê os novos UUIDs com `blkid`; atualiza `rootdev=UUID=...` e `rootfstype=ext4` em `/boot/armbianEnv.txt` (ou abre um menu interativo de seleção de `.dtb` e gera um `armbianEnv.txt` completo com detecção automática de `soc_fixup=gxl-` se o arquivo não existir na origem); gera `/etc/fstab` (`noatime,commit=120,errors=remount-ro` na raiz `ext4` e `umask=0077` em `/boot`); marca `INSTALLED=true`; zera `/etc/machine-id` + ajusta `/var/lib/dbus/machine-id`; remove fixações herdadas de MAC Ethernet e regenera as chaves SSH do host.
6. **Fase 5 (`FINALIZATION`)**: força `sync`, desmonta todas as partições verificando com `findmnt` em `cleanup_mounts`, arquiva a cópia persistente do log em `/var/lib/armbian-install-amlogic/logs/` (mantendo as últimas `10` execuções) e oferece `poweroff` imediato para remoção segura do pendrive/SD.

---

## 📚 Documentação Técnica (Wiki) e Novos Dispositivos

Quer entender em profundidade como a BootROM Amlogic inicializa pela eMMC ou criar suporte para uma placa que ainda não possui perfil? A **[Wiki Técnica em Português (`docs/pt-br/`)](docs/pt-br/README.md)** documenta toda a engenharia reversa e de bancada em **11 documentos (índice + 10 capítulos)**, com espelho completo em **[Inglês em `docs/en/`](docs/en/README.md)**:

- **Fundamentos e Preparação de Bancada (`01` a `04`)**: arquitetura `user → boot0 → boot1`, coexistência entre MBR no setor `0` e bootloader no setor `1` (cabeçalho `@AML`, caso empírico SC2 e previsão para `GXBB`), soldagem e diagnóstico UART `3.3V` (CP2102, fotos reais de PCBs e `picocom-launcher`), os 4 backups obrigatórios + opções de recuperação e o Passo 0 (`aml_autoscript` oficial da branch `main`).
- **Três Métodos de Extração (`05` a `07`)**: **Método 1 (`Envs Only`)** com mapeamento via `tools/find_nonzero.py`, **Método 2 (`ampart --mode dclone` + remoção de chaves `AMLSECURITY`)** e **Método 3 (`reserved` zerada)** para firmwares em que a tabela proprietária oculta a partição FAT32.
- **Perfil, Auditoria, Testes e Bônus SBC (`08` a `10`)**: montagem do `.conf` linha por linha (ciclo rápido com `ASSET_SHA256=""` e fechamento definitivo com `gzip -9`), sanitização com `tools/clean_asset.sh` (`keys`, `reserved`, `env`, `sector0`), auditoria estática com `tools/scan_asset.py --dump-env`, protocolo de validação de 3 reboots em hardware real e guia teórico bônus para **SBCs Amlogic** em partição dupla.

**Por onde começar na Wiki:**
- Para **portar uma TV Box / placa com bootloader de fábrica**, siga a trilha prática **`02 → 03 → 04 → método (05, 06 ou 07) → 08 → 09`**, mantendo o **[Capítulo 01](docs/pt-br/01-boot-and-layout.md)** como referência arquitetural.
- Para **usar localmente em uma SBC Amlogic com imagem de partição dupla**, vá direto ao **[Capítulo 10 (Bônus)](docs/pt-br/10-bonus-adding-sbcs.md)** *(procedimento teórico, ainda não testado em SBC física)*.
- Antes de abrir um Pull Request com um novo perfil, correção ou melhoria, leia o **[Guia de Contribuição (`CONTRIBUTING.md`)](CONTRIBUTING.md)**.

---

## 🩺 Logs, Diagnóstico e Solução de Problemas

### Onde ficam os logs

Para consultar a versão exata instalada na mídia ou no repositório a qualquer momento (sem precisar de `sudo`), execute `armbian-install-amlogic --version` (ou `./install-to-*.sh --version`, além de `--help`). A versão também aparece no cabeçalho superior (`--backtitle`) de todas as telas `dialog` e na primeira linha de cada arquivo de log abaixo:

| Componente | Caminho do arquivo de log | Observação |
| :--- | :--- | :--- |
| **Instalador principal (sessão atual)** | `/tmp/armbian-install-amlogic.log` | Registra variáveis de estado, discos ignorados, saída do `fdisk`, `rsync`, UUIDs e diagnóstico de MAC/SSH. |
| **Instalador principal (histórico persistente)** | `/var/lib/armbian-install-amlogic/logs/` | Criado assim que o instalador confirma o início das escritas (mantém as últimas `10` execuções; armazenado fora de `/var/log` para sobreviver ao `armbian-ramlog`). |
| **`install-to-system.sh`** | `/tmp/armbian-install-amlogic-installer.log` | Log detalhado da injeção em sistema Armbian em execução. |
| **`install-to-device.sh`** | `/tmp/armbian-install-amlogic-device-installer.log` | Log detalhado da injeção direta em pendrive/cartão SD no PC. |
| **`install-to-image.sh`** | `/tmp/armbian-install-amlogic-image-installer.log` | Log detalhado da injeção em arquivo `.img` via loop device. |

### Solução rápida de problemas comuns

| Problema observado | Causa mais provável | Como resolver |
| :--- | :--- | :--- |
| `CRITICAL ERROR: command(s) not found` logo ao iniciar | Sessão root aberta com `su` (sem o hífen `-`), deixando `/sbin` e `/usr/sbin` fora do `$PATH` | Execute sempre com `sudo armbian-install-amlogic` (ou abra o shell root com `su -`). |
| Meu disco de destino não aparece no menu (aparece em `Skipped:`) | Disco é a mídia atual do sistema, está somente leitura, sem mídia, usa setores `4Kn` (≠ `512 B`) ou excede `2 TiB` | Leia o motivo exato listado ao lado do disco em `Skipped:`; em cartões SD confira a trava física `Lock`, e na eMMC selecione o dispositivo principal `/dev/mmcblkX` (nunca `boot0`/`boot1`). |
| Meu modelo de aparelho não aparece na lista de perfis | Ainda não há perfil validado para esse modelo (ou ele não foi marcado durante a Etapa 1 de injeção) | Confira [Dispositivos Suportados](#-dispositivos-suportados-e-modos-de-operação). Se o perfil existir, rode o injetor novamente marcando-o; se for um modelo novo, siga a [Wiki Técnica](docs/pt-br/README.md) ou abra um tópico em [GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions). |
| `Pre-flight validation failed` / `SHA-256 mismatch` | Arquivo `.img.gz` corrompido na mídia, asset modificado sem atualizar o `.conf` ou hash gerado sobre `.img.gz` em vez do `.img` | Baixe novamente o repositório ou reinjete o perfil com um dos scripts `install-to-*.sh`; se estiver criando um perfil próprio, confira o [Capítulo 08 §6](docs/pt-br/08-profile-configuration.md#6-ciclo-prático-teste-de-bancada-asset_sha256-vs-fechamento-definitivo). |
| Injetor aborta acusando falta de espaço livre | Partição `ROOTFS` da imagem ou pendrive ainda não expandida / sem espaço suficiente para assets descomprimidos | Escolha o formato **`Compressed (.img.gz)`** e selecione apenas os perfis necessários (ou inicie o pendrive uma vez para o Armbian expandir a `ROOTFS`). |
| Aparelho não inicia pela eMMC após instalar com `Generic / Standard` | Placa possui bootloader de fábrica travado que perdeu o ambiente `env` ou a tabela inicial durante o wipe | Inicie pelo pendrive/SD e reinstale selecionando o perfil do seu modelo (ou extraia um perfil dedicado pela [Wiki Técnica](docs/pt-br/README.md)). |
| Rodei o `armbian-install` oficial por engano e o aparelho perdeu o boot | O instalador padrão do Armbian recria o disco em partição única `ext4`, removendo a partição FAT32 `BOOT` | Inicie novamente pelo pendrive/SD e execute `sudo armbian-install-amlogic` (instale as extras na Etapa 1 para ativar o aviso `extras/installer-warning`). |
| Instalação interrompida no meio ou aparelho não inicia nem pela eMMC | Gravação incompleta na eMMC ou bootloader na área `user` corrompido | Conecte o pendrive/SD do Armbian, inicie por ele e execute o instalador novamente. Caso nem o pendrive inicie, consulte os procedimentos de resgate no **[Capítulo 03 §4 da Wiki](docs/pt-br/03-preparation-and-backups.md#4-opções-de-recuperação-conheça-antes-de-começar)**. |

Encontrou um bug ou está trabalhando no suporte a um novo dispositivo? Anexe os logs correspondentes em **[GitHub Issues](https://github.com/pedrohrigolin/armbian-install-amlogic/issues)** (para relatos de bug) ou abra uma conversa em **[GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions)** (para dúvidas, testes de novos lotes/revisões e engenharia de novos perfis).

---

## ❓ Perguntas Frequentes (FAQ)

- **Dá para voltar ao Android original depois de instalar o Armbian na eMMC?**
  Apenas se você tiver feito os backups brutos da eMMC antes de ativar o *multiboot* e antes de instalar ([Capítulo 03 §4.1](docs/pt-br/03-preparation-and-backups.md#4-opções-de-recuperação-conheça-antes-de-começar)) ou se possuir a imagem completa de fábrica (*stock ROM* no formato Amlogic) compatível com a revisão exata da sua placa para gravação via *USB Burning Tool* ([Capítulo 03 §4.2](docs/pt-br/03-preparation-and-backups.md#4-opções-de-recuperação-conheça-antes-de-começar)). Sem um desses dois recursos, não há como restaurar o Android apagado.
- **Posso usar o mesmo pendrive para instalar o Armbian em vários aparelhos?**
  Sim — esse é um dos casos de uso principais do projeto. Durante a Etapa 1 você pode injetar vários perfis de modelos diferentes na mesma mídia, e a cada execução na Etapa 2 o instalador zera o `/etc/machine-id`, remove fixações herdadas de endereço MAC e regenera as chaves SSH do host, garantindo que cada aparelho instalado tenha identidade própria na rede.
- **Preciso abrir o aparelho e soldar adaptador serial UART para usar o instalador?**
  **Não** para instalar o Armbian em modelos que já possuem perfil suportado (desde que você já consiga iniciar a mídia externa ativando o *multiboot* pelo botão de *recovery*). A conexão UART `3.3V` ([Capítulo 02](docs/pt-br/02-uart-and-serial.md)) só é obrigatória para engenheiros/contribuidores que vão extrair, auditar e validar o perfil de um modelo novo (ou diagnosticar placas onde o botão de *recovery* não atua).
- **Posso instalar o Armbian em um SSD SATA, NVMe ou outro drive USB mantendo a eMMC sem o sistema?**
  Sim: o menu de discos aceita `sd<X>` (SATA/USB) e `nvme<N>n<M>`, normalmente em conjunto com o modo `Generic / Standard` para não gravar assets de eMMC no disco externo. Tenha em mente, porém, que a BootROM Amlogic sempre inicia a leitura do bootloader pela ordem física de boot da placa (eMMC / SPI / SD), portanto o bootloader já presente na placa precisa estar com o *multiboot* ativo e ser capaz de localizar a partição `BOOT` na interface escolhida.
- **O asset do perfil já inclui o DTB do Linux, ou posso extrair o DTB de fábrica da eMMC/Android para usar no `armbianEnv.txt`?**
  **Não** para ambos — são dois DTBs completamente distintos e incompatíveis. O DTB presente na região `reserved` da eMMC (`40 MiB`, preservado apenas nos assets do Método 2 e zerado nos Métodos 1 e 3) é uma árvore proprietária *vendor* feita para o U-Boot de fábrica e para o kernel Android antigo; o kernel Linux mainline (`6.x`) do Armbian nunca o utiliza e não inicia com ele. O DTB do Armbian vem sempre dos arquivos `.dtb` mainline da própria imagem em `/boot/dtb/` (partição FAT32 `BOOT`), selecionado via `fdtfile=` em `/boot/armbianEnv.txt` ([Capítulo 01 §3 da Wiki](docs/pt-br/01-boot-and-layout.md#dtb-de-fábrica-na-reserved-asset--u-boot-vs-dtb-do-linux-mainline-bootdtb)).

---

## 🙏 Agradecimentos

Agradecimento especial à **Receita Federal**, ao **IFSP — Campus Salto** e ao **[Projeto TVBox](https://github.com/projetotvbox)** por disponibilizarem os equipamentos, cederem empréstimos e proporcionarem a oportunidade de desenvolver este projeto.

Referências técnicas importantes estudadas ou utilizadas ao longo do desenvolvimento:
- **[Armbian](https://www.armbian.com/)** — sistema base, infraestrutura `armbianEnv.txt` e convenções de imagem;
- **[7Ji/ampart](https://github.com/7Ji/ampart)** — ferramenta e documentação técnica sobre o particionamento proprietário Amlogic (`EPT`/`MPT`/`DTB`);
- **[Das U-Boot — Amlogic Boot Flow](https://docs.u-boot.org/en/latest/board/amlogic/boot-flow.html)** — documentação pública da ordem de busca de boot e formato de cabeçalhos Amlogic;
- **[ophub/amlogic-s9xxx-armbian](https://github.com/ophub/amlogic-s9xxx-armbian)** e **[unifreq/openwrt_packit](https://github.com/unifreq/openwrt_packit)** — estudados como referências iniciais do ecossistema Amlogic.

---

## 📄 Licença e Aviso Legal

Os scripts do instalador, injetores, utilitários (`tools/`), configurações de perfis (`.conf`), componentes em `extras/` e toda a documentação deste repositório são distribuídos sob a licença **GNU General Public License v2.0 or later (`GPL-2.0-or-later`)** — consulte o texto integral em [LICENSE](LICENSE).

*(Nota de escopo: os binários de bootloader contidos nos assets em `armbian-install-amlogic/assets/*.img.gz` permanecem regidos pelas licenças de seus respectivos detentores originais, incluindo código Das U-Boot sob GPL-2.0+ e blobs proprietários de inicialização da Amlogic.)*

**Aviso legal:** Este software executa operações destrutivas de baixo nível diretamente em dispositivos de armazenamento (limpeza de setores, regravação de área de boot, particionamento e formatação). Uso incorreto, interrupção de energia ou seleção equivocada de disco/perfil pode resultar em perda irreversível de dados ou falha de inicialização (*brick*). Mantenha backups completos antes de operar sobre qualquer hardware e confira atentamente o resumo exibido antes de confirmar a instalação. O software é fornecido "no estado em que se encontra", sem garantias de qualquer natureza, sendo o uso de inteira responsabilidade do usuário.
