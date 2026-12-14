# 04 — Passo 0: Padronizar as Variáveis do U-Boot (`aml_autoscript`)

> **Language / Idioma:** [English](../en/04-step0-uboot-env.md) | **[🟢 Português]**

[← Anterior: 03 — Preparação, Backups e Recuperação](03-preparation-and-backups.md) | [Índice da Wiki](README.md) | [Próximo: 05 — Método 1 (`Envs Only`) →](05-method-1-envs-only.md)

---

O **Passo 0** é a etapa comum a **todos os três métodos de extração** e constitui **requisito eliminatório para contribuições**: todo asset publicado neste projeto precisa conter o ambiente do U-Boot gerado exatamente pelo `aml_autoscript` oficial da branch `main`. Assets criados com comandos digitados manualmente na UART ou com variáveis residuais do firmware de fábrica são identificados na auditoria (`tools/scan_asset.py --dump-env` e revisão manual) e recusados em pull requests.

**Quando aplicar este capítulo:**
- **Se vai usar o [Método 2](06-method-2-ampart-dump.md) ou o [Método 3](07-method-3-zeroed-reserved.md)**: execute este capítulo **agora**, logo após concluir os backups do Capítulo 03.
- **Se vai testar o [Método 1 — `Envs Only`](05-method-1-envs-only.md)**: confirme apenas que os scripts da Seção 1 estão no pendrive, mas **não aplique o `aml_autoscript` agora** — no Método 1 ele só é aplicado no Passo 2 do Capítulo 05 (após zerar a área `user`).

> [!IMPORTANT]
> Certifique-se de já ter concluído os backups obrigatórios do [Capítulo 03](03-preparation-and-backups.md) antes de executar este capítulo. O `aml_autoscript` grava alterações permanentes no ambiente (`saveenv`) e remove variáveis de boot do Android original.

---

## 1. Preparar os Scripts de Boot no Pendrive

1. Baixe os scripts de boot no repositório oficial do projeto, utilizando **exclusivamente a branch `main`**:
   - <https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian>
2. Copie os scripts compilados (`aml_autoscript`, `emmc_autoscript`, `s905_autoscript`) para a **raiz da partição FAT32 (`BOOT`)** do pendrive com o Armbian, preservando o restante dos arquivos da imagem.

> [!WARNING]
> Se você criou um `aml_autoscript` temporário apenas para destravar `bootdelay=0` no [Capítulo 02](02-uart-and-serial.md#61-quando-o-firmware-vem-com-bootdelay0), **certifique-se de substituí-lo agora** pelos arquivos oficiais da branch `main`.

---

## 2. Aplicar o `aml_autoscript` no Dispositivo

Desligue a placa, mantenha o terminal serial UART aberto gravando log ([Capítulo 02](02-uart-and-serial.md)) e deixe **apenas o pendrive do Armbian** conectado (nenhum outro pendrive ou cartão SD plugado, para evitar que `usb 0` aponte para a mídia errada).

Aplique o `aml_autoscript` por **um** dos dois caminhos abaixo:

### Opção A — Botão físico de recovery

Mantenha o **botão físico de recovery** pressionado no instante em que conectar a fonte de alimentação da placa. O U-Boot de fábrica detecta o botão, entra no fluxo de atualização e procura e executa automaticamente o `aml_autoscript` presente na partição FAT32 do pendrive.

### Opção B — Pelo console UART (prompt do U-Boot) — Recomendado

Este é o caminho recomendado por oferecer maior controle sobre o processo: você acompanha cada etapa no terminal serial e garante exatamente qual script está sendo carregado e executado. Energize a placa, interrompa o autoboot pressionando `Enter` ou `Espaço` no terminal serial até cair no prompt `#` do U-Boot, e execute:

```text
usb reset
fatload usb 0 $loadaddr aml_autoscript
autoscr $loadaddr
```

*(Em U-Boots mais recentes que exibam aviso de depreciação para `autoscr` ou não disponham desse comando, utilize `source $loadaddr` no lugar da última linha.)*

### Como confirmar na UART que o script foi aplicado

No terminal serial aberto durante a execução, você deve observar três marcos no mesmo ciclo de boot:
1. Início do script oficial (`## Executing script at ...`) seguido imediatamente da mensagem de identificação:
   `=== [aml_autoscript] Applying U-Boot environment (mainline-only) ===` *(confirma que você está executando os scripts oficiais da branch `main`, e não um `aml_autoscript` temporário de `bootdelay` ou de outra origem)*;
2. Gravação do ambiente na eMMC sem erro (`Saving Environment to aml-storage... OK` ou `Saving Environment to MMC... OK`);
3. Carregamento imediato do sistema pelo pendrive (`reading s905_autoscript` / `Starting kernel ...`) até aparecer o prompt de login do Armbian.

---

## 3. O Que o `aml_autoscript` Faz

Ao ser executado, o `aml_autoscript` da branch `main` realiza quatro ações em sequência:

1. **Define as variáveis padrão de inicialização do projeto**: inclui `bootcmd=run start_autoscript`, `bootdelay=1`, `start_autoscript`, `start_usb_autoscript` (iterando com `setenv devnum ${usbdev}`), `start_mmc_autoscript`, `start_emmc_autoscript`, configurações de bootlogo/vídeo e `preboot=run init_display` (etc.).
2. **Remove (`unset`) dezenas de variáveis legadas do firmware Android**: limpa dados específicos de unidade (`ethaddr`, `cmdline_keys`), parâmetros proprietários de partição/recovery e ganchos antigos de atualização (`update`, `upgrade_key`, `usb_burning`), em uma lista mantida na branch `main` conforme novos dispositivos são analisados.
3. **Persiste o ambiente limpo na eMMC**: executa `saveenv`.
4. **Inicia o Armbian imediatamente**: chama `run start_autoscript` ao final, carregando o Linux direto do pendrive **no mesmo ciclo de boot, sem reiniciar o hardware**.

---

## 4. Regras Críticas Antes de Extrair

> [!CAUTION]
> **Não reinicie o dispositivo entre a execução do `aml_autoscript` e a extração do asset.**
>
> Em diversas placas Amlogic, durante cada inicialização o U-Boot recalcula e grava automaticamente no `env` variáveis de estado de vídeo/HDMI (como `colorattribute`, `dolby_status` e `hdmichecksum`). Se houver um reboot antes de você extrair o arquivo `.img` nos capítulos seguintes, o ambiente perderá o estado limpo, contaminando o asset com variáveis de estado da sua tela que aparecerão na inspeção do ambiente (`tools/scan_asset.py --dump-env`) e reprovarão na revisão do PR.
>
> Caso ocorra um reboot acidental antes da extração, basta repetir a [seção 2](#2-aplicar-o-aml_autoscript-no-dispositivo) e extrair imediatamente no boot disparado pelo script.

**Regra complementar — nunca digite as variáveis manualmente pela UART:** além de deixar para trás as variáveis antigas do fabricante que o script remove, receitas manuais antigas possuíam divergências sutis (como `setenv devnum 0` fixo em vez de `setenv devnum ${usbdev}` no laço de busca USB) que comprometem o boot por diferentes portas USB e deixam o comportamento imprevisível entre dispositivos.

---

Com o Armbian iniciado diretamente pelo pendrive a partir deste passo (e **sem reiniciar**), siga para o método escolhido para a sua placa:

- [Capítulo 05 — Método 1: Somente Variáveis do U-Boot (`Envs Only`)](05-method-1-envs-only.md) *(lembrando que no Método 1 o Passo 0 é aplicado após o wipe da área `user`)*
- [Capítulo 06 — Método 2: Dump até `data` com Limpeza de Chaves (`ampart`)](06-method-2-ampart-dump.md)
- [Capítulo 07 — Método 3: Dump até `data` com `reserved` Zerada](07-method-3-zeroed-reserved.md)

---

[← Anterior: 03 — Preparação, Backups e Recuperação](03-preparation-and-backups.md) | [Índice da Wiki](README.md) | [Próximo: 05 — Método 1 (`Envs Only`) →](05-method-1-envs-only.md)
