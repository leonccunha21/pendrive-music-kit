# Changelog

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
