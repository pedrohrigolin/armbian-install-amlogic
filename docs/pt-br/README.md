# Documentação Técnica — Extração e Engenharia de Assets

> **Language / Idioma:** [English](../en/README.md) | **[🟢 Português]**

Bem-vindo à documentação técnica de extração, limpeza e validação de **assets** do `armbian-install-amlogic`.

Esta base de conhecimento documenta a cadeia de inicialização de SoCs Amlogic em armazenamento interno (eMMC), o layout de setores e partições proprietárias, e os três procedimentos de extração usados para adicionar suporte a novos dispositivos no instalador. Para instruções de uso cotidiano do instalador, consulte o [README principal](../../README.md). Para o formato do perfil e o checklist de envio de pull request, consulte o [CONTRIBUTING](../../CONTRIBUTING.md).

> [!WARNING]
> **Operação de baixo nível — risco real de inutilizar a placa (*hard brick*).** As etapas de preparação gravam diretamente na eMMC e alteram a tabela de partições proprietária: o Android original deixará de iniciar e qualquer erro de dispositivo (`of=`), offset ou intervenção física **pode inutilizar o hardware de forma irreversível**. Esse risco **cai drasticamente** se você ler os Capítulos 02 a 04 e o capítulo do método escolhido antes de começar (usando o Capítulo 01 como referência), verificar previamente seus recursos de resgate e executar **todos os backups do [Capítulo 03](03-preparation-and-backups.md)** antes da primeira escrita — mantendo um caminho de recuperação viável na grande maioria dos cenários. Prossiga por sua conta e risco e revise cada comando antes de executar.

---

> [!TIP]
> **Usando uma SBC Amlogic (ex.: Banana Pi M2 Pro, Radxa Zero, Odroid C4/N2, Le Potato) com imagem de partição dupla?**
> Os Capítulos 01 a 09 são voltados a dispositivos comerciais originalmente embarcados com Android e bootloader travado. Para SBCs com U-Boot mainline do próprio Armbian, pule direto para o [**Capítulo 10 (Bônus) — Adicionando SBCs Amlogic em Imagens de Partição Dupla (Guia Teórico)**](10-bonus-adding-sbcs.md).

## Capítulos da Wiki

| Cap. | Documento | Conteúdo |
| :--- | :--- | :--- |
| **01** | [Arquitetura de Boot, Layout da eMMC e Contrato do Asset](01-boot-and-layout.md) | Cadeia de boot (`user` → `boot0` → `boot1`), coexistência entre MBR (setor 0) e bootloader (setor 1, header `@AML` vs caso empírico da HTV H8), estrutura da partição `reserved` (`MPT`, `AMLSECURITY`, DTB de fábrica vs. DTB do Linux mainline em `/boot/dtb/`), contrato das 6 regras e fórmulas de `ASSET_OFFSET` e `LINUX_START_SECTOR`. |
| **02** | [Conexão UART / Console Serial](02-uart-and-serial.md) | Adaptadores USB-TTL `3.3V` (CP2102), identificação dos 3 formatos de pinos no PCB (com fotos e teste no multímetro), ligação cruzada sem `VCC`, velocidades (`115200`/`921600`), comandos de terminal com log (`picocom`, `picocom-launcher`, `tio`, `minicom`, `screen`) e diagnóstico da serial. |
| **03** | [Preparação, Backups e Opções de Recuperação](03-preparation-and-backups.md) | Ferramentas necessárias (`ampart`, `tools/`), backups obrigatórios (`user`, `boot0`, `boot1`, `reserved`) e **opções de recuperação** (`dd`, `boot0`, modo *maskrom* e as 3 exigências do *USB Burning Tool*). |
| **04** | [Passo 0 — Padronizar as Variáveis do U-Boot (`aml_autoscript`)](04-step0-uboot-env.md) | **Etapa obrigatória comum a todos os métodos**: preparo dos scripts oficiais da branch `main`, aplicação por botão de recovery ou UART (padronização das variáveis de boot e remoção do legado Android) e regra de não reiniciar antes da extração. |
| **05** | [Método 1 — Somente Variáveis do U-Boot (`Envs Only`)](05-method-1-envs-only.md) | Wipe integral da área `user`, regeneração do ambiente via `boot0`/`boot1`, mapeamento das faixas não-zero com `tools/find_nonzero.py`, extração manual alinhada em `bs=512`, auditoria com `tools/scan_asset.py --dump-env` e teste de persistência. |
| **06** | [Método 2 — Dump até `data` com Limpeza de Chaves (`ampart`)](06-method-2-ampart-dump.md) | Leitura detalhada da tabela do `ampart`, aplicação do `dclone`, extração do byte `0` até `data` (`132 MiB`) e remoção dos contêineres de chaves `AMLSECURITY` do doador com `tools/clean_asset.sh keys`. |
| **07** | [Método 3 — Dump até `data` com `reserved` Zerada](07-method-3-zeroed-reserved.md) | Solução para placas em que a tabela Amlogic oculta a partição FAT32 da MBR (`Unrecognized filesystem type`) e o U-Boot possui endereço de fallback para o `env` (caso da HTV H8): zeramento de `reserved` e do setor 0 + limpeza do `env`. |
| **08** | [Criação do Perfil (`.conf`) e Empacotamento do Asset](08-profile-configuration.md) | Como transformar as 5 anotações da extração no arquivo `.conf` linha por linha, fluxo rápido de testes em bancada (`ASSET_SHA256=""`), fechamento definitivo com `gzip -9` e `ASSET_SHA256` sobre o `.img`, e injeção na mídia. |
| **09** | [Auditoria com `tools/`, Validação em Hardware e Diagnóstico](09-verification-and-testing.md) | Verificação estática obrigatória (`scan_asset.py` incluindo `--dump-env` e checagem do setor 0), validação pós-instalação via UART e Linux (teste de 3 reboots) e tabela de diagnóstico de falhas. |
| **10 (Bônus)** | [Adicionando SBCs Amlogic em Imagens de Partição Dupla (Guia Teórico)](10-bonus-adding-sbcs.md) | Procedimento teórico para uso local (sem aceitação de PRs): por que o `armbian-install` oficial falha em partição dupla, extração direta de `$DIR/u-boot.bin` via `platform_install.sh` (`ASSET_OFFSET=1`, `LINUX_START_SECTOR=32768`) e exceção prevista para `GXBB`. |

### Trilha Prática e Ciclo de Bancada

O [Capítulo 01](01-boot-and-layout.md) é a referência arquitetural (consulte quando precisar entender os detalhes internos da eMMC). A execução prática na bancada começa pelo **[Capítulo 02](02-uart-and-serial.md)** e segue este ciclo iterativo até o perfil definitivo:

```mermaid
flowchart LR
    C02["02: UART"] --> C03["03: 1º Boot e Backups"]
    C03 --> M["04 + Método (05, 06 ou 07)"]
    M --> C08A["08: .conf de bancada (SHA256 vazio) + Injeção"]
    C08A --> C09["09: Auditoria e Teste na eMMC"]
    C09 -- "Falhou (ex.: FAT32 oculta → Cap. 07, reaproveitando o dump)" --> M
    C09 -- "Aprovado (3 reboots)" --> C08B["08: Fechar .img.gz + ASSET_SHA256 e reinjetar"]
```

---

## Como Escolher o Método de Extração

Em dispositivos Amlogic com bootloader travado de fábrica, cada geração de SoC e de U-Boot do fabricante reage de forma diferente à ausência do bootloader na área `user` ou à presença da tabela de partições proprietária (EPT/MPT). Parte desse comportamento é documentada no código do U-Boot e parte foi determinada **empiricamente** em hardware real.

### Comparativo dos três métodos

| Característica | Método 1 (`Envs Only`) | Método 2 (Dump + `reserved`) | Método 3 (Dump sem `reserved`) |
| :--- | :--- | :--- | :--- |
| **Conteúdo do asset** | Apenas a partição `env` (`8 MiB`) | Bytes `0` até `data` (`132 MiB`), mantendo `reserved` | Bytes `0` até `data` (`132 MiB`), com `reserved` zerada |
| **Bootloader (FIP) usado no boot** | Fábrica em `boot0` / `boot1` (`eMMC boot @ 1`) | Asset na área `user` (`eMMC boot @ 0`) | Asset na área `user` (`eMMC boot @ 0`) |
| **Tabela Amlogic após instalar** | Ausente | Presente (`data` em `132 MiB`) | Ausente (`magic faild MPT`, `no LPT source`) |
| **`ASSET_OFFSET` típico** | Setor do `env` (`237568` = `116 MiB`) | `0` | `0` |
| **`LINUX_START_SECTOR` típico** | `262144` (`128 MiB`) | `278528` (`136 MiB`) | `278528` (`136 MiB`) |
| **Limpeza exigida no arquivo** | Nenhuma (apenas `env` limpo do Passo 0) | `tools/clean_asset.sh` (`keys` + `env` + `sector0`) | `tools/clean_asset.sh` (`reserved` + `env` + `sector0`) |
| **Sufixo obrigatório** | `(Envs Only)` / `_envs_only` | Nenhum (`<placa>.conf`) | Nenhum (`<placa>.conf`) |

### Ordem recomendada de tentativa para uma placa nova

1. **Comece pelo [Método 1](05-method-1-envs-only.md)**: é o menor asset (`8 MiB`) e não transporta binários de boot nem a região `reserved` do doador. Depende de duas capacidades do firmware de fábrica gravado em `boot0`/`boot1`: subir normalmente com a área `user` zerada e ler/salvar o `env` em um endereço fixo de fallback quando não há tabela de partições Amlogic.
2. **Se o `env` não persistir ou a placa não iniciar sem a área `user`, passe ao [Método 2](06-method-2-ampart-dump.md)**: restaure o backup da eMMC e extraia os primeiros `132 MiB` após compactar a tabela com o `ampart`, limpando os contêineres `AMLSECURITY`. É o método que equipa placas com U-Boot `2015.01` (famílias GXL, G12A e SM1), nas quais o U-Boot exige a tabela Amlogic para localizar o `env` e ainda assim consegue enxergar a partição FAT32 da MBR.
3. **Se o Método 2 ocultar a partição FAT32 no U-Boot (`Unrecognized filesystem type`), aplique o [Método 3](07-method-3-zeroed-reserved.md)**: em U-Boots mais novos (como o `2019.01` da família SC2), qualquer fonte válida da tabela Amlogic (EPT ou DTB dentro de `reserved`) impede o U-Boot de ler a tabela MBR do instalador. Zerar a partição `reserved` inteira dentro do asset força o fallback para a MBR mantendo o FIP na área `user` — o que também protege contra variações de `boot0` entre lotes do mesmo modelo de placa.

---

## Dispositivos Validados no Projeto

Resultados obtidos em hardware real (SoCs confirmados pelo banner do BL2 na UART e por `soc soc0:` no kernel Linux):

| Dispositivo | SoC / Placa de referência | U-Boot de fábrica | Método(s) validado(s) | Origem do MAC Ethernet no Linux |
| :--- | :--- | :--- | :--- | :--- |
| **ATV A5** | Amlogic SM1 (S905X3) — `sm1_ac214_v1` | `2015.01` (Jun 2021) | Método 2 (`atv_a5.conf`) | Derivado do Chip ID pelo U-Boot (`addr_assign_type 0`) |
| **BTV B9** | Amlogic GXL (S905X) — `gxl_p212_v1` | `2015.01` (Out 2016) | Método 2 (`btv_b9.conf`, 2 slots de chave) | Sem MAC no firmware; derivado de `/etc/machine-id` pelo `systemd` (`addr_assign_type 3`) |
| **BTV E10** | Amlogic G12A (S905X2) — `g12a_u21x_v1` | `2015.01` (Ago 2020) | Método 2 (`btv_e10.conf`) | Derivado do Chip ID pelo U-Boot (`addr_assign_type 0`) |
| **HTV H8** | Amlogic SC2 (S905X4) — `sc2_ah212` | `2019.01` (Jun 2023) | Método 3 (`htv_h8.conf`) e Método 1 (`htv_h8_envs_only.conf`) | Lido de registrador seguro (`from sec_reg`, `addr_assign_type 0`) |

---

## Referências e Leituras Complementares

Além dos testes empíricos em hardware e da análise direta dos dumps das placas acima, esta documentação consultou:

- **Documentação oficial do `ampart`**: <https://github.com/7Ji/ampart/tree/master/doc> — referência sobre os modos de operação (`dclone`, leitura e reconstrução da EPT e do nó de partições no DTB).
- **Blog do 7Ji (autor do `ampart`)**: <https://7ji.github.io/> — reúne artigos técnicos variados (com informações mistas e às vezes específicas a determinados modelos, mas muito úteis para compreender a tabela proprietária e o fluxo de inicialização Amlogic).
- **Das U-Boot — Amlogic Boot Flow & `tools/amlimage.c`**: <https://docs.u-boot.org/en/latest/board/amlogic/boot-flow.html> — especificação pública da ordem de busca de boot e do cabeçalho `@AML`.
- **Scripts de boot oficiais do projeto (`main`)**: <https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian>.

---

**Próximo capítulo:** [01 — Arquitetura de Boot, Layout da eMMC e Contrato do Asset →](01-boot-and-layout.md)
