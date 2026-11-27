# Changelog

## Kit PS2 - 2026-11-27

- Versao separada do kit para gravar jogos de PS2 (para OPL) em pendrive FAT32.
- Preparacao: pasta de jogos (mestre) com manifesto SHA256 (copiar de origem ou apontar pasta existente).
- Gravacao: exige FAT32, cria pasta destino no pendrive (padrao DVD) e copia os jogos para ela.
- Limite de 4 GB: jogos maiores nao cabem em FAT32; o kit avisa, ignora e sugere USBExtreme/exFAT.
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
