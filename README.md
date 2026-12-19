# Kit para duplicar pendrives de musica

[![CI](https://github.com/leonccunha21/pendrive-music-kit/actions/workflows/ci.yml/badge.svg)](https://github.com/leonccunha21/pendrive-music-kit/actions/workflows/ci.yml)

Kit portatil para copiar uma colecao de musica (milhares de MP3) para varios
pendrives de 16 GB, com **copia unica** para o SSD e gravacao **em paralelo**,
mostrando porcentagem, velocidade e tempo restante.

Nao precisa instalar nada: usa o PowerShell que ja vem no Windows 10/11.

## Versao PS2 (jogos)

Existe uma versao separada do kit para gravar jogos de PS2 (para usar com o
Open PS2 Loader) em pendrive **exFAT** (padrao; OPL 1.2+) ou **FAT32** (OPL antigo).

- Arquivo principal: `PS2/DuplicarPendrivePS2.ps1` (menu proprio).
- Abre em: `ABRIR-KIT-PS2.bat` (raiz) ou `PS2/ABRIR-KIT-PS2.bat`.

Resumo do fluxo novo:

1. **Preparar**: aponte a **localizacao da pasta de jogos que ja existe**
   (mestre; ISO/ZSO) - nada e copiado por padrao; o kit gera o manifesto
   (nada copiado de pendrive; pasta ja existente no PC). 
2. **Gravar** nos pendrives, que ficam formatados no `SistemaArquivos` configurado (padrao **exFAT**/MBR; **FAT32** para OPL antigo).
3. Os jogos sao copiados para a pasta **DVD** no pendrive (padrao; configurar
   em `PastaDestino` no `config.ini`). Se `DVD` ja existir, usa a existente;
   senao, cria. `SistemaArquivos=exFAT` (padrao) ou `FAT32`; `SepararCD=Sim`
   separa jogos de CD (subpasta `CD`) de DVD. Aceita pendrive e **USB HDD/SSD**.
   Copia com buffer de 8 MB, repete arquivo com falha, pre-aloca tamanho,
   retoma por tamanho+data e grava checkpoint; impede suspensao do PC.
   **Nunca apaga arquivos por padrao:** `Espelhar=Nao` mantem qualquer jogo
   que ja esteja no pendrive e nao esteja no mestre. Com `Espelhar=Sim` a
   pasta vira espelho exato do mestre, mas o kit mostra quantos arquivos/GB
   serao removidos e exige digitar `APAGAR`.
4. **Verificar** (opcional) depois da gravacao. Padrao **Nenhuma**; `Rapida`
   confere tamanho; `Amostra` SHA256 em 1/10; `Completa` SHA256 de tudo.
5. **Motor/telemetria**: `MotorCopia=FileStream` (padrao) ou `Robocopy`
   (experimental, `/J`); `BufferMB=4-64`. Relatorio/log registram preparacao,
   copia, total, bytes gravados e MB/s medio. Use opcao 4 (teste 256MB) para
   medir gargalo real antes de trocar motor/buffer.

Ponto importante: com **exFAT** (padrao, OPL 1.2+) nao ha limite de 4 GB —
jogos DVD9 gravam direto. Em **FAT32** nao ha arquivo acima de 4 GB: o kit
detecta e avisa, e para esses jogos use USBExtreme (OPLUtil/USBUtil, com os
arquivos `ul.*` na raiz) ou volte para exFAT.

Guia completo: `PS2/LEIA-ME.txt`.

## Como usar (menu)

Clique duas vezes em **ABRIR-KIT.bat**.

```
   Mestre   : C:\Users\Leo\Desktop\PendriveMaster
              3214 arquivos, 14,46 GB - manifesto OK
   Pendrives: F:, G:

   1 - Preparar mestre (copia a origem para o SSD, uma vez)
   2 - Gravar pendrives
   3 - Verificar pendrives
   4 - Testar pendrive (velocidade e integridade)
   5 - Formatar pendrive FAT32/MBR (precisa Admin)
   6 - Status das unidades
   7 - Recriar manifesto do mestre
   8 - Configurar kit (pasta do mestre, paralelo, verificacao)
   9 - Diagnostico
   C - Compatibilidade FAT32/radio (pre-checagem)
   O - Organizador de musicas (limpar nomes, duplicatas, Title Case)
   A - Ajuda
   0 - Sair
```

### 1. Preparar (uma vez)

1. Conecte o pendrive com a colecao original.
2. Opcao **1**. O kit lista as unidades e sugere a que tem mais conteudo.
3. Ele copia tudo para a pasta mestre (padrao: `Area de Trabalho\PendriveMaster` do usuario; mude com a opcao 8 ou `-Master`) e gera o `manifest.csv` com SHA256.

Depois disso o pendrive original pode ser desconectado.

### 2. Gravar

1. Conecte 4 a 6 pendrives.
2. Opcao **2**. O kit lista os pendrives e voce escolhe (`1,2,3`, `F,G` ou `T`).
3. Antes de comecar ele mostra, por pendrive:

```
  Pendrive Capacidade      Livre              Ja tem             Falta  Acao
  F:           15,22 GB    0,83 GB   3188 arq. (14,38 GB)    0 arq.  completo
  H:           15,22 GB   14,90 GB      0 arq. (0 MB)    3188 arq.  gravar
```

4. Durante a gravacao:

```
  Pendrive  Fase        %   MB/s   Tempo     Falta   Obs
  F:        Copiando   45    9,8  00:07:12   00:08:50
  G:        Verificando 80     --  00:21:03   00:05:11
```

5. Ao terminar, o kit apita, mostra o resultado e oferece **ejetar com seguranca** os pendrives `OK`.
   Um `relatorio_*.txt` e gravado na pasta `logs`.

### 3. Verificar

Opcao **3**. Le cada pendrive e compara **tamanho + SHA256** de cada arquivo
com o manifesto. E o teste que pega pendrive falsificado, corrompido ou copia
incompleta. Com `Verificar=Amostra` ele confere o tamanho de todos os arquivos
e o SHA256 de 1 em cada 10 (bem mais rapido, quase tao bom).

### 4. Testar pendrive

Opcao **4** grava e le de volta um arquivo de teste e mostra a velocidade real
de escrita e leitura. A variante **teste completo de capacidade** grava o
pendrive inteiro (demora) e descobre **capacidade falsa**: se a gravacao parar
antes do fim, o pendrive nao tem o tamanho que diz ter.

### Compatibilidade (opcao C)

Opcao **C** faz uma pre-checagem da colecao: total de itens (alerta se passar de
~999, limite comum em radios antigos), nomes invalidos no FAT32, caminhos muito
longos e formatos que alguns radios nao tocam (.m4a/.wma/.aac/.flac/.ogg/.wav).
Gera relatorio em `logs\compatibilidade_*.txt`.

### Organizador de musicas (opcao O)

Abre o `organizador-musicas\HUD_Musicas.bat` (ou `ABRIR-ORGANIZADOR.bat` na raiz
do kit). Ele limpa numeros/prefixos dos nomes das pastas e das faixas, remove
duplicatas e padroniza Title Case na colecao, **antes** de preparar o mestre.

- Faca backup antes: o script 03 apaga duplicatas de verdade.
- Se algum arquivo ficar sem extensao (versoes antigas do organizador tinham
  esse bug, ja corrigido), a opcao **23** do HUD (`restaurar_extensoes.ps1`)
  devolve o `.mp3` conferindo o cabecalho ID3/MPEG do arquivo.
- Linha de comando: `.\DuplicarPendrive.ps1 -Modo Organizador`.

### 5. Formatar (FAT32/MBR)

Opcao **5**, ou clique em **FORMATAR-COMO-ADMIN.bat** (pede permissao do
Windows). Formata em **FAT32 com particao MBR**, o mais compativel com radios de
carro. **Apaga tudo** do pendrive; o script pede para digitar `APAGAR`.

## Linha de comando (avancado)

```powershell
.\DuplicarPendrive.ps1 -Modo Preparar -Origem E:\
.\DuplicarPendrive.ps1 -Modo Gravar -Drives F,G,H,I -Paralelo 4 -Verificar Completa
.\DuplicarPendrive.ps1 -Modo Verificar -Drives F,G
.\DuplicarPendrive.ps1 -Modo Testar -Drives F -TesteMB 256
.\DuplicarPendrive.ps1 -Modo Testar -Drives F -TesteCapacidade
.\DuplicarPendrive.ps1 -Modo Formatar -Drives F,G          # como Administrador
.\DuplicarPendrive.ps1 -Modo Status
.\DuplicarPendrive.ps1 -Modo Diagnostico
.\DuplicarPendrive.ps1 -Modo Compatibilidade
```

- `-Simular` mostra o que seria feito, sem copiar/formatar.
- `-Forcar` nao pede confirmacao (use com cuidado).
- `-Master D:\PendriveMaster` usa outra pasta como mestre.
- `-Verificar Nenhuma` grava sem conferir (mais rapido, menos seguro).

## Configuracao (config.ini)

```ini
Master=C:\PendriveMaster
Verificar=Completa
Paralelo=4
```

Edite com o Bloco de Notas ou use a opcao 8 do menu. Se voce levar o kit para
outro PC com um HD externo contendo o mestre, basta apontar `Master=` para ele.

## Por que o kit e rapido

Exemplo medido em um PC Windows com pendrives USB 2.0 genericos:

| Item | Valor |
|---|---|
| Conteudo | 14,38 GB, 3.197 arquivos (media 4,6 MB) |
| Leitura do pendrive de origem | 23 MB/s |
| Gravacao sequencial no pendrive | 12 a 15 MB/s |
| `robocopy` do SSD para o pendrive | 4,2 MB/s (0,6 a 0,8 com `/J` e `/MT`) |
| **Motor deste kit** | **10 a 12 MB/s** |

O gargalo nao era o pendrive: era o `robocopy`, que gasta ~3x mais tempo por
arquivo e piora muito com `/J` (sem buffer) e `/MT` (varias threads brigando
pelo mesmo controlador USB). O kit usa copia propria, com buffer de 1 MB, uma
passada por arquivo e uma thread por pendrive.

Tempo tipico: **~25 a 35 min por pendrive** para gravar 14,38 GB, mais ~20 min
para verificar. Em lotes de 4 a 6 pendrives, 10 pendrives ficam em ~1h30 a 2h.

## Compatibilidade com radio de carro

- **FAT32 + MBR** e o mais seguro para radios antigos e novos.
- **16 GB** e um tamanho seguro (muitos radios antigos nao leem acima de 32 GB).
- **Limite de arquivos**: varios aparelhos antigos leem no maximo **999
  arquivos/pastas**. Esta colecao tem **3.188 arquivos**. Se o radio for antigo,
  teste um pendrive antes: ele pode mostrar so uma parte.
- **Formatos**: MP3 e o mais universal. Ha **32 .m4a e 5 .wma** que podem nao
  tocar em aparelhos antigos.
- **Capas de album**: a colecao tem 138 JPG ocultos (`AlbumArt*`, `Folder.jpg`).
  Eles sao copiados e ajudam radios que mostram capa.
- **Acentos**: normalmente nao impedem a reproducao, mas podem aparecer errados
  no display.
- **Ordem**: muitos radios tocam na ordem de gravacao ou pelo nome. Se a ordem
  importa, numere as pastas (`01 - ...`, `02 - ...`).

## Cuidados

- **Pendrive falsificado**: `VendorCo ProductCode` e um nome generico comum em
  pendrives de capacidade falsa. Use o teste completo (opcao 4) em um pendrive
  suspeito antes de gravar os outros.
- **Nao use hub USB sem fonte.** Prefira as portas traseiras da placa-mae.
  4 a 6 pendrives por vez.
- **Antivirus**: escanear 14 GB a cada copia derruba a velocidade. Se possivel,
  exclua `C:\PendriveMaster` e as letras dos pendrives da protecao em tempo real.
- **Energia USB**: em Opcoes de Energia use Alto Desempenho e desative
  "Suspensao seletiva USB".
- **Nao abra as pastas no Explorer** durante a copia (gera miniatura e
  indexacao).
- **Nao retire o pendrive** antes de aparecer `OK`.

## Arquivos gerados

- `Area de Trabalho\PendriveMaster` (padrao; configuravel) - copia mestre no SSD.
- `manifest.csv` - caminho, tamanho e SHA256 de cada arquivo.
- `config.ini` - configuracao do kit.
- `logs\preparar_*.log` - resumo da copia mestre.
- `logs\gravar_<letra>_*.log` - resumo da copia de cada pendrive.
- `logs\copiar_<letra>.json` - copiados, aproveitados, apagados, erros.
- `logs\verificar_<letra>.json` - resultado da verificacao (ate 200 falhas).
- `logs\relatorio_*.txt` - resumo final de cada rodada.
- `logs\compatibilidade_*.txt` - relatorio da pre-checagem FAT32/radio.

## ZIPs portateis

- `PendriveKit-Portatil.zip` - inclui o kit + `manifest.csv` desta colecao (bom para verificar esta mesma colecao em outro PC; para gravar, leve tambem a pasta mestre ou rode Preparar).
- `PendriveKit-Portatil-LIMPO.zip` - so o programa/config padrao/LEIA-ME, sem manifesto nem dados da colecao. Ideal para levar para outro PC e usar com outra colecao. Gerado automaticamente pelo CI a cada tag `v*` (aba Releases); o Portatil com manifesto continua manual, porque o `manifest.csv` nao vai para o git.

## Se algo falhar

- **"Mestre nao encontrado"**: rode a opcao 1 (Preparar).
- **"Mestre inconsistente com o manifesto"**: a pasta mestre foi alterada.
  Rode a opcao 7 (Recriar manifesto) ou a opcao 1 de novo.
- **"SEM ESPACO"**: o pendrive nao tem espaco para o que falta. Ele precisa de
  14,38 GB livres (ou menos, se ja tiver parte da colecao).
- **FALHOU na copia**: veja `logs\copiar_<letra>.json` e
  `logs\gravar_<letra>_*.log`. Rode de novo: o que ja foi copiado e aproveitado.
- **FALHOU na verificacao**: veja `logs\verificar_<letra>.json`. Se forem muitos
  arquivos, o pendrive pode ser falsificado/defeituoso. Troque-o.
- **Formatar nao funciona**: use `FORMATAR-COMO-ADMIN.bat` e aceite o pedido de
  permissao do Windows.
## Licenca

[MIT](LICENSE)
