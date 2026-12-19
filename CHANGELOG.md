# Changelog

## Melhorias P1-P3 (seguranca, Amostra na musica, testes, release) - 2026-12-19

- **Organizador mais seguro:** scripts `01` (mesclar pastas) e `03` (apagar duplicatas) agora tem `-Preview` (so mostra o plano) e, sem `-Forcar`, pedem digitar `APAGAR` antes de agir; `executar_tudo.ps1` aceita e repassa as duas flags (com aviso de que o preview vale so para 01/03). O `03` — e o `13` — so apagam duplicata com **SHA256 identico** ao arquivo mantido; nome igual com conteudo diferente e mantido e avisado.
- **PS2:** gravar em modo exFAT num pendrive FAT32 com jogo >4GB agora e bloqueado no planejamento (mensagem para formatar em exFAT pela opcao 5), em vez de falhar no meio da copia.
- **Kit de musica: Verificar=Amostra** (como no PS2): tamanho de tudo + SHA256 em 1 de cada 10 arquivos; disponivel no config, no prompt de gravacao (opcao 4) e via `-Verificar Amostra`.
- **Rotacao de logs** nos dois kits: na abertura, apaga arquivos de `logs\` com mais de 30 dias.
- **Testes:** nova suite do kit de musica (`tests/Musica.Tests.ps1`, 12 testes: config com whitelist, resumo pelo manifesto, rotacao, Format-GB) e suite de regressao do organizador (`organizador-musicas/tests/`, 8 testes: extensao preservada em 02/06/07/08, preview/hash do 03, reparo, pipeline -Forcar). CI roda as tres suites (41 testes no total com o PS2).
- **CI/release:** versoes pinadas (PSScriptAnalyzer 1.25.0, Pester 6.3.0), dependabot semanal para actions, e workflow `.github/workflows/release.yml` que a cada tag `v*` monta o `PendriveKit-Portatil-LIMPO.zip` (sem config/manifest/logs) e cria a Release no GitHub.
- **Limpeza:** scripts pessoais (`07`, `corrigir_piseiro`, `remover_piseiro_maiusculo`) movidos para `organizador-musicas/legado\` — fora da sequencia do `executar_tudo` (a opcao [10] do HUD continua apontando para o 07 no novo caminho).

## Kit PS2 v1.5.0 (exFAT padrao) + menu rapido do kit de musica - 2026-12-19

- **PS2: exFAT vira o padrao** (para OPL 1.2+): instalacao nova ja nasce `SistemaArquivos=exFAT` — jogos >4GB gravam direto, sem USBExtreme nem guiformat. FAT32 continua disponivel (opcao 8/config) para OPL antigo. Menu (opcao 5), ajuda, checagem e relatorios mostram o FS atual em vez de "FAT32" fixo. O `PS2/config.ini` desta maquina ja foi ajustado para exFAT.
- **Kit de musica: menu rapido** (mesma tecnica do PS2 v1.4.1): o cabecalho usa `[IO.DriveInfo]` e o `manifest.csv` em vez de varrer o disco + WMI a cada desenho; a enumeracao detalhada continua nas opcoes 2/3/4/5/6.
- **Config do kit de musica com whitelist** (Master/Verificar/Paralelo), igual ao PS2: chaves desconhecidas no config.ini sao ignoradas.
- **Launchers:** o `ABRIR-KIT-PS2.bat` da raiz agora delega para `PS2\ABRIR-KIT-PS2.bat` (acaba a copia duplicada); `DIAGNOSTICO`/`TESTAR-PENDRIVE` (musica e PS2) verificam o PowerShell e propagam o codigo de saida.

## Kit musica + organizador - 2026-12-19 (organizador integrado; correcao da extensao .mp3)

- **Organizador integrado ao kit:** a pasta `organizador-musicas/` agora faz parte do repositorio (sem `.git` aninhado). Nova opcao `O` no menu (`-Modo Organizador`) e novo launcher `ABRIR-ORGANIZADOR.bat` na raiz abrem o `HUD_Musicas.bat`. Arquivos de musica seguem fora do git (regras no `.gitignore` da raiz).
- **CORRECAO — arquivos perdiam o `.mp3`:** script 08 montava o nome com `Converter-TitleCase $semExt + $ext`, mas em modo-argumento do PowerShell `+ $ext` e passado como argumento extra e descartado (todo arquivo renomeado ficava sem extensao). Scripts 06/07 truncavam no hifen sobre o nome completo (levando a extensao junto) e 04/05 podiam transformar `01_.mp3` em `mp3`. Todos passaram a operar no nome sem extensao e remontar com a extensao original; comparacoes de Title Case viraram `-ceq` (com `-eq` case-insensitive, mudanca so de caixa nunca era aplicada).
- **Reparo:** novo `organizador-musicas/scripts/restaurar_extensoes.ps1` (HUD opcao 23) devolve `.mp3` a arquivos que ja perderam a extensao, reconhecendo MP3 pelo cabecalho ID3/frame MPEG (com `-Preview`).
- **Encoding:** scripts do organizador gravados com BOM UTF-8 (acentos corretos no PowerShell 5.1); CI agora valida a sintaxe deles e do `PS2/SMOKE-TEST-PS2.ps1`.
- **Ajustes da auditoria:** padrao do mestre documentado como Area de Trabalho\PendriveMaster (o codigo ja usava esse padrao; os docs diziam C:\), faixa do Paralelo corrigida para 1-8, aspas em caminhos com espaco nos launchers de formatacao/smoke, `ABRIR-KIT.bat` propaga o codigo de saida e exemplos de `-Modo Compatibilidade`/`Organizador` no cabecalho do motor.

## Kit PS2 - 2026-11-29 (v1.4.1 - menu aparece na hora)

- **Menu:** a linha `Pendrives:` usava WMI (`Get-Volume`/`Get-Partition`/`Get-Disk`) e levava ~20 s neste PC, fazendo parecer que o menu travava antes das opcoes. Nova funcao `Get-LetrasPendrivesRapida` usa `[IO.DriveInfo]::GetDrives()` (0,1 s). Menu agora aparece em ~1,6 s. Enumeration detalhada continua apenas nas opcoes 2/6.
- **Manifesto:** `New-Manifesto` recriado com 46 arquivos; opcao 7 inclui os jogos novos que antes eram ignorados.
- 20 testes Pester passando; PSScriptAnalyzer limpo.

## Kit PS2 - 2026-11-29 (v1.4.0 - correcoes criticas: exclusao de arquivos e tempo restante)

- **SEGURANCA — nao apagar mais nada por padrao:** novo `Espelhar=Nao` (padrao). O motor de copia so remove arquivos da pasta DVD/CD quando `Espelhar=Sim`. Antes, `Start-Copia` passava `$true` fixo e apagava todo jogo do pendrive que nao estivesse no mestre — fue o caso do mestre apontado para uma subpasta (`...\DVD\GRAVA`).
- **Confirmacao explicita:** com `Espelhar=Sim`, o kit mostra quantos arquivos/GB serao apagados, lista os primeiros de cada pendrive e exige digitar `APAGAR`. Loga o evento `EXTRAS_DESTINO` com quantidades e confirmacao.
- **Tabela de planejamento honesta:** nova coluna `Extras` (quantidade/GB). Antes o "Ja tem" contava apenas arquivos do manifesto e mostrava `0 jogos` mesmo com 28 GB no pendrive, escondendo o que seria apagado.
- **Tempo restante visivel de novo:** `Show-Painel` nao usa mais `Format-Table -AutoSize` (em console de 80 colunas a coluna `Falta` era descartada). Painel reformulado com linhas fixas, incluindo sempre `Falta`, `Falta jogo`, `MB/s` e `Tempo`.
- **ETA estavel:** `Update-Velocidade` suaviza a velocidade e usa a media desde o inicio como fallback, evitando `--` quando duas amostras tem o mesmo numero de bytes. `New-Eta` centraliza o calculo.
- **Config/CLI/menu/docs:** `Espelhar` em `config.ini`, `config.exemplo.ini`, opcao 8, `-Espelhar`, diagnostico, ajuda, README e LEIA-ME.
- **Integrado da branch `perf/ps2-sequential-write-hint`:** `FileOptions.SequentialScan` tambem no FileStream de destino e no teste de pendrive (dica de escrita/leitura linear ao cache do Windows).
- **Testes:** 18 testes Pester passando, incluindo regressao "Mirror=false preserva arquivos extras" e cobertura de `New-Eta`/`Update-Velocidade`.

## Kit PS2 - 2026-11-29 (otimizacoes de transferencia, telemetria e benchmark)

- **Motor de copia configuravel (P2)**: `MotorCopia=FileStream` (padrao, estavel) ou `Robocopy` (experimental, `/J` por arquivo, fallback automatico se `robocopy.exe` ausente). `BufferMB` configuravel (4-64, padrao 16) para FileStream; Robocopy ignora. Configuravel por `config.ini`, CLI (`-MotorCopia`, `-BufferMB`) e menu opcao 8. Padrao preservado.
- **Telemetria de gargalo (P4)**: CopyEngine registra preparacao/varredura, copia, total, bytes efetivamente gravados e MB/s medio (bytes gravados / tempo de copia). Relatorio `relatorio_*.txt` inclui motor, buffer, FS/bus/modelo por pendrive, tempos, MB/s medio e contagens; `gravar_*.log` inclui MB/s por arquivo. JSONL `GRAVAR_FIM` inclui telemetria por pendrive.
- **Preparacao/espelho (P3)**: varredura de espelho pula escopo vazio e tem tempo medido; relatorio separa preparacao de copia. Protecoes de espelhamento/exclusao mantidas.
- **Teste de pendrive (P1/P4)**: `-Modo Testar` gera `logs/teste_*.txt` e evento JSONL `TESTE_PENDRIVE` com escrita/leitura MB/s, modelo, FS, offset MBR, capacidade e status; util para medir gargalo real antes de trocar motor/buffer.
- **Integridade (P5)**: ordem preservada (fecha streams, valida tamanho, finaliza hash, mtime, checkpoint `copiado` so em sucesso; erro remove parcial). Retomada/checkpoint mantidos.
- **Docs/config**: `PS2/config.exemplo.ini`, `PS2/LEIA-ME.txt`, `README.md`, `PS2/MELHORIAS-RECOMENDADAS.md` atualizados com status/uso; sem alegacao de ganho sem benchmark no hardware real.

## Kit PS2 - 2026-11-29 (visual moderno no launcher PS2)

- **Launchers `.bat` reformulados** (`ABRIR-KIT-PS2.bat` na raiz e em `PS2/`): cabecalho colorido (cores ANSI quando o terminal suporta VT, com fallback `color 0B` simples), versao do kit lida do motor, grade de informacoes (Kit/Script/Config/Logs/Motor/Sessao/PowerShell/Privilegio), secao `VERIFICACAO RAPIDA` (`[OK]`/`[!]`/`[X]`: PowerShell, motor, `config.ini`, pasta de logs, administrador, cores ANSI), rodape renovado com `[OK]/[X]`, codigo de saida, horario e artefatos de log (`relatorio_*`, `eventos_*.jsonl`, `transcricao_*`, `*.progress`, `*.ok.csv`), mensagens de erro fatais reformatadas e `Pressione qualquer tecla...`. UTF-8 + CRLF, sem dependencias extras; comportamento preservado (`-Modo Menu`, `-NoLogo -NoProfile -ExecutionPolicy Bypass`, criacao de `logs`, `endlocal`, `exit /b` com o codigo do motor).

## Kit PS2 - 2026-11-29 (retomada mais segura e erro visivel no painel)

- **Retomada/skip por checkpoint anterior**: se arquivo no pendrive tem mesmo tamanho mas data divergiu, `CopyEngine` reaproveita quando `gravar_<letra>_*.ok.csv` anterior marcou o mesmo `Path|Length` como `copiado`/`pulado`. Evita recopiar jogo já gravado; ao pular por checkpoint, tenta corrigir mtime.
- **Último erro visível durante cópia/verificação**: `.progress` ganha campo 12 `UltimoErro` (compatível com formatos anteriores). Painel mostra o último erro em `Obs` quando há falhas, facilitando diagnóstico sem abrir log.
- **ETA do jogo atual e sinal de espera**: painel mostra `Falta jogo` (tempo restante do jogo atual) além de `Falta` (total). Quando velocidade fica em 0 por mais de 30s sem erro, mostra `aguardando disco/USB...` em `Obs`.
- **Erro por arquivo no JSONL e no resumo final**: monitor emite `ARQUIVO_ERRO` quando `Falhas` aumenta durante cópia/verificação (com `UltimoErro` e `JogoAtual`). Fim da gravação/relatório lista causas por arquivo (`ErrosItens`) no console e em `relatorio_*.txt`.

## Kit PS2 - 2026-11-29 (progresso total e por jogo no painel)

- **Painel mostra `Total %` e `Jogo %`**: `Total %` = progresso de todos os jogos do pendrive; `Jogo %` = progresso do jogo atual. Evita sensação de travado quando um jogo grande demora. Header deixa explícito `(todos os jogos)`.
- **`.progress` estendido para 11 campos** (compatível com 4/9): adiciona `JogoBytes|JogoTotal` no final. `Read-Progresso` aceita formatos antigos; `CopyEngine` reporta bytes lidos no jogo atual; `VerifBlock` reporta progresso do hash por jogo. (Campo 12 `UltimoErro` adicionado na entrada seguinte.)
- `Write-KitLog` `PROGRESSO` inclui `Total %` e `Jogo %` por pendrive.

## Kit PS2 - 2026-11-29 (menos overhead de buffer no Copiando)

- `CopyEngine` PS2 usa buffer principal `16 MB` (antes `8 MB`) e `FileStream` de entrada/saida `4 MB` (antes `1 MB`). `SetLength`, copia sequencial, `Set-Prog`, checkpoint `.ok.csv`, `.progress`, `Verificar=Nenhuma`, `Pulados`/retomada, `Start-Job` por pendrive mantidos. Sem alegacao de ganho real sem medir pendrive/mestre; bottleneck `FAT32`/USB e mestre continuam.

## Kit PS2 - 2026-11-29 (log para analise durante ou depois)

- **Log JSONL por sessao**: `PS2\logs\eventos_<data>_<hora>_<PID>.jsonl`, uma linha JSON por evento (`time`, `session`, `event`, `data`), UTF-8. Registra `SESSAO_INICIO`, `MENU_OPCAO`, `GRAVAR_INICIO`, `PENDRIVES_SELECIONADOS`, `MANIFESTO_ATIVO`, `COPIA_INICIO`, `COPIA_FIM`, `VERIFICACAO_INICIO`, `VERIFICACAO_FIM`, `PROGRESSO` a cada 5 s, `GRAVAR_FIM`, `ERRO`, `ERRO_MENU`, `SESSAO_FIM`, alem de `ITEM`/`SECAO`. `PROGRESSO` inclui `Jogo atual`, `Jogos gravados`, `Faltando`, `Falhas`, `MB/s`, `Falta`, `Obs`.
- **Transcricao completa**: `PS2\logs\transcricao_<data>_<hora>_<PID>.txt` via `Start-Transcript`; `Stop-Transcript` no `finally`. `-UseMinimalHeader` nao e usado para funcionar no Windows PowerShell 5.1.
- **Checkpoints/progresso existentes mantidos**: `*.progress`, `*.ok.csv`, `copiar_*.json`, `verificar_*.json`, `gravar_*.log`, `hashes_*.csv`, `relatorio_*.txt`. `.bat` mostra onde ficam.
- Launchers `.bat` criam `logs` e mostram `eventos_*.jsonl`, `transcricao_*.txt`, `*.progress`, `*.ok.csv`.
- `Write-KitLog` usado para nao sobrescrever cmdlet embutido `Write-Log`.

## Kit PS2 - 2026-11-29 (progresso detalhado durante gravacao)

- **Painel `GRAVANDO PS2`**: por pendrive agora mostra `Jogo atual`, `Jogos gravados`, `Faltando` e `Falhas`, alem de `Fase`, `%`, `MB/s`, `Tempo`, `Falta`, `Obs`; cabecalho mostra `Jogos total`. `Jogos gravados` conta arquivos copiados + ja existentes; `Faltando` = total menos gravados; `Falhas` = erros.
- **`.progress` compativel**: `CopyEngine` e `VerifBlock` mantem os 4 campos antigos e acrescentam `FeitoItens|TotalItens|Atual|Gravados|Falhas` opcionais; `Read-Progresso` aceita arquivos com 4 ou 9 campos. Nao altera a motor de copia; so enriquece o relatorio em tempo real.

## Kit PS2 - 2026-11-29 (.bat PS2 mais informativo)

- **Launcher PS2 `.bat`**: `ABRIR-KIT-PS2.bat` e `PS2/ABRIR-KIT-PS2.bat` agora limpam a tela, usam `setlocal`, `chcp 65001`, cor e titulo, mostram `Kit`, `Script`, `Config`, `Logs`, `Motor`, verificam `powershell.exe`, `DuplicarPendrivePS2.ps1`, `-NoLogo`, propagam o codigo de saida real, pausam em erro e exibem no fim `Codigo de saida`, `Logs`, `Config` e `Ultimo relatorio`. Nao altera a logica de gravacao/verificacao.

## Kit PS2 - 2026-11-29 (v1.3.0 - USBExtreme automatico experimental)

- **Conversor USBExtreme incluso** `PS2/ConverterUSBExtreme.ps1` (para OPL em FAT32 + ISOs >4GB). Gera `ul.cfg` + `ul.*` com formato lido no codigo-fonte do Open PS2 Loader: registro 64 bytes (name[32]|"ul."|startup[12]|parts|media=0x14|0x08...), `CRC32 USBA_crc32` (porte exato), `startup` de `SYSTEM.CNF` (BOOT2/BOOT ISO9660), partes `ul.<CRC>.<startup>.<NN>` na raiz, cada parte <4GB, contiguas; so `.iso` (nao `.zso`); partes=`ceil(len/(4GB-2048))`. **EXPERIMENTAL: nao validado num PS2/OPL real; teste UM jogo.** Saida funciona com `UsbExtreme=Sim`.
- CI tambem verifica sintaxe/analyzer de `ConverterUSBExtreme.ps1`. **v1.3.0.**

## Kit PS2 - 2026-11-29 (v1.2.0 - protecao para corrida longa)

- **Retry automatico**: arquivo que falhar por erro transitorio do USB e repetido ate 3x com pausa; arquivo parcial e apagado antes de retentar.
- **Pre-alocacao**: destino recebe `SetLength` com o tamanho final (menos fragmentacao, falha cedo se faltar espaco); se a origem mudar no meio, erro claro.
- **Log incremental (checkpoint)**: `logs\*.ok.csv` grava cada arquivo (copiado/pulado/erro) com flush; sobrevive a queda de energia. Rode Gravar de novo para retomar.
- **Evitar suspensao**: durante gravacao/verificacao o kit chama `SetThreadExecutionState` para impedir o Windows de suspender/hibernar (restaura no final).
- **Retomada por tamanho + data**: pula arquivo existente com mesmo tamanho e data (tolerancia 2-3 s do FAT32), sem reler conteudo.
- **Aceleracao antivirus**: opcao na Configurar para adicionar mestre + kit como exclusao do Windows Defender (precisa Admin; reversivel).
- **Verificacao `Amostra`**: nova opcao (`Verificar=Amostra`); confere tamanho de todos e SHA256 em 1 a cada 10 arquivos. `Completa` e `Rapida` continuam.
- **Testes**: `PS2/tests/PS2.Tests.ps1` (Pester) no CI; sintaxe, `Get-NomeDestinoSeguro`, `Get-MapaDestino`, motor de copia, retomada, checkpoint, verificacoes. **v1.2.0.**

## Kit PS2 - 2026-11-29

- **Um pendrive por vez**: `Paralelo=1` agora e o padrao (toda a banda USB para um pendrive so). Se quiser gravar varios juntos, aumente na opcao 8 ou no `config.ini`.

## Kit PS2 - 2026-11-28 (v1.1.0 - mais rapido)

- **Preparar**: o manifesto agora e apenas um indice de nomes e tamanhos (sem SHA256). Preparar uma pasta grande passou de horas para segundos.
- **Gravacao**: copia com buffer de 8 MB e leitura sequencial (mesmo comportamento de uma copia do Windows), com progresso atualizado por tempo.
- **Verificacao padrao = Nenhuma**: nao rele os jogos depois de gravar. `Rapida` confere so o tamanho; `Completa` usa o SHA256 calculado durante a copia (sem reler o mestre inteiro antes).
- **Menos varreduras**: uma unica passada por pendrive para calcular o que falta + espaco usado; removida a conferencia do mestre a cada gravacao.
- **Menu**: o resumo do mestre usa o manifesto em vez de varrer a pasta a cada tela.
- **Loop de progresso**: checagem de pendrive desconectado a cada 5 s (menos consultas ao Windows).

## Kit PS2 - 2026-11-28

- **Preparar**: `Master` so e salvo no `config.ini` depois de validar que a pasta tem arquivos (antes um caminho vazio/invalido era gravado e ficava valendo).
- **Manifesto**: arquivo que desaparece ou esta em uso durante a geracao agora gera mensagem clara e **nao** salva manifesto parcial (antes abortava com erro cru de caminho). Rode Preparar de novo apos parar de mover arquivos.
- **Gravacao**: se o pendrive cair durante a copia, o motor para na hora e registra "destino desconectado" (antes seguia tentando e gerava erros confusos nos arquivos seguintes).
- **Docs/opcao 8**: `PastaCD` corrigido para "pasta de CD na RAIZ do pendrive" (nao era subpasta de `PastaDestino`) no `config.exemplo.ini`, no `config.ini` gerado e nos prompts.

## Kit PS2 - 2026-11-27

- **Pasta mestre ja existente**: `Invoke-Gravar` nao assume `Desktop\PS2Master`; mestre nao encontrado -> pede localizacao da pasta JA EXISTENTE, salva `Master` no `config.ini`, recria manifesto, nao obriga copiar; `$script:Master`/`$Master` consistentes; erro claro se ainda nao existir.
- **USBExtreme**: `UsbExtreme=Sim` grava `ul.*` na RAIZ (padrao `Nao` ignora); opcao 8/config; mirror nao toca `ul.*`.
- **SomenteISO**: `SomenteISO=Sim` copia so `.iso`/`.zso` (padrao `Nao`); opcao 8/config.
- **PastaCD** editavel na opcao 8.

- **USB HDD/SSD**: destino aceita `Removable` + `Fixed USB` (nunca disco de sistema/boot; `BusType USB`; limite de tamanho maior para fixo). Listagem inclui USB fixo. FAT32 removivel segue padrao.
- **exFAT**: `SistemaArquivos=FAT32` (padrao) ou `exFAT` (OPL 1.2+); exige pendrive FAT32 ou exFAT; formata em `Format-Volume`; **sem limite de 4 GB** quando exFAT; opcao 8/config. (4 GB continua valendo no FAT32.)
- **SepararCD**: `SepararCD=Sim` separa jogos de CD (pasta `PastaCD` (padrao `CD`) na raiz) de DVD; `DetectarTipoMidia` (pasta origem CD/DVD, ZSO, ISO9660 `CD001`, UDF `NSR0`, padrao DVD). Opcao 8/config. Default `Nao`.
- **Preparar** (mestre): pasta ja existente e padrao; aponta localizacao; nada copiado por padrao; gera manifesto; NAO copiado de pendrive; diretorio ja existente no PC; pergunta primeiro onde e a pasta. **Destino** `DVD` (ou `PastaDestino`): verifica se ja existe; se sim, ignora criacao e usa a existente.
- Correcao `.bat` `PS2\PS2`, `$script:Verificar`/`$script:Paralelo`, analyzer limpo, docs sincronizados.
- Correcao: `.bat` internos do PS2 (`DIAGNOSTICO-PS2`, `FORMATAR-COMO-ADMIN-PS2`, `TESTAR-PENDRIVE-PS2`) apontavam para `PS2\PS2\...`; corrigido para `%~dp0DuplicarPendrivePS2.ps1`.
- Correcao: opcao 8 (Configurar) - Verificacao e Pendrives em paralelo agora aplicam na sessao atual (`$script:Verificar` / `$script:Paralelo`) e ficam salvos no `config.ini`.
- Versao separada do kit para gravar jogos de PS2 (para OPL) em pendrive FAT32 (padrao) ou exFAT.
- Preparacao: pasta de jogos (mestre) com manifesto SHA256; **pasta ja existente e padrao; aponta a localizacao (nada copiado por padrao); nao e igual ao kit de musica**; NAO copiado de pendrive; pergunta primeiro onde e a pasta.
- Gravacao: **pasta destino no pendrive (padrao DVD) verificada - se ja existe, ignora criacao e usa a existente; senao, cria; idem no formatar**; FAT32 (padrao) ou exFAT; copia os jogos para ela.
- Limite de 4 GB: em FAT32 jogos maiores nao cabem; o kit avisa, ignora e sugere USBExtreme/exFAT; **com exFAT nao aplica o limite de 4 GB**.
- Arquivos USBExtreme (ul.*) ignorados na gravacao na pasta DVD.
- Novos modos: Checagem, Status, Diagnostico, Configurar (pasta destino, mestre, volume, paralelo).

## v1.0.4 - 2026-11-27

- Opcao de verificacao na hora de gravar (Completa/Rapida/Nenhuma) antes de comecar
- Detecao automatica do pendrive mais cheio como origem (usa o que tem mais de 1GB usado)
- Ao preparar, o kit mostra o pendrive detectado e pede Enter para confirmar (ou digite outra letra)
- Caminho padrao do mestre na Area de Trabalho (`Desktop\PendriveMaster`)
- `config.ini` gravado em UTF8 (evita corromper caminhos com acento)
- Limite de erros de copia elevado de 100 para 1000
- Porcentagem pode chegar a 100% (era travada em 99 durante a copia)
- Removida exigencia de barramento USB em `Assert-DestinoSeguro`
- Detecta pendrive desconectado no meio da gravacao/verificacao e marca como FALHOU
- Opcao no Preparar: importar pasta mestre ja existente no computador
- Criacao automatica da pasta mestre com mensagem de confirmacao

## v1.0.3 - 2026-11-27

## v1.0.2 - 2026-11-27

- Caminho padrão do mestre movido para a Área de Trabalho (`Desktop\PendriveMaster`), fica visível ao cliente
- `config.ini` gravado em UTF8 (evita corromper caminhos com acento)
- Limite de erros de copia elevado de 100 para 1000
- Porcentagem pode chegar a 100% (era travada em 99 durante a copia)
- Removida exigencia de barramento USB em `Assert-DestinoSeguro` (aceita pendrives/hubs que relatam outro tipo)
- Detecta pendrive desconectado no meio da gravacao/verificacao e marca como FALHOU
- Nova opcao no Preparar: importar pasta mestre ja existente no computador (sem precisar copiar de pendrive)
- Criação automática da pasta mestre com mensagem de confirmação

## v1.0.1 - 2026-11-27

## v1.0.0 - 2026-11-27

- Kit portátil em PowerShell para Windows (sem dependências externas).
- Preparação: copia a origem para pasta mestre no SSD e gera `manifest.csv` com SHA256.
- Gravação em paralelo em vários pendrives, com porcentagem, MB/s e tempo estimado.
- Verificação completa (tamanho + SHA256) por manifesto.
- Pré-checagem de compatibilidade FAT32/rádio (limite de itens, nomes inválidos, caminhos longos, formatos).
- Teste de pendrive (velocidade/integridade) e teste de capacidade.
- Formatação FAT32/MBR (como Administrador).
- Ejeção segura dos pendrives OK, beep/título de janela com progresso.
- Relatórios em `logs/`, `config.ini`, menu `.bat` e modo CLI.
