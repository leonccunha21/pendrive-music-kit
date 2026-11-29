# Melhorias recomendadas — Kit de transferência PS2

Este documento registra as melhorias técnicas recomendadas para acelerar a gravação de jogos ISO/ZSO em pendrives, sem comprometer a integridade dos arquivos nem a compatibilidade com o OPL.

## Status de implementação (atualizado)

- **P1 Medir antes de alterar:** `-Modo Testar` agora gera relatório em `logs/teste_*.txt` e evento JSONL `TESTE_PENDRIVE` com escrita/leitura MB/s, modelo, FS, offset MBR e capacidade. O benchmark real ainda depende do hardware do usuário (execute em cada pendrive/porta).
- **P2 Motores de cópia:** implementado `MotorCopia=FileStream` (padrão, estável) e `MotorCopia=Robocopy` (experimental, `/J` por arquivo, fallback se `robocopy.exe` ausente). `BufferMB` configurável (4-64, padrão 16) para FileStream. Seleção por config/CLI/menu; padrão preservado.
- **P3 Trabalho desnecessário no destino:** varredura de espelho mede tempo de preparação (`PrepSeg`) e pula escopo vazio; relatório/log mostram preparação vs cópia. Proteção de exclusão/espelhamento mantida.
- **P4 Telemetria:** relatório de gravação inclui motor, buffer, FS/bus/modelo, bytes efetivamente gravados, Prep/Copia/Total, MB/s médio, contagens e avisos; log por pendrive inclui MB/s por arquivo. JSONL registra telemetria em `GRAVAR_FIM`.
- **P5 Segurança/integridade:** ordem de escrita preservada (fecha streams, valida tamanho, finaliza hash, mtime, checkpoint `copiado` só em sucesso; erro remove parcial). Checkpoint/retomada mantidos. Testes automatizados cobrem telemetria; testes de desconexão/falta de espaço/arquivo em uso permanecem validação manual/hardware.
- **P6 Recomendações de uso/hardware:** mantidas abaixo e expostas na Ajuda do kit.
- **Segurança (correção crítica):** `Espelhar=Nao` é agora o padrão; o kit nunca apaga arquivos extras do pendrive sem `Espelhar=Sim` **e** confirmação digitando `APAGAR`. O painel sempre exibe `Falta`/`Falta jogo` (a coluna era descartada pelo `Format-Table -AutoSize` em consoles de 80 colunas).

**Importante:** nenhuma alegação de ganho de velocidade é feita sem benchmark no hardware real. Compare antes/depois com o mesmo PC, mesmos arquivos e mesmo pendrive.

## Cenário de referência

- Origem: HDD (disco rígido).
- Destino: um pendrive por vez.
- Interface informada: USB 2.0.
- Jogos: arquivos ISO.
- Volume aproximado: 100 GB.
- Desempenho relatado: cerca de 2–5 MB/s; a transferência completa leva mais de 8 horas.

**Diagnóstico inicial:** 100 GB em 8 horas equivale a aproximadamente 3,5 MB/s. Isso é baixo para uma cópia sequencial, mas não prova que o script seja o gargalo. O pendrive, a porta/controladora USB, o HDD de origem, o sistema de arquivos e o antivírus também podem limitar a taxa. Nenhuma alteração de software consegue superar a velocidade real de gravação do dispositivo.

## Prioridade 1 — medir antes de alterar o motor

1. Executar o teste integrado do kit em cada pendrive:
   ```powershell
   .\DuplicarPendrivePS2.ps1 -Modo Testar -Drives F -TesteMB 256
   ```
   Substituir `F` pela letra correta. O teste grava e lê um arquivo temporário de 256 MB, compara os dados e remove o arquivo ao terminar. É necessário espaço livre suficiente.
2. Registrar a velocidade de escrita e leitura informadas pelo teste.
3. Repetir o teste em outra porta USB, preferencialmente uma porta traseira conectada diretamente à placa-mãe, sem hub.
4. Se possível, repetir com outro pendrive conhecido por ter boa escrita sustentada.
5. Fazer um teste de cópia com o mesmo arquivo ISO grande, anotando tempo e velocidade média.

**Interpretação:** se o teste do pendrive também ficar em 2–5 MB/s, o limite provavelmente está no pendrive ou no caminho USB. Se o teste for bem mais rápido que a cópia real, investigar o HDD de origem, o antivírus, a varredura do destino e o motor de cópia.

## Prioridade 2 — comparar motores de cópia

Implementar uma opção experimental de motor, mantendo o motor atual como padrão até os testes demonstrarem vantagem:

- **FileStream atual:** manter como referência e opção de retorno.
- **Robocopy para arquivos grandes:** testar cópia reiniciável e sem buffer (`/J`), com log próprio e tratamento explícito do código de saída. Não assumir que será mais rápido em todo pendrive.
- **FileStream sequencial otimizado:** comparar tamanhos de buffer diferentes em teste controlado. O motor atual já usa blocos de 16 MB e buffers de FileStream de 4 MB; aumentar esses valores sem benchmark pode não trazer ganho.
- Executar os testes com o mesmo conjunto de ISOs, mesma origem, mesmo pendrive e mesmas condições. Comparar MB/s sustentados, tempo total, erros e integridade.

A seleção do motor deve ser configurável e o motor atual deve continuar disponível como fallback.

## Prioridade 3 — reduzir trabalho desnecessário no destino

- Revisar a varredura de arquivos do modo espelho e evitar percorrer novamente a árvore quando nenhuma operação de espelhamento/exclusão for necessária.
- Manter a retomada por checkpoint e a comparação de metadados para não regravar arquivos já concluídos.
- Evitar consultas repetidas de metadados para o mesmo arquivo durante uma única execução.
- Exibir no relatório quanto tempo foi gasto em preparação/varredura e quanto tempo foi gasto na cópia efetiva.

Não remover a proteção contra exclusões nem alterar o comportamento de espelhamento sem uma opção explícita do usuário.

## Prioridade 4 — telemetria que identifique o gargalo

Registrar no relatório final:

- Motor de cópia utilizado e tamanho de buffer.
- Tempo de preparação, cópia e finalização.
- MB/s médio geral e por arquivo.
- Quantidade de arquivos, bytes copiados, ignorados, repetidos e com falha.
- Velocidade do teste integrado do pendrive, quando executado.
- Sistema de arquivos do destino (FAT32/exFAT) e tipo de unidade detectado.
- Avisos de arquivos grandes incompatíveis com FAT32.

A medição deve usar bytes efetivamente gravados e tempo decorrido, sem confundir progresso de leitura com velocidade de escrita.

## Prioridade 5 — segurança e integridade

- Manter o padrão de verificação pós-cópia como está configurado pelo usuário; SHA-256 completo deve continuar opcional porque reler 100 GB aumenta bastante o tempo.
- Não marcar um arquivo como concluído antes de fechar os streams e confirmar que a escrita terminou sem erro.
- Em caso de falha, manter o checkpoint coerente e permitir retomar sem apagar arquivos válidos.
- Testar desconexão do pendrive, falta de espaço, arquivo em uso, erro de leitura na origem e falha durante a escrita.
- Nunca formatar, apagar arquivos extras ou trocar o sistema de arquivos sem confirmação explícita.

## Prioridade 6 — recomendações de uso e hardware

- Conectar o pendrive diretamente a uma porta USB do computador; evitar hubs sem alimentação.
- Em desktop, testar portas traseiras. Em notebook, testar outra porta física.
- Não usar o parâmetro de cópias paralelas para tentar acelerar um único pendrive: essa opção é destinada a vários destinos simultâneos e pode piorar o desempenho quando aplicada ao mesmo dispositivo.
- Fechar programas que estejam lendo ou gravando no HDD/pendrive e evitar abrir a unidade no Explorer durante a transferência.
- Se o pendrive tiver escrita sustentada baixa, testar outro modelo. A velocidade anunciada na embalagem costuma ser máxima/pico e não garante escrita contínua.
- Se o HDD de origem estiver muito ocupado, com erros ou conectado pela mesma controladora USB 2.0, medir sua leitura separadamente.

## Plano de implementação sugerido

1. Adicionar benchmark comparativo sem alterar o motor padrão.
2. Coletar resultados reais em pelo menos dois pendrives e duas portas.
3. Implementar o motor alternativo que vencer os testes, com fallback para o motor atual.
4. Otimizar a preparação/varredura somente após medir seu custo.
5. Validar retomada, integridade e compatibilidade com FAT32/exFAT e OPL.
6. Atualizar o README e este documento com resultados medidos, incluindo hardware e condições do teste.

## Critério para considerar a otimização concluída

A melhoria só deve ser considerada comprovada quando, no mesmo computador, com os mesmos arquivos e o mesmo pendrive, houver redução reproduzível do tempo total sem aumento de erros e sem corrupção dos jogos. Registrar os valores antes/depois em MB/s e duração total.

**Importante:** este arquivo é um plano técnico de melhorias. Ele não afirma que o motor de cópia já foi substituído nem promete um ganho de velocidade antes dos benchmarks no hardware real.
