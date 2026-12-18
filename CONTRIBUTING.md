# Guia de Contribuição

> **Language / Idioma:** [English](CONTRIBUTING.en.md) | **[🟢 Português]**

Obrigado por contribuir com o **`armbian-install-amlogic`**. Este guia define os critérios técnicos para envio de novos perfis e assets de dispositivos, alterações nos scripts do instalador/injetores/`tools/`, melhorias na documentação bilíngue e relatos de bugs ou discussões em [Issues](https://github.com/pedrohrigolin/armbian-install-amlogic/issues) e [Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions).

---

## 1. Adicionando Suporte a Novos Dispositivos (Perfis e Assets)

Todo o processo técnico de bancada — conexão serial UART, backups obrigatórios, Passo 0 (`aml_autoscript`), escolha entre os Métodos 1, 2 e 3, criação do `.conf`, auditoria com `tools/` e testes em hardware — está documentado passo a passo na **[Documentação Técnica — Extração e Engenharia de Assets](docs/pt-br/README.md)**.

Esta seção resume o **contrato obrigatório** que todo pull request com um novo dispositivo precisa cumprir para ser aceito.

> [!IMPORTANT]
> **Escopo de aceitação de novos dispositivos:**
> - **Aceito**: perfis de dispositivos comerciais Amlogic originalmente embarcados com Android, extraídos segundo a documentação e validados em hardware real.
> - **Não aceito**: pull requests adicionando perfis de SBCs (o [Capítulo 10 da Wiki](docs/pt-br/10-bonus-adding-sbcs.md) destina-se exclusivamente a uso local).
> - **Família `GXBB` (`S905` de 1ª geração)**: possui suporte incerto e ainda não validado em hardware real ([Capítulo 01 §2.1](docs/pt-br/01-boot-and-layout.md#21-onde-a-bootrom-procura-o-bootloader)). Antes de abrir um PR para essa família, abra um tópico em [Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions) anexando seus logs de bancada.

### 1.1 Arquivos exigidos e convenção de nomes

Cada novo perfil deve adicionar exatamente **um par de arquivos** no repositório:

- Configuração do perfil em `armbian-install-amlogic/profiles/<identificador>.conf`;
- Asset compactado com `gzip -9` em `armbian-install-amlogic/assets/uboot_<identificador>.img.gz`.

Regras obrigatórias de nomenclatura e empacotamento:

- **`<identificador>`**: apenas letras minúsculas, dígitos e sublinhado (`[a-z0-9_]`), sem espaços, acentos ou hifens — normalmente `<marca>_<modelo>` (ex.: `atv_a5`, `htv_h8`).
- **Métodos 2 e 3**: `<identificador>.conf`, `uboot_<identificador>.img.gz` e `BOARD_NAME="<Marca Modelo> (<SoC>)"`.
- **Método 1 (`Envs Only`)**: `<identificador>_envs_only.conf`, `uboot_<identificador>_envs_only.img.gz` (sufixo obrigatório **`_envs_only`** nos dois arquivos e **`(Envs Only)`** ao final de `BOARD_NAME` — [Capítulo 08 §1](docs/pt-br/08-profile-configuration.md#1-escolhendo-os-nomes-e-entendendo-as-pastas-do-projeto)).
- **Nunca commite arquivos `.img` descomprimidos, dumps brutos (`backup_*.img.gz`), `.bin` ou logs `.log`** — o `.gitignore` já bloqueia esses artefatos para evitar vazamento de dados únicos e binários pesados.

### 1.2 Contrato técnico do perfil e do asset (requisitos eliminatórios)

1. **Sintaxe e seis chaves obrigatórias no `.conf`**:
   - Escreva `CHAVE=VALOR` sem espaços antes ou depois de `=`, com `BOARD_NAME="..."` entre aspas duplas e quebras de linha Unix (`LF`, nunca `CRLF`).
   - Preencha todas as seis chaves: `BOARD_NAME`, `AUTHOR`, `ASSET_OFFSET` (em setores de `512` bytes), `ASSET_FILE` (`/etc/armbian-install-amlogic/assets/uboot_<identificador>.img`, terminando sempre em `.img`, nunca `.img.gz`), **`ASSET_SHA256`** e `LINUX_START_SECTOR` (margem de `+ 4 MiB` após o fim do asset, respeitando o piso mínimo de `262144` setores / `128 MiB`).
   - **`ASSET_SHA256` não pode estar vazio em PRs**: preencha com os `64` caracteres hexadecimais calculados sobre o arquivo **`.img` descomprimido** (`ASSET_SHA256=""` é permitido apenas em testes locais de bancada).
2. **Passo 0 gerado exclusivamente pelo `aml_autoscript` oficial**:
   - O ambiente do U-Boot dentro do asset deve ter sido gerado exatamente pelo `aml_autoscript` oficial da branch `main` de <https://github.com/pedrohrigolin/amlogic-bootscripts-Armbian>, sem digitação manual na UART e **sem reboot intermediário** antes da extração ([Capítulo 04](docs/pt-br/04-step0-uboot-env.md)).
3. **Higiene e zero dados exclusivos do dispositivo doador**:
   - Execute a sanitização com `tools/clean_asset.sh` (`keys` + `env` + `sector0` no Método 2; `reserved` + `env` + `sector0` no Método 3; no Método 1 não há limpeza adicional além do Passo 0) antes de compactar em `.img.gz` e calcular o `ASSET_SHA256`.
   - Rode a auditoria final sobre o `.img.gz` pronto dentro de `armbian-install-amlogic/assets/` com `tools/scan_asset.py --env <MiB> --dump-env` (`--env 116` nos Métodos 2 e 3, ou o início do `env` em MiB informado pelo `ampart`; `--env 0` no Método 1) e confirme todos os critérios abaixo:
     - `sector 0 non-zero : 0 bytes` (para assets `ASSET_OFFSET=0`);
     - `key slots non-zero : 0 bytes` (nos Métodos 2 e 3; no Método 1 exibe `ends before 36 MiB : no reserved region`) e `AMLSECURITY : ... 0 outside the bootloader area []`;
     - `ethaddr`, `serial` e `usid` = `none`;
     - `env block 0 : ... CRC ok` e `after block 0 : 0 non-zero bytes`;
     - `--dump-env` exibindo apenas as variáveis limpas do `aml_autoscript` oficial, sem variáveis residuais do Android ou estado de vídeo/HDMI de reboot acidental.
   - *(A aceitação final do PR inclui também inspeção manual do binário pelo mantenedor com `strings`, `hexdump`, `binwalk`, etc.)*

### 1.3 Validação em hardware e evidências na descrição do PR

Antes de abrir o pull request, conclua uma instalação completa na eMMC usando o perfil final com `ASSET_SHA256` preenchido, remova a mídia externa, valide o boot via UART e confirme **três ciclos consecutivos de `sudo reboot`** sem intervenção manual mantendo inicialização autônoma pela eMMC, `/etc/machine-id` e endereço MAC de `eth0` estáveis ([Capítulo 09 §2](docs/pt-br/09-verification-and-testing.md#2-validação-em-hardware-real)).

Inclua obrigatoriamente na descrição do PR:

1. **Identificação do hardware e sistema testado**: modelo comercial, SoC real (confirmado pelo banner do BL2 e por `soc soc0:` no kernel Linux), quantidade de RAM/eMMC e imagem/versão do Armbian utilizada;
2. **Dados da UART**: `Board ID`, data do `BL2 Built`, banner de versão do U-Boot e origem do FIP após instalar (`eMMC boot @ 0` ou `eMMC boot @ 1`);
3. **Método de extração e comportamento na bancada**: qual método foi usado (`1 — Envs Only`, `2 — Dump com ampart` ou `3 — Dump com reserved zerada`) e eventuais peculiaridades observadas (ex.: se o Método 2 exibiu `Unrecognized filesystem type` exigindo o Método 3);
4. **Saída completa de auditoria**: resultado integral de `tools/scan_asset.py --env <MiB> --dump-env` rodado sobre o `.img.gz` final;
5. **Comparativo `user × boot0 × boot1`**: resultado da comparação a partir do setor `1` e saída de `sha256sum user_4M.bin boot0.bin boot1.bin` ([Capítulo 09 §2.3](docs/pt-br/09-verification-and-testing.md#23-comparativo-user--boot0--boot1-para-registro-em-pr));
6. **Persistência de identidade no Linux**: `addr_assign_type`, origem do MAC Ethernet no log da UART (`from chipid`, `from sec_reg`, derivado de `/etc/machine-id`) e confirmação dos 3 reboots consecutivos;
7. **Fotos dos pinos UART no PCB** (opcional, recomendado sempre que possível).

Atualize também a tabela de dispositivos validados nos quatro índices principais quando adicionar um novo dispositivo: `README.md`, `README.en.md`, [docs/pt-br/README.md](docs/pt-br/README.md) e [docs/en/README.md](docs/en/README.md).

---

## 2. Contribuindo com Código (Instalador, Injetores e `tools/`)

### Organização dos scripts

- `armbian-install-amlogic.sh`: instalador principal (eMMC/NVMe/SD/USB, seleção de perfil, `validate_layout()`, wipe, injeção do asset, `fdisk` MBR, cópia do sistema e gravação de logs em `/var/lib/armbian-install-amlogic/logs/`).
- `install-to-system.sh`, `install-to-device.sh` e `install-to-image.sh`: os três injetores de perfis/assets. Ao alterar funções auxiliares compartilhadas entre eles (`get_terminal_size`, `dialog_size`, `profile_value`, `verify_asset_file`, `install_extras`, etc.), mantenha os três sincronizados.
- `tools/`: utilitários auxiliares de bancada (`find_nonzero.py`, `clean_asset.sh`, `scan_asset.py`).

### Padrões e verificações obrigatórias para código

- **Idioma e vocabulário**: escreva código, comentários, mensagens de UI/log e mensagens de commit em **inglês**, usando terminologia genérica (`device`, `board`) e evitando referências específicas de dispositivos fora dos perfis.
- **Análise estática**: todo script shell modificado deve passar sem erros nem avisos em `bash -n <script>` e `shellcheck -S warning <script>`; utilitários Python devem passar em `python3 -B -m py_compile <script>`.
- **Sincronia de versão (`VERSION`)**: a constante `VERSION="..."` embutida em `armbian-install-amlogic.sh`, `install-to-device.sh`, `install-to-image.sh` e `install-to-system.sh` deve permanecer idêntica ao arquivo `VERSION` na raiz do repositório (verificado automaticamente pelo CI, junto com `--version` e `--help`).
- **Interface `dialog` e clamp de dimensões (`dialog_size`)**: nunca passe altura ou largura fixas diretamente ao `dialog`. Em toda tela nova ou alterada no instalador ou nos três injetores, chame imediatamente antes `dialog_size <altura> <largura> [altura_lista]` e expanda `"${DIALOG_SIZE[@]}"` na chamada ao `dialog` (fazendo clamp automático ao tamanho real do terminal com `DIALOG_MARGIN_ROWS`/`DIALOG_MARGIN_COLS` e reduzindo a altura de listas proporcionalmente). Mantenha o padrão visual existente (`--backtitle "$BACKTITLE"` e `\n` inicial no texto) e teste a renderização em terminal `80x24` sem cortes nem rolagem inesperada.
- **Preservação das travas de segurança**: nunca enfraqueça verificações de disco raiz, checagem de arquivo comum em `clean_asset.sh`, `validate_layout`, verificação de `ASSET_SHA256`, validação de desmontagem com `findmnt` em `cleanup_mounts` ou preservação de exit status em `on_exit`.
- **Teste em hardware real**: alterações no fluxo de instalação na eMMC devem ser validadas em dispositivo físico antes da abertura do PR.

---

## 3. Contribuindo com Documentação

- **Paridade bilíngue obrigatória**: toda alteração documental deve atualizar ambos os idiomas no mesmo PR (`README.md` ↔ `README.en.md`, `CONTRIBUTING.md` ↔ `CONTRIBUTING.en.md`, `docs/pt-br/*.md` ↔ `docs/en/*.md`).
- **Unidades e formatação**: utilize sempre unidades binárias exatas (`KiB`, `MiB`, `GiB`) para tamanhos de armazenamento/memória e setores de `512` bytes, mantendo alertas GitHub (`> [!...]`) separados por conteúdo normal (nunca consecutivos).
- **Links e âncoras**: confira todos os caminhos relativos e âncoras `#...` nos dois idiomas (lembrando que slugs em português e inglês diferem).

---

## 4. Fluxo de Pull Request e Padrão de Commits

### Passo a passo

1. Faça um fork de `https://github.com/pedrohrigolin/armbian-install-amlogic` e clone localmente:
   ```bash
   git clone https://github.com/<seu-usuario>/armbian-install-amlogic.git
   cd armbian-install-amlogic
   ```
2. Crie uma branch temática a partir de `main` (`feat/support-board-xyz`, `fix/installer-check`, `docs/update-method-2`).
3. Faça suas alterações, execute as verificações aplicáveis (`shellcheck`, `scan_asset.py`, validação em hardware) e mantenha os commits atômicos.
4. Envie a branch para o seu fork (`git push origin <sua-branch>`) e abra um Pull Request direcionado à branch `main` de `pedrohrigolin/armbian-install-amlogic`.

### Padrão de mensagens de commit

Os commits do projeto são escritos em **inglês**, usando título no formato Conventional Commits (`feat`, `fix`, `docs`, `refactor`, `chore`) e corpo estruturado em `Why` / `What` / `Verified` quando aplicável:

```text
feat(profiles): add Example Board (S905X3) via Method 2

Why
- Add verified eMMC boot support for Example Board running U-Boot 2015.01.

What
- Add armbian-install-amlogic/profiles/example_board.conf and
  armbian-install-amlogic/assets/uboot_example_board.img.gz.

Verified
- tools/scan_asset.py --env 116 --dump-env passes with 0 leaks and CRC ok.
- Booted from eMMC across 3 consecutive reboots with stable MAC and machine-id.
```

### Checklist antes de enviar o PR

- [ ] Par `<id>.conf` + `uboot_<id>.img.gz` seguindo a convenção de nomes (e sufixo `_envs_only` quando Método 1)
- [ ] Nenhum arquivo `.img` descomprimido, `.bin` de backup ou `.log` incluído no commit
- [ ] `ASSET_SHA256` preenchido no `.conf` (correspondente ao `.img` descomprimido)
- [ ] `tools/scan_asset.py --env <MiB> --dump-env` aprovado sobre o `.img.gz` final
- [ ] Testado em hardware real (eMMC boot + 3 reboots estáveis), com todas as evidências da seção 1.3 na descrição do PR
- [ ] Se alterou scripts ou docs: `bash -n` / `shellcheck -S warning` limpos e paridade PT-BR ↔ EN preservada

---

## 5. Reportando Bugs e Usando o Discussions

- **Relatos de bug**: abra uma issue em [GitHub Issues](https://github.com/pedrohrigolin/armbian-install-amlogic/issues) informando:
  - Versão do instalador/injetor (`armbian-install-amlogic --version` ou `./install-to-*.sh --version`);
  - Modelo do dispositivo, SoC e imagem/versão do Armbian utilizada;
  - Perfil escolhido (ou `Generic / Standard`) e modo de wipe;
  - Log completo da execução (`/tmp/armbian-install-amlogic.log` ou a cópia persistente em `/var/lib/armbian-install-amlogic/logs/` no instalador; `/tmp/armbian-install-amlogic-installer.log`, `/tmp/armbian-install-amlogic-device-installer.log` ou `/tmp/armbian-install-amlogic-image-installer.log` nos injetores);
  - Log completo da serial UART (obrigatório em falhas de boot pós-instalação) e passos exatos para reproduzir.
- **Dúvidas, port de novas placas e sugestões**: utilize [GitHub Discussions](https://github.com/pedrohrigolin/armbian-install-amlogic/discussions) (por exemplo, para tirar dúvidas sobre um dump antes de abrir PR ou relatar resultados em famílias ainda não validadas como `GXBB`).
