#Requires -Version 5.1
<#
  DuplicarPendrivePS2.ps1 - kit para gravar jogos de PS2 (OPL) em varios pendrives.

  O que ele faz:
    1) Copia a pasta de jogos UMA vez para o SSD (pasta mestre) ou usa uma
       pasta que ja existe no computador.
    2) Grava os jogos em varios pendrives (exFAT por padrao) ao mesmo tempo,
       dentro da pasta DVD (configuravel), mostrando porcentagem, velocidade
       e tempo.
    3) Pode conferir tamanho (Rapida) ou SHA256 (Completa) - opcional.
    4) Testa pendrive (velocidade e integridade) e formata em exFAT/MBR
       (ou FAT32/MBR se SistemaArquivos=FAT32).

  Requisitos do PS2/OPL:
    - Pendrive em exFAT (OPL 1.2+) ou FAT32 (particao MBR).
    - Jogos em ISO ou ZSO dentro da pasta DVD.
    - Arquivos maiores que 4 GB NAO cabem em FAT32. No modo exFAT eles sao
      gravados normalmente; no FAT32, converta para USBExtreme
      (OPLUtil/USBUtil).

  Uso normal: clique duas vezes em ABRIR-KIT-PS2.bat e use o menu.

  Uso avancado (linha de comando):
    .\DuplicarPendrivePS2.ps1 -Modo Preparar -Master D:\JogosPS2
    .\DuplicarPendrivePS2.ps1 -Modo Gravar -Drives F,G,H -Paralelo 1 -Verificar Nenhuma
    .\DuplicarPendrivePS2.ps1 -Modo Gravar -PastaDestino DVD
    .\DuplicarPendrivePS2.ps1 -Modo Gravar -Drives F -Espelhar Nao  (padrao: mantem extras)
    .\DuplicarPendrivePS2.ps1 -Modo Gravar -Drives F -Espelhar Sim  (pede APAGAR)
    .\DuplicarPendrivePS2.ps1 -Modo Verificar -Drives F,G
    .\DuplicarPendrivePS2.ps1 -Modo Testar -Drives F -TesteMB 256
    .\DuplicarPendrivePS2.ps1 -Modo Formatar -Drives F,G      (como Administrador)
    .\DuplicarPendrivePS2.ps1 -Modo Status
    .\DuplicarPendrivePS2.ps1 -Modo Checagem
    .\DuplicarPendrivePS2.ps1 -Modo Diagnostico

  -Simular mostra o que seria feito, sem copiar/formatar.
  -Forcar  nao pede confirmacao (use com cuidado).
#>
[CmdletBinding()]
param(
    [ValidateSet('Menu','Preparar','Gravar','Verificar','Testar','Formatar','Status','Diagnostico','Checagem','Ajuda')]
    [string]$Modo = 'Menu',
    [string]$Origem = '',
    [string]$Master = '',
    [string]$PastaDestino = '',
    [string[]]$Drives = @(),
    [int]$Paralelo = 0,
    [ValidateSet('Auto','Nenhuma','Rapida','Completa','Amostra')]
    [string]$Verificar = 'Auto',
    [int]$TesteMB = 256,
    [switch]$TesteCapacidade,
    [ValidateSet('Auto','FileStream','Robocopy')]
    [string]$MotorCopia = 'Auto',
    [int]$BufferMB = 0,
    [ValidateSet('Auto','Sim','Nao')]
    [string]$Espelhar = 'Auto',
    [switch]$Forcar,
    [switch]$Simular
)

$ErrorActionPreference = 'Stop'

$script:Root = $PSScriptRoot
if (-not $script:Root) { $script:Root = Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $script:Root) { $script:Root = (Get-Location).Path }
$script:LogDir = Join-Path $script:Root 'logs'
$script:ConfigPath = Join-Path $script:Root 'config.ini'
$script:Manifest = Join-Path $script:Root 'manifest.csv'
$script:ManifestAtivo = ''
$script:TamanhoAtivo = 0L
$script:TotalJogos = 0
$script:Falhas = 0
$script:SessionId = ''
$script:EventLog = ''
$script:TranscriptPath = ''
$script:TranscriptStarted = $false
$script:Version = '1.5.0'
$script:LimiteFAT32 = 4294967295L
if (-not (Test-Path -LiteralPath $script:LogDir)) { New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null }

# ----------------------------------------------------------------------------
#  Evitar suspensao do Windows durante copia/verificacao longa
# ----------------------------------------------------------------------------

$script:SleepHelper = $null

function Enable-SemSuspensao {
    # Impede o Windows de suspender/hibernar durante uma operacao longa.
    if ($script:SleepHelper) { return }
    try {
        if (-not ('PendriveKit.Sleep' -as [type])) {
            Add-Type -Namespace PendriveKit -Name Sleep -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
public static extern uint SetThreadExecutionState(uint esFlags);
'@
        }
        $script:SleepHelper = [PendriveKit.Sleep]
        # ES_CONTINUOUS (0x80000000) | ES_SYSTEM_REQUIRED (0x00000001)
        [void]$script:SleepHelper::SetThreadExecutionState(0x80000001)
    } catch { }
}

function Disable-SemSuspensao {
    if (-not $script:SleepHelper) { return }
    try { [void]$script:SleepHelper::SetThreadExecutionState(0x80000000) } catch { }  # ES_CONTINUOUS
    $script:SleepHelper = $null
}

# ----------------------------------------------------------------------------
#  Texto, formatacao e nomes
# ----------------------------------------------------------------------------

function Write-KitLog([string]$Evento, [hashtable]$Dados = @{}) {
    if (-not $script:EventLog) { return }
    try {
        $obj = [ordered]@{
            time = (Get-Date).ToString('o')
            session = $script:SessionId
            event = $Evento
            data = $Dados
        }
        $line = $obj | ConvertTo-Json -Depth 10 -Compress
        $enc = New-Object System.Text.UTF8Encoding($false)
        [IO.File]::AppendAllText($script:EventLog, $line + [Environment]::NewLine, $enc)
    } catch { }
}

function Write-Secao([string]$t) {
    Write-Host ''
    Write-Host ('=' * 72) -ForegroundColor DarkCyan
    Write-Host (" " + $t) -ForegroundColor Cyan
    Write-Host ('=' * 72) -ForegroundColor DarkCyan
    Write-KitLog 'SECAO' @{ Titulo = $t }
}

function Write-Item([string]$t, [string]$cor = 'Gray') {
    Write-Host ("  " + $t) -ForegroundColor $cor
    Write-KitLog 'ITEM' @{ Texto = $t; Cor = $cor }
}

function Format-GB([double]$bytes) {
    if ([math]::Abs($bytes) -ge 1GB) { return ('{0:N2} GB' -f ($bytes / 1GB)) }
    return ('{0:N0} MB' -f ($bytes / 1MB))
}

function Format-Tempo([double]$seg) {
    if ($seg -lt 0 -or [double]::IsNaN($seg)) { return '--' }
    if ($seg -ge 3600) { return ('{0}h{1:00}' -f [int][math]::Floor($seg / 3600), [int](($seg % 3600) / 60)) }
    return ('{0}m{1:00}s' -f [int][math]::Floor($seg / 60), [int]($seg % 60))
}

# Tempo restante a partir de bytes e velocidade. Nunca esconde a coluna.
function New-Eta([double]$bytesRestantes, [double]$mbps) {
    if ($bytesRestantes -le 0) { return '00:00' }
    if ($mbps -le 0.1 -or [double]::IsNaN($mbps)) { return '--' }
    return Format-Tempo (($bytesRestantes / 1MB) / $mbps)
}

# Velocidade suavizada: evita o "--" quando duas amostras seguidas tem o mesmo
# numero de bytes (o arquivo de progresso e escrito a cada 1s, o painel a cada 5s).
function Update-Velocidade($s, [int64]$bytes, $agora) {
    if ($null -eq $s.VelBytes -or $null -eq $s.VelTempo) {
        $s.VelBytes = $bytes
        $s.VelTempo = $agora
        return [double]$s.Vel
    }
    $dt = ($agora - $s.VelTempo).TotalSeconds
    if ($dt -lt 1) { return [double]$s.Vel }
    $inst = (($bytes - $s.VelBytes) / 1MB) / $dt
    if ($inst -lt 0) { $inst = 0 }
    $s.VelBytes = $bytes
    $s.VelTempo = $agora
    $anterior = [double]$s.Vel
    if ($inst -gt $anterior -and $anterior -gt 0) {
        $s.Vel = $inst
    } else {
        $s.Vel = (0.7 * $anterior) + (0.3 * $inst)
    }
    if ($s.Vel -lt 0.1 -and $bytes -gt 0 -and $s.Inicio) {
        $elapsed = ($agora - $s.Inicio).TotalSeconds
        if ($elapsed -gt 1) { $s.Vel = ($bytes / 1MB) / $elapsed }
    }
    return [double]$s.Vel
}

function Truncar-Painel([string]$texto, [int]$max) {
    $t = [string]$texto
    if ($t.Length -le $max) { return $t }
    return $t.Substring(0, [math]::Max(0, $max - 3)) + '...'
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Normalize-PastaDestino([string]$nome) {
    $n = ([string]$nome).Trim()
    $n = $n.Trim('\', '/')
    if (-not $n) { return 'DVD' }
    if ($n -match '[<>:"/\\|?*\x00-\x1F]') { throw "Nome de pasta invalido: '$nome' (nao use \\ / : * ? `" < > |)" }
    if ($n -in @('.', '..')) { throw "Nome de pasta invalido: '$nome'" }
    if ($n.EndsWith(' ') -or $n.EndsWith('.')) { throw "Nome de pasta invalido: '$nome' (nao termine com espaco ou ponto)" }
    if ($n.Length -gt 64) { throw "Nome de pasta muito longo: '$nome'" }
    return $n
}

function Get-NomeDestinoSeguro([string]$nome) {
    $n = ([string]$nome).Trim()
    $n = $n -replace '[<>:"/\\|?*\x00-\x1F]', '_'
    $n = $n.TrimEnd('.', ' ')
    if (-not $n) { $n = 'jogo' }
    $base = [IO.Path]::GetFileNameWithoutExtension($n)
    $ext = [IO.Path]::GetExtension($n)
    if (-not $base) { $base = 'jogo' }
    if ($base -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$') { $base = '_' + $base }
    if ($base.Length -gt 200) { $base = $base.Substring(0, 200).TrimEnd() }
    return ($base + $ext)
}

# ----------------------------------------------------------------------------
#  Configuracao (config.ini na pasta do kit)
# ----------------------------------------------------------------------------

$script:DesktopPath = [Environment]::GetFolderPath('Desktop')

function Invoke-RotacaoLogs {
    param([string]$Pasta = $script:LogDir, [int]$Dias = 30)
    if (-not $Pasta -or -not (Test-Path -LiteralPath $Pasta)) { return }
    $corte = (Get-Date).AddDays(-$Dias)
    Get-ChildItem -LiteralPath $Pasta -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt $corte } | ForEach-Object {
        try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop } catch { }
    }
}

Invoke-RotacaoLogs

function Get-Config {
    $cfg = [ordered]@{
        Master       = (Join-Path $script:DesktopPath 'PS2Master')
        PastaDestino = 'DVD'
        Verificar    = 'Nenhuma'
        Paralelo     = '1'
        NomeVolume   = 'PS2'
        SistemaArquivos = 'exFAT'
        SepararCD    = 'Nao'
        PastaCD      = 'CD'
        UsbExtreme   = 'Nao'
        SomenteISO   = 'Nao'
        MotorCopia   = 'FileStream'
        BufferMB     = '16'
        Espelhar     = 'Nao'
    }
    $chaves = @{
        'master'       = 'Master'
        'pastadestino' = 'PastaDestino'
        'verificar'    = 'Verificar'
        'paralelo'     = 'Paralelo'
        'nomevolume'   = 'NomeVolume'
        'sistemaarquivos' = 'SistemaArquivos'
        'separarcd'    = 'SepararCD'
        'pastacd'      = 'PastaCD'
        'usbextreme'   = 'UsbExtreme'
        'somenteiso'   = 'SomenteISO'
        'motorcopia'   = 'MotorCopia'
        'buffermb'     = 'BufferMB'
        'espelhar'     = 'Espelhar'
    }
    if (Test-Path -LiteralPath $script:ConfigPath) {
        foreach ($linha in (Get-Content -LiteralPath $script:ConfigPath -ErrorAction SilentlyContinue)) {
            $t = ([string]$linha).Trim()
            if (-not $t -or $t.StartsWith('#') -or $t.StartsWith(';')) { continue }
            $pos = $t.IndexOf('=')
            if ($pos -gt 0) {
                $k = $t.Substring(0, $pos).Trim()
                $v = $t.Substring($pos + 1).Trim()
                $canon = $chaves[$k.ToLowerInvariant()]
                if ($canon) { $cfg[$canon] = $v }
            }
        }
    }
    return $cfg
}

function Save-Config($cfg) {
    $linhas = @(
        '# Configuracao do kit PS2. Pode editar com o Bloco de Notas.',
        '# Master       = pasta no SSD onde ficam os jogos (mestre)',
        '# PastaDestino = pasta criada no pendrive (padrao DVD)',
        '# Verificar    = Nenhuma (padrao), Rapida, Amostra ou Completa',
        '# Paralelo     = pendrives ao mesmo tempo (padrao 1 = um por vez)',
        '# NomeVolume   = nome do pendrive ao formatar (ate 11 caracteres)',
        '# SistemaArquivos = exFAT (padrao; requer OPL 1.2+; sem limite de 4GB) ou FAT32 (OPL antigo)',
        '# SepararCD    = Sim/Nao - separa jogos de CD (pasta CD) de jogos de DVD (PastaDestino)',
        '# PastaCD      = pasta de CD na RAIZ do pendrive (padrao CD)',
        '# UsbExtreme   = Sim/Nao - grava arquivos USBExtreme (ul.*) na RAIZ do pendrive (padrao Nao: ignora)',
        '# SomenteISO   = Sim/Nao - copia apenas .iso/.zso (padrao Nao: copia tudo, exceto ul.* e >4GB no FAT32)',
        '# MotorCopia   = FileStream (padrao, estavel) ou Robocopy (experimental; /J por arquivo)',
        '# BufferMB     = tamanho do buffer do FileStream em MB (padrao 16; 4-64). Ignorado no Robocopy.',
        '# Espelhar     = Nao (padrao, SEGURO: nunca apaga arquivos do pendrive).',
        '#                Sim apaga da pasta DVD/CD o que nao estiver no mestre (pede APAGAR).'
    )
    foreach ($k in @($cfg.Keys)) { $linhas += ("{0}={1}" -f $k, $cfg[$k]) }
    Set-Content -LiteralPath $script:ConfigPath -Value $linhas -Encoding UTF8
}

$script:Cfg = Get-Config
if (-not $Master) { $Master = [string]$script:Cfg['Master'] }
if (-not $Master) { $Master = Join-Path $script:DesktopPath 'PS2Master' }
if ($Master.Length -gt 3) { $Master = $Master.TrimEnd('\') }
if (-not $PastaDestino) { $PastaDestino = [string]$script:Cfg['PastaDestino'] }
if (-not $PastaDestino) { $PastaDestino = 'DVD' }
try { $PastaDestino = Normalize-PastaDestino $PastaDestino }
catch {
    Write-Item ("AVISO: " + $_.Exception.Message + " Usando DVD.") 'Yellow'
    $PastaDestino = 'DVD'
}
$script:PastaDestino = $PastaDestino

$script:NomeVolume = [string]$script:Cfg['NomeVolume']
if (-not $script:NomeVolume) { $script:NomeVolume = 'PS2' }
$script:NomeVolume = ($script:NomeVolume -replace '[^A-Za-z0-9 _-]', '').Trim()
if (-not $script:NomeVolume) { $script:NomeVolume = 'PS2' }
if ($script:NomeVolume.Length -gt 11) { $script:NomeVolume = $script:NomeVolume.Substring(0, 11).Trim() }

$script:SistemaArquivos = if ((([string]$script:Cfg['SistemaArquivos']).Trim()) -match '(?i)^exfat$') { 'exFAT' } else { 'FAT32' }
$script:UsaFAT32 = ($script:SistemaArquivos -eq 'FAT32')
$script:MaxFileSize = if ($script:UsaFAT32) { $script:LimiteFAT32 } else { 0L }

$script:MotorCopia = 'FileStream'
$motorRaw = if ($MotorCopia -and $MotorCopia -ne 'Auto') { $MotorCopia } else { [string]$script:Cfg['MotorCopia'] }
if ($motorRaw -match '(?i)^robocopy$') { $script:MotorCopia = 'Robocopy' } else { $script:MotorCopia = 'FileStream' }
$script:BufferMB = 16
$bufRaw = if ($BufferMB -gt 0) { $BufferMB } else { 0 }
if ($bufRaw -le 0) { [void][int]::TryParse(([string]$script:Cfg['BufferMB']), [ref]$bufRaw) }
if ($bufRaw -lt 4) { $bufRaw = 16 }
if ($bufRaw -gt 64) { $bufRaw = 64 }
$script:BufferMB = [int]$bufRaw

# SEGURANCA: por padrao NAO apagar nada do pendrive. Somente Espelhar=Sim
# transforma a pasta de destino em espelho exato do mestre (com confirmacao).
$espRaw = if ($Espelhar -and $Espelhar -ne 'Auto') { $Espelhar } else { [string]$script:Cfg['Espelhar'] }
$script:EspelharAtivo = ($espRaw.Trim().ToLowerInvariant() -in @('sim', '1', 'true', 's', 'yes', 'y'))

$script:SepararCD = ((([string]$script:Cfg['SepararCD']).Trim().ToLowerInvariant()) -in @('sim', '1', 'true', 's', 'yes', 'y'))
$script:PastaCD = 'CD'
try { $script:PastaCD = Normalize-PastaDestino ([string]$script:Cfg['PastaCD']) } catch { $script:PastaCD = 'CD' }
if (-not $script:PastaCD) { $script:PastaCD = 'CD' }

$script:UsbExtreme = ((([string]$script:Cfg['UsbExtreme']).Trim().ToLowerInvariant()) -in @('sim', '1', 'true', 's', 'yes', 'y'))
$script:SomenteISO = ((([string]$script:Cfg['SomenteISO']).Trim().ToLowerInvariant()) -in @('sim', '1', 'true', 's', 'yes', 'y'))

if ($Verificar -eq 'Auto') {
    switch (([string]$script:Cfg['Verificar']).ToLowerInvariant()) {
        'nenhuma' { $Verificar = 'Nenhuma' }
        'rapida' { $Verificar = 'Rapida' }
        'amostra' { $Verificar = 'Amostra' }
        'completa' { $Verificar = 'Completa' }
        default { $Verificar = 'Nenhuma' }
    }
}
if ($Paralelo -le 0) {
    $Paralelo = 0
    [void][int]::TryParse([string]$script:Cfg['Paralelo'], [ref]$Paralelo)
    if ($Paralelo -le 0) { $Paralelo = 1 }
}
if ($Paralelo -gt 8) { $Paralelo = 8 }
if (-not (Test-Path -LiteralPath $script:ConfigPath)) { Save-Config $script:Cfg }

$script:SessionId = '{0}_{1}' -f (Get-Date -Format 'yyyyMMdd_HHmmss'), $PID
$script:EventLog = Join-Path $script:LogDir ("eventos_{0}.jsonl" -f $script:SessionId)
$script:TranscriptPath = Join-Path $script:LogDir ("transcricao_{0}.txt" -f $script:SessionId)
try {
    Start-Transcript -Path $script:TranscriptPath -Append -Force -IncludeInvocationHeader | Out-Null
    $script:TranscriptStarted = $true
} catch {
    $script:TranscriptStarted = $false
    Write-KitLog 'TRANSCRICAO_ERRO' @{ Mensagem = $_.Exception.Message; Tipo = $_.Exception.GetType().FullName; Path = $script:TranscriptPath }
}
Write-KitLog 'SESSAO_INICIO' @{
    Modo = $Modo; Master = $Master; PastaDestino = $script:PastaDestino
    Verificar = $Verificar; Paralelo = $Paralelo; SistemaArquivos = $script:SistemaArquivos
    SepararCD = $script:SepararCD; UsbExtreme = $script:UsbExtreme; SomenteISO = $script:SomenteISO
    LogDir = $script:LogDir; EventLog = $script:EventLog; Transcript = $script:TranscriptPath
}
if ($script:TranscriptStarted) { Write-KitLog 'TRANSCRICAO' @{ Path = $script:TranscriptPath } }
Write-Item ("Log JSONL : " + $script:EventLog) 'DarkGray'
if ($script:TranscriptStarted) { Write-Item ("Transcricao: " + $script:TranscriptPath) 'DarkGray' }

# ----------------------------------------------------------------------------
#  Unidades e selecao
# ----------------------------------------------------------------------------

function Get-LetrasPendrivesRapida {
    # So para o cabecalho do menu: .NET e praticamente instantaneo.
    # WMI (Get-Volume/Get-Partition/Get-Disk) leva ~20 s por aqui e fazia
    # parecer que o menu travou antes de mostrar as opcoes.
    $letras = New-Object System.Collections.Generic.List[string]
    foreach ($d in @([IO.DriveInfo]::GetDrives())) {
        if ($d.DriveType -eq 'Removable' -and $d.Name) { [void]$letras.Add(($d.Name.Substring(0, 1).ToUpper())) }
    }
    return $letras.ToArray()
}

function Get-VolumesRemoviveis {
    $lista = @()
    $vols = @(Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and ($_.DriveType -eq 'Removable' -or $_.DriveType -eq 'Fixed') })
    foreach ($v in ($vols | Sort-Object DriveLetter)) {
        $p = Get-Partition -DriveLetter $v.DriveLetter -ErrorAction SilentlyContinue
        $d = if ($p) { Get-Disk -Number $p.DiskNumber -ErrorAction SilentlyContinue } else { $null }
        if ($v.DriveType -eq 'Fixed') {
            if (-not $d -or [string]$d.BusType -ne 'USB') { continue }
            if ($d.IsBoot -or $d.IsSystem) { continue }
        }
        $lista += [pscustomobject]@{
            Letra    = [string]$v.DriveLetter
            Rotulo   = [string]$v.FileSystemLabel
            FS       = [string]$v.FileSystem
            Bytes    = [int64]$v.Size
            Livre    = [int64]$v.SizeRemaining
            Disco    = if ($p) { [int]$p.DiskNumber } else { -1 }
            OffsetMB = if ($p) { [int][math]::Round($p.Offset / 1MB) } else { -1 }
            Modelo   = if ($d) { [string]$d.FriendlyName } else { '' }
            Saude    = if ($d) { [string]$d.HealthStatus } else { '' }
        }
    }
    return $lista
}

function Get-TodasVolumes {
    $lista = @()
    foreach ($v in (Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and $_.Size -gt 256MB } | Sort-Object DriveLetter)) {
        $lista += [pscustomobject]@{
            Letra  = [string]$v.DriveLetter
            Rotulo = [string]$v.FileSystemLabel
            FS     = [string]$v.FileSystem
            Bytes  = [int64]$v.Size
            Livre  = [int64]$v.SizeRemaining
            Tipo   = [string]$v.DriveType
        }
    }
    return $lista
}

function Normalizar-Letras($lista) {
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($x in @($lista)) {
        foreach ($y in ([string]$x -split ',')) {
            $t = $y.Trim().TrimEnd(':','\').ToUpper()
            if ($t -and -not $out.Contains($t)) { $out.Add($t) }
        }
    }
    return $out.ToArray()
}

function Select-Origem {
    param([string]$Letra = '')

    if ($Letra) {
        $l = $Letra.Trim().TrimEnd(':','\').ToUpper()
        if ($l -notmatch '^[A-Z]$') { throw "Letra de origem invalida: '$Letra'" }
        $v = Get-Volume -DriveLetter $l -ErrorAction SilentlyContinue
        if (-not $v) { throw "Unidade de origem $l`: nao encontrada." }
        return ($l + ':\')
    }

    $vols = @(Get-TodasVolumes)
    if ($vols.Count -eq 0) { throw 'Nenhuma unidade encontrada.' }

    $sugestao = -1
    for ($i = 0; $i -lt $vols.Count; $i++) {
        $v = $vols[$i]
        $usado = $v.Bytes - $v.Livre
        if ($v.Tipo -eq 'Removable' -and $usado -gt 1GB -and ($sugestao -lt 0 -or $usado -gt ($vols[$sugestao].Bytes - $vols[$sugestao].Livre))) { $sugestao = $i }
    }

    Write-Host ''
    Write-Host '  De qual unidade vamos copiar os jogos?' -ForegroundColor Cyan
    Write-Host ('  {0,-3} {1,-5} {2,-16} {3,-7} {4,9} {5,9}  {6}' -f '#','Letra','Rotulo','FS','Usado','Livre','Tipo')
    for ($i = 0; $i -lt $vols.Count; $i++) {
        $v = $vols[$i]
        $marca = if ($i -eq $sugestao) { '  <== provavel' } else { '' }
        Write-Host ('  {0,-3} {1,-5} {2,-16} {3,-7} {4,7:N1}GB {5,7:N1}GB  {6}{7}' -f ($i + 1), ($v.Letra + ':'), $v.Rotulo, $v.FS, (($v.Bytes - $v.Livre) / 1GB), ($v.Livre / 1GB), $v.Tipo, $marca)
    }
    Write-Host ''
    $padrao = if ($sugestao -ge 0) { [string]($sugestao + 1) } else { '' }
    $resp = Read-Host ("  Numero ou letra da origem" + $(if ($padrao) { " [Enter = $padrao]" } else { '' }))
    if (-not $resp) { $resp = $padrao }
    if (-not $resp) { throw 'Nenhuma origem escolhida.' }

    $resp = $resp.Trim()
    $letraFinal = ''
    if ($resp -match '^\d+$') {
        $idx = [int]$resp - 1
        if ($idx -lt 0 -or $idx -ge $vols.Count) { throw 'Numero fora da lista.' }
        $letraFinal = $vols[$idx].Letra
    } else {
        $letraFinal = $resp.TrimEnd(':','\').ToUpper()
    }
    if ($letraFinal -notmatch '^[A-Z]$') { throw "Origem invalida: '$resp'" }
    if (-not (Get-Volume -DriveLetter $letraFinal -ErrorAction SilentlyContinue)) { throw "Unidade $letraFinal`: nao encontrada." }
    return ($letraFinal + ':\')
}

function Select-Destinos {
    param([string]$OrigemLetra = '')

    $masterLetra = ''
    if ($Master -and $Master.Length -ge 1) { $masterLetra = $Master.Substring(0, 1).ToUpper() }
    $vols = @(Get-VolumesRemoviveis | Where-Object { $_.Letra -ne $OrigemLetra -and $_.Letra -ne $masterLetra })
    if ($vols.Count -eq 0) { throw 'Nenhum pendrive removivel encontrado. Conecte os pendrives e tente de novo.' }

    Write-Host ''
    Write-Host '  Pendrives conectados:' -ForegroundColor Cyan
    Write-Host ('  {0,-3} {1,-5} {2,-16} {3,-7} {4,9} {5,9}  {6}' -f '#','Letra','Rotulo','FS','Usado','Livre','Modelo')
    for ($i = 0; $i -lt $vols.Count; $i++) {
        $v = $vols[$i]
        Write-Host ('  {0,-3} {1,-5} {2,-16} {3,-7} {4,7:N1}GB {5,7:N1}GB  {6}' -f ($i + 1), ($v.Letra + ':'), $v.Rotulo, $v.FS, (($v.Bytes - $v.Livre) / 1GB), ($v.Livre / 1GB), $v.Modelo)
    }
    Write-Host ''
    $resp = Read-Host '  Numeros (ex: 1,2,3), letras (ex: F,G) ou T para todos [T]'
    if (-not $resp) { $resp = 'T' }
    $resp = $resp.Trim()

    $letras = New-Object System.Collections.Generic.List[string]
    if ($resp -match '^[Tt]$') {
        foreach ($v in $vols) { if (-not $letras.Contains($v.Letra)) { $letras.Add($v.Letra) } }
    } else {
        foreach ($tok in ($resp -split ',')) {
            $t = $tok.Trim()
            if (-not $t) { continue }
            if ($t -match '^\d+$') {
                $idx = [int]$t - 1
                if ($idx -lt 0 -or $idx -ge $vols.Count) { throw "Numero fora da lista: $t" }
                if (-not $letras.Contains($vols[$idx].Letra)) { $letras.Add($vols[$idx].Letra) }
            } else {
                $l = $t.TrimEnd(':','\').ToUpper()
                if ($l -notmatch '^[A-Z]$') { throw "Opcao invalida: $t" }
                if (-not $letras.Contains($l)) { $letras.Add($l) }
            }
        }
    }
    if ($letras.Count -eq 0) { throw 'Nenhum pendrive escolhido.' }
    return $letras.ToArray()
}

function Assert-DestinoSeguro([string]$Letra) {
    $l = $Letra.Trim().TrimEnd(':','\').ToUpper()
    if ($l -notmatch '^[A-Z]$') { throw "Letra invalida: '$Letra'" }
    if ($l -eq $env:SystemDrive.Substring(0, 1).ToUpper()) { throw "$l`: e a unidade do sistema." }
    $v = Get-Volume -DriveLetter $l -ErrorAction SilentlyContinue
    if (-not $v) { throw "Unidade $l`: nao encontrada." }
    if ($v.DriveType -notin @('Removable', 'Fixed')) { throw "$l`: nao e um pendrive/USB removivel." }
    $p = Get-Partition -DriveLetter $l -ErrorAction SilentlyContinue
    if (-not $p) { throw "$l`: sem particao." }
    $d = Get-Disk -Number $p.DiskNumber -ErrorAction SilentlyContinue
    if (-not $d) { throw "$l`: disco nao encontrado." }
    if ($d.IsBoot -or $d.IsSystem) { throw "$l`: disco de boot/sistema." }
    if ($v.DriveType -eq 'Fixed' -and [string]$d.BusType -ne 'USB') { throw "$l`: unidade fixa nao e USB (protegendo discos internos)." }
    $maxSize = if ($v.DriveType -eq 'Fixed') { 8192GB } else { 256GB }
    if ($d.Size -gt $maxSize) { throw "$l`: grande demais para o destino." }
    if ($Master -and $l -eq $Master.Substring(0, 1).ToUpper()) { throw "$l`: e a unidade do mestre." }
    return [pscustomobject]@{
        Letra = $l; Volume = $v; Disco = $d; Capacidade = [int64]$v.Size; Livre = [int64]$v.SizeRemaining
        OffsetMB = if ($p) { [int][math]::Round($p.Offset / 1MB) } else { -1 }; FS = [string]$v.FileSystem
    }
}

function Assert-FAT32 {
    param($info, [int]$Maiores4GB = 0)
    $fs = [string]$info.FS
    if ($script:UsaFAT32) {
        if ($fs -ne 'FAT32') {
            throw ("{0}: o pendrive esta em {1}. Com SistemaArquivos=FAT32 ele precisa ser FAT32. Use a opcao 5 (Formatar {2}) ou FORMATAR-COMO-ADMIN-PS2.bat, ou defina SistemaArquivos=exFAT (OPL 1.2+)." -f $info.Letra, $fs, $script:SistemaArquivos)
        }
    } else {
        if ($fs -notin @('FAT32', 'exFAT')) {
            throw ("{0}: o pendrive esta em {1}. Com SistemaArquivos=exFAT ele precisa ser exFAT (ou FAT32). OPL precisa ser 1.2+ para exFAT." -f $info.Letra, $fs)
        }
        if ($fs -eq 'FAT32' -and $Maiores4GB -gt 0) {
            throw ("{0}: o pendrive esta em FAT32 (limite de 4 GB) mas o modo e exFAT e ha {1} jogo(s) >4GB que nao cabem nele. Formate em exFAT (opcao 5) ou defina SistemaArquivos=FAT32 (esses jogos serao ignorados)." -f $info.Letra, $Maiores4GB)
        }
    }
}

function Get-PastaDestinoPendrive([string]$Letra) {
    $l = $Letra.Trim().TrimEnd(':','\').ToUpper()
    return (Join-Path ($l + ':\') $script:PastaDestino)
}

function Ensure-PastaDestino([string]$Letra) {
    $pasta = Get-PastaDestinoPendrive $Letra
    if (Test-Path -LiteralPath $pasta -PathType Container) {
        Write-Item ("Pasta {0} ja existe no pendrive - usando a existente (sem recriar)." -f $script:PastaDestino) 'DarkGray'
        return $pasta
    }
    try { New-Item -ItemType Directory -Path $pasta -Force -ErrorAction Stop | Out-Null } catch { }
    return $pasta
}

# ----------------------------------------------------------------------------
#  Manifesto do mestre
# ----------------------------------------------------------------------------

function New-Manifesto {
    param([string]$Raiz, [switch]$Silencioso)

    # Indice rapido: so lista nomes e tamanhos (nao le o conteudo dos jogos).
    $raizNorm = $Raiz.TrimEnd('\')
    $dirsIgnorados = @('System Volume Information', '$RECYCLE.BIN')
    $arqIgnorados = @('desktop.ini', 'thumbs.db')
    $lista = New-Object System.Collections.Generic.List[object]
    $totalBytes = 0L
    $i = 0
    # -Name devolve caminhos relativos: nao depende do tamanho da raiz (evita
    # quebrar quando o caminho e 8.3, como C:\Users\RUNNER~1\... no CI).
    foreach ($rel in @(Get-ChildItem -LiteralPath $raizNorm -Recurse -File -Force -Name -ErrorAction SilentlyContinue)) {
        if ($arqIgnorados -contains [IO.Path]::GetFileName($rel)) { continue }
        if ($dirsIgnorados -contains $rel.Split('\')[0]) { continue }
        $f = Get-Item -LiteralPath (Join-Path $raizNorm $rel) -Force -ErrorAction SilentlyContinue
        if (-not $f) { continue }
        $lista.Add([pscustomobject]@{ Path = $rel; Length = [int64]$f.Length; Hash = '' })
        $totalBytes += [int64]$f.Length
        $i++
        if (-not $Silencioso -and ($i % 200 -eq 0)) {
            Write-Host ("`r  indexando {0} arquivo(s)...  " -f $i) -NoNewline
        }
    }
    if (-not $Silencioso) { Write-Host ("`r  indexados {0} arquivo(s).            " -f $i) }
    if ($i -eq 0) { throw "Nenhum arquivo encontrado em $raizNorm" }

    $lista | Export-Csv -LiteralPath $script:Manifest -NoTypeInformation -Encoding UTF8
    return [pscustomobject]@{ Count = $i; TotalBytes = $totalBytes; Itens = $lista.ToArray() }
}

function DetectarTipoMidia([string]$Full, [string]$Rel) {
    $nome = [IO.Path]::GetFileName($Rel)
    $ext = [IO.Path]::GetExtension($nome).ToLowerInvariant()
    foreach ($p in ($Rel -split '[\\/]')) {
        if (-not $p) { continue }
        if ($p -ieq 'CD') { return 'CD' }
        if ($p -ieq 'DVD') { return 'DVD' }
    }
    if ($ext -eq '.zso') { return 'DVD' }
    if ($ext -eq '.iso') {
        try {
            $fs = [IO.File]::Open($Full, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
            try {
                $len = $fs.Length
                $buf = New-Object byte[] 2048
                $posUdf = [int64]256 * 2048
                if ($posUdf + 2048 -le $len) {
                    [void]$fs.Seek($posUdf, [IO.SeekOrigin]::Begin)
                    $lido = $fs.Read($buf, 0, 2048)
                    if ([Text.Encoding]::ASCII.GetString($buf, 0, $lido).Contains('NSR0')) { return 'DVD' }
                }
                $posIso = [int64]16 * 2048
                if ($posIso + 2048 -le $len) {
                    [void]$fs.Seek($posIso, [IO.SeekOrigin]::Begin)
                    $lido = $fs.Read($buf, 0, 2048)
                    if ([Text.Encoding]::ASCII.GetString($buf, 0, $lido).Contains('CD001')) { return 'CD' }
                }
            } finally { $fs.Dispose() }
        } catch { }
    }
    return 'DVD'
}

function Get-MapaDestino {
    param([string]$ManifestPath = $script:Manifest)
    if (-not (Test-Path -LiteralPath $ManifestPath)) { throw "Manifesto nao encontrado: $ManifestPath" }
    $rows = @(Import-Csv -LiteralPath $ManifestPath)
    $usados = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $itens = New-Object System.Collections.Generic.List[object]
    $grandes = New-Object System.Collections.Generic.List[object]
    $ignorados = New-Object System.Collections.Generic.List[object]

    foreach ($r in $rows) {
        $len = [int64]$r.Length
        $rel = [string]$r.Path
        $nomeOriginal = [IO.Path]::GetFileName($rel)
        if ($nomeOriginal -match '^ul\.') {
            if ($script:UsbExtreme) {
                $nomeUl = Get-NomeDestinoSeguro $nomeOriginal
                $keyUl = 'ul|' + $nomeUl
                if (-not $usados.Contains($keyUl)) {
                    [void]$usados.Add($keyUl)
                    $itens.Add([pscustomobject]@{ Path = $nomeUl; Origem = $rel; Length = $len; Hash = [string]$r.Hash })
                }
                continue
            }
            $ignorados.Add([pscustomobject]@{ Path = $rel; Length = $len })
            continue
        }
        if ($script:SomenteISO) {
            $ext = [IO.Path]::GetExtension($nomeOriginal).ToLowerInvariant()
            if ($ext -notin @('.iso', '.zso')) { continue }
        }
        if ($script:UsaFAT32 -and $len -gt $script:LimiteFAT32) {
            $grandes.Add([pscustomobject]@{ Path = $rel; Length = $len })
            continue
        }
        $nome = Get-NomeDestinoSeguro $nomeOriginal
        $final = $nome
        $sub = ''
        if ($script:SepararCD) {
            $srcFull = Join-Path $Master $rel
            $tipo = DetectarTipoMidia $srcFull $rel
            if ($tipo -eq 'CD') { $sub = $script:PastaCD }
        }
        $chaveSub = if ($sub) { $sub } else { '' }
        if ($usados.Contains($chaveSub + '|' + $final)) {
            $base = [IO.Path]::GetFileNameWithoutExtension($nome)
            $ext = [IO.Path]::GetExtension($nome)
            $n = 2
            do {
                $final = ("{0} ({1}){2}" -f $base, $n, $ext)
                $n++
            } while ($usados.Contains($chaveSub + '|' + $final))
        }
        [void]$usados.Add($chaveSub + '|' + $final)
        $caminhoFinal = if ($sub) { Join-Path $sub $final } else { Join-Path $script:PastaDestino $final }
        $itens.Add([pscustomobject]@{
            Path   = $caminhoFinal
            Origem = $rel
            Length = $len
            Hash   = [string]$r.Hash
        })
    }
    return [pscustomobject]@{
        Itens         = $itens.ToArray()
        Grandes       = $grandes.ToArray()
        Ignorados     = $ignorados.ToArray()
        TotalArquivos = $rows.Count
    }
}

function Save-ManifestoAtivo($itens, [string]$caminho) {
    if (@($itens).Count -eq 0) { throw 'Nenhum jogo para gravar.' }
    # Grava primeiro os jogos menores: o usuario ve progresso rapido e
    # detecta problema de pendrive/USB antes de gastar horas no primeiro ISO.
    $ordenados = @($itens) | Sort-Object -Property Length
    $ordenados | Export-Csv -LiteralPath $caminho -NoTypeInformation -Encoding UTF8
    $script:ManifestAtivo = $caminho
    $script:TamanhoAtivo = Get-TamanhoItens $ordenados
    $script:TotalJogos = @($ordenados).Count
}

function Get-ArquivosNovosNoMestre([string]$Raiz) {
    # Avisa quando o mestre ganhou arquivos depois que o manifesto foi criado.
    # Sem isso, jogos novos sao ignorados na gravacao sem nenhuma mensagem.
    if (-not (Test-Path -LiteralPath $script:Manifest)) { return $null }
    $raizNorm = ([string]$Raiz).TrimEnd('\')
    if (-not (Test-Path -LiteralPath $raizNorm -PathType Container)) { return $null }
    $manifestados = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($r in @(Import-Csv -LiteralPath $script:Manifest)) { [void]$manifestados.Add([string]$r.Path) }
    $dirsIgnorados = @('System Volume Information', '$RECYCLE.BIN')
    $arqIgnorados = @('desktop.ini', 'thumbs.db')
    $novos = New-Object System.Collections.Generic.List[string]
    foreach ($rel in @(Get-ChildItem -LiteralPath $raizNorm -Recurse -File -Force -Name -ErrorAction SilentlyContinue)) {
        if ($arqIgnorados -contains [IO.Path]::GetFileName($rel)) { continue }
        if ($dirsIgnorados -contains $rel.Split('\')[0]) { continue }
        if (-not $manifestados.Contains($rel)) { [void]$novos.Add($rel) }
    }
    return [pscustomobject]@{ Quantidade = $novos.Count; Itens = $novos.ToArray() }
}

function Get-TamanhoItens($itens) {
    $t = 0L
    foreach ($i in @($itens)) { $t += [int64]$i.Length }
    return $t
}

function Get-EstadoPendrive([string]$Letra) {
    # Uma unica varredura: descobre o que falta e quanto ja ocupa a pasta destino.
    if (-not $script:ManifestAtivo) { throw 'Manifesto de gravacao nao definido.' }
    $raiz = $Letra + ':\'
    $rows = @(Import-Csv -LiteralPath $script:ManifestAtivo)
    $mapa = @{}
    $usado = 0L

    $pastas = New-Object System.Collections.Generic.List[string]
    [void]$pastas.Add((Join-Path $raiz $script:PastaDestino))
    if ($script:SepararCD) {
        $pcd = Join-Path $raiz $script:PastaCD
        if (-not ($pastas | Where-Object { $_ -ieq $pcd })) { [void]$pastas.Add($pcd) }
    }
    foreach ($pasta in $pastas) {
        if (-not (Test-Path -LiteralPath $pasta)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $pasta -Recurse -File -Force -ErrorAction SilentlyContinue)) {
            $mapa[$f.FullName.Substring($raiz.Length)] = [int64]$f.Length
            $usado += [int64]$f.Length
        }
    }
    if ($script:UsbExtreme -and (Test-Path -LiteralPath $raiz)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $raiz -Filter 'ul.*' -File -Force -ErrorAction SilentlyContinue)) {
            $mapa[$f.Name] = [int64]$f.Length
        }
    }

    $n = 0
    $b = 0L
    foreach ($r in $rows) {
        $rel = [string]$r.Path
        $len = [int64]$r.Length
        if ($mapa.ContainsKey($rel) -and [int64]$mapa[$rel] -eq $len) { continue }
        $n++
        $b += $len
    }
    return [pscustomobject]@{ Faltando = $n; Bytes = $b; Usado = $usado }
}

function Get-ExtrasPendrive([string]$Letra) {
    # Arquivos da pasta de destino que NAO estao no manifesto ativo.
    # Usado para avisar e pedir confirmacao ANTES de qualquer exclusao.
    if (-not $script:ManifestAtivo) { throw 'Manifesto de gravacao nao definido.' }
    $raiz = $Letra + ':\'
    $esperados = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($r in @(Import-Csv -LiteralPath $script:ManifestAtivo)) { [void]$esperados.Add([string]$r.Path) }
    $dirsExcl = @('System Volume Information', '$RECYCLE.BIN')
    $arqExcl = @('desktop.ini', 'thumbs.db')

    $pastas = New-Object System.Collections.Generic.List[string]
    [void]$pastas.Add((Join-Path $raiz $script:PastaDestino))
    if ($script:SepararCD) {
        $pcd = Join-Path $raiz $script:PastaCD
        if (-not ($pastas | Where-Object { $_ -ieq $pcd })) { [void]$pastas.Add($pcd) }
    }

    $extras = New-Object System.Collections.Generic.List[object]
    $bytes = 0L
    foreach ($pasta in $pastas) {
        if (-not (Test-Path -LiteralPath $pasta)) { continue }
        $prefix = $pasta.Substring($raiz.Length).Trim('\')
        foreach ($relLocal in @(Get-ChildItem -LiteralPath $pasta -Recurse -File -Force -Name -ErrorAction SilentlyContinue)) {
            $rel = if ($prefix) { $prefix + '\' + $relLocal } else { $relLocal }
            if ($arqExcl -contains [IO.Path]::GetFileName($rel)) { continue }
            if ($dirsExcl -contains $rel.Split('\')[0]) { continue }
            if (-not $esperados.Contains($rel)) {
                $f = Get-Item -LiteralPath (Join-Path $pasta $relLocal) -Force -ErrorAction SilentlyContinue
                if (-not $f) { continue }
                $len = [int64]$f.Length
                $bytes += $len
                [void]$extras.Add([pscustomobject]@{ Path = $rel; Length = $len })
            }
        }
    }
    return [pscustomobject]@{ Quantidade = $extras.Count; Bytes = $bytes; Itens = $extras.ToArray() }
}

# ----------------------------------------------------------------------------
#  Motor de copia (roda em segundo plano, um por pendrive)
# ----------------------------------------------------------------------------

$script:CopyEngine = {
    param($ListaPath, $SourceRoot, $DestRoot, $ProgPath, $LogPath, $OutPath, $Mirror, $MirrorScope, $MaxFileSize, $HashPath, $HashMode, $MotorCopia = 'FileStream', $BufferMB = 16)
    $ErrorActionPreference = 'Continue'
    $swTotal = [Diagnostics.Stopwatch]::StartNew()
    $swPrep = [Diagnostics.Stopwatch]::StartNew()
    $raiz = $DestRoot
    if (-not $raiz.EndsWith('\')) { $raiz = $raiz + '\' }
    $dirsExcl = @('System Volume Information', '$RECYCLE.BIN')
    $arqExcl = @('desktop.ini', 'thumbs.db')
    $rows = @(Import-Csv -LiteralPath $ListaPath)
    $total = 0L
    foreach ($r in $rows) { $total += [int64]$r.Length }

    $erros = New-Object System.Collections.Generic.List[string]
    $apagados = 0
    $copiados = 0
    $pulados = 0
    $feito = 0L
    $feitoItens = 0
    $totalItens = $rows.Count
    $bytesGravados = 0L
    $temposArquivos = New-Object System.Collections.Generic.List[string]
    $motor = if ([string]$MotorCopia -match '(?i)^robocopy$') { 'Robocopy' } else { 'FileStream' }
    $bufMB = [int]$BufferMB
    if ($bufMB -lt 4) { $bufMB = 16 }
    if ($bufMB -gt 64) { $bufMB = 64 }
    $temRobocopy = $false
    if ($motor -eq 'Robocopy') { $temRobocopy = [bool](Get-Command robocopy.exe -ErrorAction SilentlyContinue) }
    if ($motor -eq 'Robocopy' -and -not $temRobocopy) {
        $erros.Add('MotorCopia=Robocopy solicitado, mas robocopy.exe nao encontrado; usando FileStream.')
        $motor = 'FileStream'
    }

    if ($Mirror) {
        $esperados = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($r in $rows) { [void]$esperados.Add([string]$r.Path) }
        $scopes = @($MirrorScope | Where-Object { $_ })
        if ($scopes.Count -eq 0) { $scopes = @('') }
        foreach ($scope in $scopes) {
            $varredura = $raiz
            if ($scope) { $varredura = Join-Path $raiz $scope }
            if (-not (Test-Path -LiteralPath $varredura)) { continue }
            $temArquivos = @(Get-ChildItem -LiteralPath $varredura -Force -File -ErrorAction SilentlyContinue | Select-Object -First 1).Count -gt 0
            $temDirs = @(Get-ChildItem -LiteralPath $varredura -Force -Directory -ErrorAction SilentlyContinue | Select-Object -First 1).Count -gt 0
            if (-not $temArquivos -and -not $temDirs) { continue }
            foreach ($f in @(Get-ChildItem -LiteralPath $varredura -Recurse -File -Force -ErrorAction SilentlyContinue)) {
                $rel = $f.FullName.Substring($raiz.Length)
                if ($arqExcl -contains $f.Name) { continue }
                if ($dirsExcl -contains $rel.Split('\')[0]) { continue }
                if (-not $esperados.Contains($rel)) {
                    try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $apagados++ }
                    catch { $erros.Add(("apagar {0}: {1}" -f $rel, $_.Exception.Message)) }
                }
            }
            foreach ($d in @(Get-ChildItem -LiteralPath $varredura -Recurse -Directory -Force -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length } -Descending)) {
                $rel = $d.FullName.Substring($raiz.Length)
                if ($dirsExcl -contains $rel.Split('\')[0]) { continue }
                try {
                    if (-not (Get-ChildItem -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $d.FullName -Force -ErrorAction Stop }
                } catch { }
            }
        }
    }

    $swPrep.Stop()
    $swCopy = [Diagnostics.Stopwatch]::StartNew()

    function Set-Prog([int64]$valor, [string]$atual = '', [int64]$jogoBytes = -1, [int64]$jogoTotal = -1) {
        try {
            $ultimoErro = ''
            if ($erros.Count -gt 0) { $ultimoErro = ([string]$erros[$erros.Count - 1]).Replace('|', '/').Replace("`r", ' ').Replace("`n", ' ') }
            [IO.File]::WriteAllText(
                $ProgPath,
                ("{0}|{1}|{0}|{1}|{2}|{3}|{4}|{5}|{6}|{7}|{8}|{9}" -f $valor, $total, $feitoItens, $totalItens, $atual, ($copiados + $pulados), $erros.Count, $jogoBytes, $jogoTotal, $ultimoErro)
            )
        } catch { }
    }

    $bufSize = [int]($bufMB * 1MB)
    $buf = New-Object byte[] $bufSize
    $scratch = New-Object byte[] $bufSize
    $cron = [Diagnostics.Stopwatch]::StartNew()

    $hashWriter = $null
    $modoHash = [string]$HashMode
    if ($HashMode -is [bool]) { if ($HashMode) { $modoHash = 'Completa' } else { $modoHash = '' } }
    if ($modoHash -and $HashPath) {
        try { $hashWriter = New-Object IO.StreamWriter($HashPath, $false) } catch { $hashWriter = $null }
    }

    # Log incremental (checkpoint): sobrevive a queda de energia/crash; uma linha por arquivo, com flush.
    $ck = $null
    $ckPath = $null
    $prevOk = @{}
    try {
        $ckPath = [IO.Path]::ChangeExtension($LogPath, '.ok.csv')
        # Reaproveita checkpoints anteriores do mesmo pendrive para evitar recopiar jogo ja gravado.
        $letraCk = ([string]$DestRoot).TrimEnd('\')
        if ($letraCk.Length -ge 1) { $letraCk = $letraCk.Substring(0,1) }
        $ckDir = [IO.Path]::GetDirectoryName($ckPath)
        if ($ckDir -and [IO.Directory]::Exists($ckDir)) {
            foreach ($oldCk in @(Get-ChildItem -LiteralPath $ckDir -Filter ("gravar_{0}_*.ok.csv" -f $letraCk) -File -ErrorAction SilentlyContinue)) {
                if ($oldCk.FullName -ieq $ckPath) { continue }
                try {
                    foreach ($ln in @([IO.File]::ReadAllLines($oldCk.FullName))) {
                        if (-not $ln -or $ln.StartsWith('Hora|')) { continue }
                        $cp = $ln -split '\|', 4
                        if ($cp.Count -lt 4) { continue }
                        $stCk = [string]$cp[1]
                        if ($stCk -ne 'copiado' -and $stCk -ne 'pulado') { continue }
                        $pCk = [string]$cp[2]
                        $lCk = [string]$cp[3]
                        if ($pCk) { $prevOk[($pCk + '|' + $lCk)] = $true }
                    }
                } catch { }
            }
        }
        $ck = New-Object IO.StreamWriter($ckPath, $false)
        $ck.AutoFlush = $true
        $ck.WriteLine('Hora|Status|Path|Length')
    } catch { $ck = $null }

    Set-Prog 0 '' 0 0
    $ultimoPai = ''
    $tentativasMax = 3
    foreach ($r in $rows) {
        if (-not (Test-Path -LiteralPath $raiz)) {
            $erros.Add('destino desconectado: copia interrompida')
            break
        }
        $len = [int64]$r.Length
        if ($MaxFileSize -gt 0 -and $len -gt $MaxFileSize) {
            $erros.Add(("{0}: {1:N2} GB - maior que o limite de 4 GB do FAT32" -f $r.Path, ($len / 1GB)))
            $feito += $len
            $feitoItens++
            Set-Prog $feito ([string]$r.Path) $len $len
            continue
        }
        $origemRel = [string]$r.Path
        if ($r.PSObject.Properties['Origem'] -and $r.Origem) { $origemRel = [string]$r.Origem }
        $dst = Join-Path $raiz ([string]$r.Path)
        $src = Join-Path $SourceRoot $origemRel

        # Pula arquivo ja existente com mesmo tamanho e mesma data (tolerancia 3 s FAT32);
        # ou, se a data divergir, reaproveita quando checkpoint anterior marcou como copiado/pulado com mesmo tamanho.
        $ok = $false
        $fixMtime = $false
        $fi = New-Object IO.FileInfo($dst)
        if ($fi.Exists -and $fi.Length -eq $len) {
            $ok = $true
            $mtimeOk = $true
            $srcInfo = $null
            try {
                $srcInfo = New-Object IO.FileInfo($src)
                if ($srcInfo.Exists) {
                    $dif = [math]::Abs(($fi.LastWriteTimeUtc - $srcInfo.LastWriteTimeUtc).TotalSeconds)
                    if ($dif -gt 3) { $mtimeOk = $false }
                }
            } catch { }
            if (-not $mtimeOk) {
                $ok = [bool]$prevOk.ContainsKey(([string]$r.Path + '|' + [string]$len))
                if ($ok) { $fixMtime = $true }
            }
        }
        if ($ok) {
            if ($fixMtime) { try { [IO.File]::SetLastWriteTimeUtc($dst, [IO.File]::GetLastWriteTimeUtc($src)) } catch { } }
            $pulados++
            $feito += $len
            $feitoItens++
            if ($ck) { try { $ck.WriteLine(("{0}|pulado|{1}|{2}" -f (Get-Date).ToString('s'), $r.Path, $len)) } catch { } }
            if ($hashWriter -and $modoHash -eq 'Completa') {
                try {
                    $h = (Get-FileHash -LiteralPath $src -Algorithm SHA256 -ErrorAction Stop).Hash
                    $hashWriter.WriteLine(("{0}|{1}|{2}" -f $r.Path, $len, $h))
                } catch { }
            }
        } else {
            $ultimoErro = $null
            for ($tent = 1; $tent -le $tentativasMax; $tent++) {
                $sha = $null
                $swFile = [Diagnostics.Stopwatch]::StartNew()
                try {
                    $pai = [IO.Path]::GetDirectoryName($dst)
                    if ($pai -and $pai -ne $ultimoPai) {
                        if (-not [IO.Directory]::Exists($pai)) { [void][IO.Directory]::CreateDirectory($pai) }
                        $ultimoPai = $pai
                    }
                    if ($motor -eq 'Robocopy') {
                        Set-Prog $feito ([string]$r.Path) 0 $len
                        $srcDir = [IO.Path]::GetDirectoryName($src)
                        $dstDir = [IO.Path]::GetDirectoryName($dst)
                        $srcName = [IO.Path]::GetFileName($src)
                        $rcArgs = @($srcDir, $dstDir, $srcName, '/J', '/R:2', '/W:2', '/NJH', '/NJS', '/NP', '/NDL', '/NC', '/NS', '/XJ')
                        $rcOut = & robocopy.exe @rcArgs 2>&1
                        $rc = $LASTEXITCODE
                        if ($rc -ge 8) { throw ("robocopy codigo {0}: {1}" -f $rc, (($rcOut | Select-Object -Last 2) -join ' ')) }
                        $fiOut = New-Object IO.FileInfo($dst)
                        if (-not $fiOut.Exists) { throw 'robocopy concluiu sem criar o arquivo de destino' }
                        if ($fiOut.Length -ne $len) { try { [IO.File]::Delete($dst) } catch { }; throw ("destino com {0} bytes, esperado {1}" -f $fiOut.Length, $len) }
                        if ($hashWriter) {
                            $h = (Get-FileHash -LiteralPath $src -Algorithm SHA256 -ErrorAction Stop).Hash
                            $hashWriter.WriteLine(("{0}|{1}|{2}" -f $r.Path, $len, $h))
                        }
                    } else {
                        if ($hashWriter) { $sha = [Security.Cryptography.SHA256]::Create() }
                        $fsIn = New-Object IO.FileStream($src, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read, 4MB, [IO.FileOptions]::SequentialScan)
                        try {
                            # SequentialScan tambem no destino: dica ao cache do Windows para escrita linear.
                            $fsOut = New-Object IO.FileStream($dst, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None, 4MB, [IO.FileOptions]::SequentialScan)
                            try {
                                # Pre-aloca o tamanho final: menos fragmentacao e falha cedo se faltar espaco.
                                $fsOut.SetLength($len)
                                $lido = 0L
                                while (($n = $fsIn.Read($buf, 0, $buf.Length)) -gt 0) {
                                    $fsOut.Write($buf, 0, $n)
                                    if ($sha) { [void]$sha.TransformBlock($buf, 0, $n, $scratch, 0) }
                                    $lido += $n
                                    if ($cron.ElapsedMilliseconds -ge 1000) {
                                        Set-Prog ($feito + $lido) ([string]$r.Path) $lido $len
                                        $cron.Restart()
                                    }
                                }
                                if ($lido -ne $len) { $fsOut.SetLength($lido); throw ("origem com {0} bytes, esperado {1} (mudou durante a copia?)" -f $lido, $len) }
                            } finally { $fsOut.Dispose() }
                        } finally { $fsIn.Dispose() }

                        if ($sha) {
                            [void]$sha.TransformFinalBlock([byte[]]@(), 0, 0)
                            $hashHex = [BitConverter]::ToString($sha.Hash).Replace('-', '')
                            $hashWriter.WriteLine(("{0}|{1}|{2}" -f $r.Path, $len, $hashHex))
                        }
                    }
                    try { [IO.File]::SetLastWriteTimeUtc($dst, [IO.File]::GetLastWriteTimeUtc($src)) } catch { }
                    $swFile.Stop()
                    $segArq = [math]::Round($swFile.Elapsed.TotalSeconds, 2)
                    $mbsArq = if ($segArq -gt 0) { [math]::Round(($len / 1MB) / $segArq, 2) } else { 0 }
                    $temposArquivos.Add(("{0}|{1}|{2}|{3}" -f $r.Path, $len, $segArq, $mbsArq))
                    $copiados++
                    $bytesGravados += $len
                    $ultimoErro = $null
                    break
                } catch {
                    $ultimoErro = $_.Exception.Message
                    if ($sha) { $sha.Dispose(); $sha = $null }
                    try { if ([IO.File]::Exists($dst)) { [IO.File]::Delete($dst) } } catch { }
                    if ($tent -lt $tentativasMax) {
                        if (-not [IO.Directory]::Exists($raiz)) { break }
                        Start-Sleep -Seconds 2
                    }
                } finally {
                    if ($sha) { $sha.Dispose(); $sha = $null }
                }
            }
            if ($ultimoErro) {
                $erros.Add(("{0}: {1}" -f $r.Path, $ultimoErro))
                if ($ck) { try { $ck.WriteLine(("{0}|erro|{1}|{2}" -f (Get-Date).ToString('s'), $r.Path, $len)) } catch { } }
            } elseif ($ck) {
                try { $ck.WriteLine(("{0}|copiado|{1}|{2}" -f (Get-Date).ToString('s'), $r.Path, $len)) } catch { }
            }
            $feito += $len
            $feitoItens++
        }
        Set-Prog $feito ([string]$r.Path) $len $len
        if ($erros.Count -ge 1000) { break }
    }
    if ($ck) { try { $ck.Dispose() } catch { } }
    if ($hashWriter) { try { $hashWriter.Dispose() } catch { } }
    Set-Prog $feito '' 0 0

    $swCopy.Stop()
    $swTotal.Stop()
    $prepSeg = [math]::Round($swPrep.Elapsed.TotalSeconds, 2)
    $copiaSeg = [math]::Round($swCopy.Elapsed.TotalSeconds, 2)
    $totalSeg = [math]::Round($swTotal.Elapsed.TotalSeconds, 2)
    $mbsMedio = if ($copiaSeg -gt 0 -and $bytesGravados -gt 0) { [math]::Round(($bytesGravados / 1MB) / $copiaSeg, 2) } else { 0 }

    $res = [pscustomobject]@{
        Destino = $raiz; Total = $rows.Count; Copiados = $copiados; Pulados = $pulados
        Apagados = $apagados; Erros = $erros.Count; Itens = @($erros | Select-Object -First 100); Fim = (Get-Date).ToString('s')
        Motor = $motor; BufferMB = $bufMB; BytesGravados = $bytesGravados
        PrepSeg = $prepSeg; CopiaSeg = $copiaSeg; TotalSeg = $totalSeg; MBsMedio = $mbsMedio
    }
    try { $res | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $OutPath -Encoding UTF8 } catch { }

    $linhas = New-Object System.Collections.Generic.List[string]
    $linhas.Add(("Destino {0}: {1} copiados, {2} ja existentes, {3} apagados, {4} erro(s)" -f $raiz, $copiados, $pulados, $apagados, $erros.Count))
    $linhas.Add(("Motor: {0}  Buffer: {1}MB  Gravados: {2:N2} MB  Prep: {3}s  Copia: {4}s  Total: {5}s  Media: {6:N2} MB/s" -f $motor, $bufMB, ($bytesGravados / 1MB), $prepSeg, $copiaSeg, $totalSeg, $mbsMedio))
    foreach ($e in $erros) { $linhas.Add("  ERRO $e") }
    if ($temposArquivos.Count -gt 0) {
        $linhas.Add('')
        $linhas.Add('Arquivo|Bytes|Segundos|MBs')
        foreach ($ta in $temposArquivos) { $linhas.Add($ta) }
    }
    try { Set-Content -LiteralPath $LogPath -Value $linhas -Encoding UTF8 } catch { }
    $res
}

$script:VerifBlock = {
    param($ManifestPath, $Letra, $Tipo, $OutPath, $ProgPath, $HashPath, $SourceRoot)
    $ErrorActionPreference = 'Continue'
    $rows = @(Import-Csv -LiteralPath $ManifestPath)
    $raiz = $Letra + ':\'
    $falhas = New-Object System.Collections.Generic.List[object]
    $totBytes = 0L
    foreach ($r in $rows) { $totBytes += [int64]$r.Length }
    $bytes = 0L

    $hashes = @{}
    if ($HashPath -and (Test-Path -LiteralPath $HashPath)) {
        foreach ($linha in @([IO.File]::ReadAllLines($HashPath))) {
            $p = $linha -split '\|', 3
            if ($p.Count -eq 3) { $hashes[[string]$p[0]] = [string]$p[2] }
        }
    }

    function Set-Prog([int64]$atual, [int64]$bytesOk, [string]$jogoAtual = '', [int64]$gravados = 0, [int64]$falhasCount = 0, [int64]$jogoBytes = -1, [int64]$jogoTotal = -1) {
        try {
            $ultimoErro = ''
            $listaFalhas = Get-Variable -Name falhas -Scope 1 -ValueOnly -ErrorAction SilentlyContinue
            if ($listaFalhas -and $listaFalhas.Count -gt 0) {
                $u = $listaFalhas[$listaFalhas.Count - 1]
                $ultimoErro = [string]$(if ($u.Motivo) { $u.Motivo } elseif ($u.Path) { $u.Path } else { $u })
                $ultimoErro = $ultimoErro.Replace('|', '/').Replace("`r", ' ').Replace("`n", ' ')
            }
            [IO.File]::WriteAllText(
                $ProgPath,
                ("{0}|{1}|{2}|{3}|{4}|{5}|{6}|{7}|{8}|{9}|{10}|{11}" -f $atual, $rows.Count, $bytesOk, $totBytes, $atual, $rows.Count, $jogoAtual, $gravados, $falhasCount, $jogoBytes, $jogoTotal, $ultimoErro)
            )
        } catch { }
    }

    $buf = New-Object byte[] (8MB)
    $outBuf = New-Object byte[] (8MB)
    $cron = [Diagnostics.Stopwatch]::StartNew()
    $i = 0
    foreach ($r in $rows) {
        $i++
        $caminho = Join-Path -Path $raiz -ChildPath $r.Path
        $motivo = $null
        $len = [int64]$r.Length
        if (-not (Test-Path -LiteralPath $caminho)) {
            $motivo = 'faltando'
        } else {
            $fi = New-Object IO.FileInfo($caminho)
            if (-not $fi.Exists) { $motivo = 'inacessivel' }
            elseif ($fi.Length -ne $len) { $motivo = ("tamanho {0} != {1}" -f $fi.Length, $len) }
            elseif ($Tipo -eq 'Completa' -or ($Tipo -eq 'Amostra' -and ($i % 10) -eq 0)) {
                # Usa o hash calculado durante a copia (sem reler o mestre); senao, calcula do mestre.
                $esperado = ''
                if ($hashes.ContainsKey([string]$r.Path)) { $esperado = [string]$hashes[[string]$r.Path] }
                elseif ($SourceRoot -and $r.Origem) {
                    try { $esperado = (Get-FileHash -LiteralPath (Join-Path $SourceRoot ([string]$r.Origem)) -Algorithm SHA256 -ErrorAction Stop).Hash } catch { }
                }
                if ($esperado) {
                    $sha = [Security.Cryptography.SHA256]::Create()
                    try {
                        $fs = New-Object IO.FileStream($caminho, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read, 1MB, [IO.FileOptions]::SequentialScan)
                        try {
                            $lidoHash = 0L
                            while (($n = $fs.Read($buf, 0, $buf.Length)) -gt 0) {
                                [void]$sha.TransformBlock($buf, 0, $n, $outBuf, 0)
                                $lidoHash += $n
                                if ($cron.ElapsedMilliseconds -ge 1000) { Set-Prog $i ($bytes + $lidoHash) ([string]$r.Path) $rows.Count $falhas.Count $lidoHash $len; $cron.Restart() }
                            }
                            [void]$sha.TransformFinalBlock([byte[]]@(), 0, 0)
                        } finally { $fs.Dispose() }
                        $hash = [BitConverter]::ToString($sha.Hash).Replace('-', '')
                        if ($hash -ne $esperado) { $motivo = 'conteudo (hash)' }
                    } catch { $motivo = 'erro ao ler: ' + $_.Exception.Message }
                    finally { $sha.Dispose() }
                }
            }
        }
        if ($motivo) { $falhas.Add([pscustomobject]@{ Path = $r.Path; Motivo = $motivo }) }
        else { $bytes += $len }
        Set-Prog $i $bytes ([string]$r.Path) $rows.Count $falhas.Count $len $len
    }
    Set-Prog $rows.Count $totBytes '' $rows.Count $falhas.Count 0 0
    $res = [pscustomobject]@{
        Letra = $Letra; Tipo = $Tipo; Total = $rows.Count; Falhas = $falhas.Count
        Itens = @($falhas | Select-Object -First 200); Fim = (Get-Date).ToString('s')
    }
    try { $res | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $OutPath -Encoding UTF8 } catch { }
    $res
}

# ----------------------------------------------------------------------------
#  Painel de progresso
# ----------------------------------------------------------------------------

function New-EstadoItem([string]$Letra) {
    return [pscustomobject]@{
        Letra = $Letra; Fase = 'Na fila'; Job = $null; Log = $null; Out = $null; Prog = $null; HashPath = ''
        Livre0 = 0L; Inicio = $null; Resultado = ''; Falhas = $null; ErrosItens = @()
        Vel = 0.0; VelBytes = $null; VelTempo = $null; ErrosVistos = 0
        Motor = ''; BufferMB = 0; BytesGravados = 0L; PrepSeg = 0.0; CopiaSeg = 0.0; TotalSeg = 0.0; MBsMedio = 0.0
    }
}

function Read-Progresso($s) {
    if (-not $s.Prog) { return $null }
    if (-not (Test-Path -LiteralPath $s.Prog)) { return $null }
    $p = (Get-Content -LiteralPath $s.Prog -ErrorAction SilentlyContinue) -split '\|'
    if ($p.Count -lt 4) { return $null }
    $feitoItens = $null
    $totalItens = $null
    $atual = ''
    $gravados = $null
    $falhas = $null
    $jogoBytes = $null
    $jogoTotal = $null
    $ultimoErro = ''
    if ($p.Count -gt 4) { $feitoItens = [int64]$p[4] }
    if ($p.Count -gt 5) { $totalItens = [int64]$p[5] }
    if ($p.Count -gt 6) { $atual = [string]$p[6] }
    if ($p.Count -gt 7) { $gravados = [int64]$p[7] }
    if ($p.Count -gt 8) { $falhas = [int64]$p[8] }
    if ($p.Count -gt 9) { $jogoBytes = [int64]$p[9] }
    if ($p.Count -gt 10) { $jogoTotal = [int64]$p[10] }
    if ($p.Count -gt 11) { $ultimoErro = [string]$p[11] }
    return [pscustomobject]@{
        Feito = [int64]$p[0]; Total = [int64]$p[1]; Bytes = [int64]$p[2]; TotalBytes = [int64]$p[3]
        FeitoItens = $feitoItens; TotalItens = $totalItens; Atual = $atual
        Gravados = $gravados; Falhas = $falhas
        JogoBytes = $jogoBytes; JogoTotal = $jogoTotal
        UltimoErro = $ultimoErro
    }
}

function Show-Painel($estado, [string]$titulo) {
    $linhas = @()
    $somaPct = 0
    $jogosTotalPadrao = if ($script:TotalJogos -gt 0) { $script:TotalJogos } else { 0 }
    $agora = Get-Date

    foreach ($s in ($estado | Sort-Object Letra)) {
        $pct = 0
        $pctJogo = '--'
        $vel = 0.0
        $falta = '--'
        $faltaJogo = '--'
        $pr = Read-Progresso $s
        $jogosTotal = if ($pr -and $null -ne $pr.TotalItens -and $pr.TotalItens -gt 0) { [int]$pr.TotalItens } else { $jogosTotalPadrao }
        $jogosGravados = 0
        $jogosFalhas = 0
        $jogoAtual = ''
        $detalhe = ''
        $cor = 'Gray'

        if ($s.Fase -in @('Copiando', 'Verificando')) {
            $cor = 'White'
            if ($pr -and $pr.Total -gt 0) {
                $pct = [int][math]::Min(100, [math]::Round(($pr.Feito / $pr.Total) * 100, 0))
            }
            $vel = Update-Velocidade $s ([int64]$pr.Bytes) $agora
            if ($pr) { $falta = New-Eta ([double]($pr.TotalBytes - $pr.Bytes)) $vel }
            if ($pr -and $null -ne $pr.JogoTotal -and $pr.JogoTotal -gt 0 -and $null -ne $pr.JogoBytes -and $pr.JogoBytes -ge 0) {
                $pctJogo = [int][math]::Min(100, [math]::Round(($pr.JogoBytes / $pr.JogoTotal) * 100, 0))
                $faltaJogo = New-Eta ([double]($pr.JogoTotal - $pr.JogoBytes)) $vel
                $detalhe = ("Jogo: {0}  ({1} / {2})  falta {3}" -f (Truncar-Painel ([string]$pr.Atual) 44), (Format-GB ([double]$pr.JogoBytes)), (Format-GB ([double]$pr.JogoTotal)), $faltaJogo)
            } elseif ($pr -and $pr.Atual) {
                $detalhe = "Jogo: " + (Truncar-Painel ([string]$pr.Atual) 70)
            }
        } elseif ($s.Fase -eq 'OK' -or $s.Fase -eq 'FALHOU') {
            $pct = 100
            $pctJogo = 100
            $falta = '00:00'
            $faltaJogo = '00:00'
            $cor = if ($s.Fase -eq 'OK') { 'Green' } else { 'Red' }
        }

        if ($s.Fase -eq 'OK') { $jogosGravados = $jogosTotal }
        if ($pr -and $null -ne $pr.Gravados) { $jogosGravados = [int]$pr.Gravados }
        if ($pr -and $null -ne $pr.Falhas) { $jogosFalhas = [int]$pr.Falhas }
        if ($null -ne $s.Falhas) { $jogosFalhas = [int]$s.Falhas }
        if ($s.Fase -eq 'FALHOU' -and $jogosFalhas -le 0) { $jogosFalhas = 1 }
        if ($pr -and $pr.Atual) { $jogoAtual = [string]$pr.Atual }
        $jogosFaltando = [math]::Max(0, $jogosTotal - $jogosGravados)
        $somaPct += $pct

        $obs = [string]$s.Resultado
        if (-not $obs -and $pr -and $pr.UltimoErro) { $obs = [string]$pr.UltimoErro }
        $t = if ($s.Inicio) { $agora - $s.Inicio } else { [timespan]::Zero }
        if (-not $obs -and $s.Fase -in @('Copiando', 'Verificando') -and $vel -lt 0.1 -and $t.TotalSeconds -gt 30) { $obs = 'aguardando disco/USB...' }
        if ($obs.Length -gt 34) { $obs = $obs.Substring(0, 31) + '...' }
        if ($obs -and -not $detalhe) { $detalhe = Truncar-Painel $obs 70 }

        $linhas += [pscustomobject]@{
            Pendrive         = "$($s.Letra):"
            Fase             = $s.Fase
            'Total %'        = $pct
            'Jogo %'         = $pctJogo
            'Jogo atual'     = $jogoAtual
            'Jogos gravados' = $jogosGravados
            Faltando         = $jogosFaltando
            Falhas           = $jogosFalhas
            'MB/s'           = [math]::Round($vel, 1)
            Tempo            = ('{0:hh\:mm\:ss}' -f $t)
            Falta            = $falta
            'Falta jogo'     = $faltaJogo
            Obs              = $obs
            Cor              = $cor
            Detalhe          = $detalhe
        }
    }

    $pctGeral = if ($estado.Count -gt 0) { [int][math]::Round($somaPct / $estado.Count) } else { 0 }
    $tituloJanela = ("[{0}%] {1}" -f $pctGeral, $titulo)
    try { Clear-Host } catch { }
    try { $host.UI.RawUI.WindowTitle = $tituloJanela } catch { }
    $fmt = '  {0,-9} {1,-11} {2,5} {3,5} {4,6} {5,10} {6,9} {7,9} {8,6}'
    Write-Host ''
    Write-Host ("  " + $titulo) -ForegroundColor Cyan
    Write-Host ("  Progresso: {0}%  |  {1} jogo(s) ({2})  |  Destino: {3}  |  Verificacao: {4}" -f $pctGeral, $jogosTotalPadrao, (Format-GB ([double]$script:TamanhoAtivo)), $script:PastaDestino, $Verificar) -ForegroundColor DarkGray
    Write-Host ("  Mestre: {0}" -f (Truncar-Painel ([string]$Master) 70)) -ForegroundColor DarkGray
    Write-Host ''
    Write-Host ($fmt -f 'Pendrive','Fase','Total','Jogo','MB/s','Tempo','Falta','Falta jogo','Erros') -ForegroundColor DarkCyan
    Write-Host ('  ' + ('-' * 76)) -ForegroundColor DarkGray
    foreach ($l in $linhas) {
        $totalTxt = ("{0}%" -f $l.'Total %')
        $jogoTxt = if ($l.'Jogo %' -eq '--') { '--' } else { ("{0}%" -f $l.'Jogo %') }
        $mbsTxt = ('{0:N1}' -f ([double]$l.'MB/s'))
        Write-Host ($fmt -f $l.Pendrive, $l.Fase, $totalTxt, $jogoTxt, $mbsTxt, $l.Tempo, $l.Falta, $l.'Falta jogo', $l.Falhas) -ForegroundColor $l.Cor
        if ($l.Detalhe) { Write-Host ('           ' + (Truncar-Painel $l.Detalhe 78)) -ForegroundColor Cyan }
    }
    Write-Host ''
    Write-Host '  Falta = tempo restante total; Falta jogo = tempo do jogo atual; Tempo = tempo decorrido.' -ForegroundColor DarkGray
    Write-Host '  OK = copia concluida. Use ejetar/remover hardware com seguranca antes de tirar.' -ForegroundColor DarkGray
    Write-KitLog 'PROGRESSO' @{
        Titulo = $titulo; ProgressoGeral = $pctGeral; JogosTotal = $jogosTotalPadrao
        Mestre = $Master; Destino = $script:PastaDestino; Verificacao = $Verificar
        Pendrives = @($linhas | Select-Object * -ExcludeProperty Cor, Detalhe)
    }
}

# ----------------------------------------------------------------------------
#  Controle de copia / verificacao por pendrive
# ----------------------------------------------------------------------------

function Start-Copia($s) {
    $s.Log = Join-Path $script:LogDir ("gravar_{0}_{1:yyyyMMdd_HHmmss}.log" -f $s.Letra, (Get-Date))
    $s.Out = Join-Path $script:LogDir ("copiar_{0}.json" -f $s.Letra)
    $s.Prog = Join-Path $script:LogDir ("copiar_{0}.progress" -f $s.Letra)
    $s.HashPath = Join-Path $script:LogDir ("hashes_{0}.csv" -f $s.Letra)
    Remove-Item -LiteralPath $s.Out, $s.Prog, $s.HashPath -Force -ErrorAction SilentlyContinue
    $s.Livre0 = (Get-Volume -DriveLetter $s.Letra).SizeRemaining
    $s.Inicio = Get-Date
    $s.Fase = 'Copiando'
    Write-KitLog 'COPIA_INICIO' @{
        Pendrive = $s.Letra; Manifesto = $script:ManifestAtivo; Master = $Master
        Destino = (Get-PastaDestinoPendrive $s.Letra); Progress = $s.Prog; Log = $s.Log
        Out = $s.Out; HashPath = $s.HashPath; Verificar = $Verificar; Simular = $Simular
        Motor = $script:MotorCopia; BufferMB = $script:BufferMB; Espelhar = [bool]$script:EspelharAtivo
    }
    if ($Simular) {
        Write-Item ("[simulado] copiar {0} -> {1}" -f $Master, (Get-PastaDestinoPendrive $s.Letra)) 'Yellow'
        $s.Fase = 'OK'
        $s.Resultado = 'simulado'
        return
    }
    $hashMode = if ($Verificar -eq 'Completa') { 'Completa' } elseif ($Verificar -eq 'Amostra') { 'Amostra' } else { '' }
    try {
        $s.Job = Start-Job -ScriptBlock $script:CopyEngine -ArgumentList $script:ManifestAtivo, $Master, ($s.Letra + ':\'), $s.Prog, $s.Log, $s.Out, $script:EspelharAtivo, @($script:PastaDestino, $(if ($script:SepararCD) { $script:PastaCD } else { '' })) , $script:MaxFileSize, $s.HashPath, $hashMode, $script:MotorCopia, $script:BufferMB
    } catch {
        $s.Fase = 'FALHOU'
        $s.Resultado = $_.Exception.Message
        Write-KitLog 'COPIA_ERRO' @{ Pendrive = $s.Letra; Mensagem = $s.Resultado }
    }
}

function Complete-Copia($s) {
    $job = $s.Job
    $r = $null
    if ($job.State -eq 'Completed') {
        $r = @(Receive-Job -Job $job -ErrorAction SilentlyContinue | Where-Object { $_.PSObject.Properties['Erros'] }) | Select-Object -Last 1
        if (-not $r -and (Test-Path -LiteralPath $s.Out)) { $r = [IO.File]::ReadAllText($s.Out) | ConvertFrom-Json }
    }
    if ($r) {
        $s.Falhas = [int]$r.Erros
        $s.ErrosItens = @($r.Itens)
        if ($r.PSObject.Properties['Motor']) { $s.Motor = [string]$r.Motor }
        if ($r.PSObject.Properties['BufferMB']) { $s.BufferMB = [int]$r.BufferMB }
        if ($r.PSObject.Properties['BytesGravados']) { $s.BytesGravados = [int64]$r.BytesGravados }
        if ($r.PSObject.Properties['PrepSeg']) { $s.PrepSeg = [double]$r.PrepSeg }
        if ($r.PSObject.Properties['CopiaSeg']) { $s.CopiaSeg = [double]$r.CopiaSeg }
        if ($r.PSObject.Properties['TotalSeg']) { $s.TotalSeg = [double]$r.TotalSeg }
        if ($r.PSObject.Properties['MBsMedio']) { $s.MBsMedio = [double]$r.MBsMedio }
        if ($s.Falhas -eq 0) {
            $s.Resultado = ("{0} copiados" -f $r.Copiados)
            if ($Verificar -eq 'Nenhuma') { $s.Fase = 'OK' } else { Start-Verificacao $s -UsarHashes }
        } else {
            $s.Fase = 'FALHOU'
            $s.Resultado = ("{0} erro(s) ao copiar" -f $r.Erros)
        }
    } else {
        $s.Fase = 'FALHOU'
        $s.Resultado = 'falha na copia'
        $s.ErrosItens = @()
        if ($job.ChildJobs.Count -gt 0 -and $job.ChildJobs[0].Error.Count -gt 0) {
            $s.Resultado = 'falha na copia: ' + $job.ChildJobs[0].Error[0].ToString()
            $s.ErrosItens = @($s.Resultado)
        }
    }
    Write-KitLog 'COPIA_FIM' @{
        Pendrive = $s.Letra; Fase = $s.Fase; Resultado = $s.Resultado; Falhas = $s.Falhas
        JobState = $job.State; Copiados = $(if ($r) { $r.Copiados } else { $null })
        Pulados = $(if ($r) { $r.Pulados } else { $null }); Apagados = $(if ($r) { $r.Apagados } else { $null })
        Erros = $(if ($r) { $r.Erros } else { $null }); Itens = $(if ($r) { @($r.Itens) } else { @() })
        Log = $s.Log; Out = $s.Out; Progress = $s.Prog
    }
    Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
}

function Start-Verificacao($s, [switch]$UsarHashes) {
    $s.Out = Join-Path $script:LogDir ("verificar_{0}.json" -f $s.Letra)
    $s.Prog = Join-Path $script:LogDir ("verificar_{0}.progress" -f $s.Letra)
    Remove-Item -LiteralPath $s.Out, $s.Prog -Force -ErrorAction SilentlyContinue
    $s.Fase = 'Verificando'
    $s.VelBytes = $null
    $s.VelTempo = $null
    $s.Vel = 0.0
    if (-not $s.Inicio) { $s.Inicio = Get-Date }
    $hashArg = if ($UsarHashes -and $s.HashPath) { $s.HashPath } else { '' }
    Write-KitLog 'VERIFICACAO_INICIO' @{
        Pendrive = $s.Letra; Tipo = $Verificar; Manifesto = $script:ManifestAtivo
        Progress = $s.Prog; Out = $s.Out; HashPath = $hashArg; Master = $Master; UsarHashes = $UsarHashes.IsPresent
    }
    $s.Job = Start-Job -ScriptBlock $script:VerifBlock -ArgumentList $script:ManifestAtivo, $s.Letra, $Verificar, $s.Out, $s.Prog, $hashArg, $Master
}

function Complete-Verificacao($s) {
    $job = $s.Job
    $r = $null
    if ($job.State -eq 'Completed') {
        $r = @(Receive-Job -Job $job -ErrorAction SilentlyContinue | Where-Object { $_.PSObject.Properties['Falhas'] }) | Select-Object -Last 1
        if (-not $r -and (Test-Path -LiteralPath $s.Out)) { $r = [IO.File]::ReadAllText($s.Out) | ConvertFrom-Json }
    }
    if ($r) {
        $s.Falhas = [int]$r.Falhas
        $s.ErrosItens = @($r.Itens | ForEach-Object { if ($_.Motivo) { "{0}: {1}" -f $_.Path, $_.Motivo } else { [string]$_ } })
        if ($s.Falhas -eq 0) {
            $s.Fase = 'OK'
            $s.Resultado = 'verificado'
        } else {
            $s.Fase = 'FALHOU'
            $s.Resultado = ("{0} arquivo(s) com problema" -f $r.Falhas)
        }
    } else {
        $s.Fase = 'FALHOU'
        $s.Resultado = 'falha na verificacao'
        $s.ErrosItens = @()
    }
    Write-KitLog 'VERIFICACAO_FIM' @{
        Pendrive = $s.Letra; Fase = $s.Fase; Resultado = $s.Resultado; Falhas = $s.Falhas
        JobState = $job.State; Total = $(if ($r) { $r.Total } else { $null })
        Itens = $(if ($r) { @($r.Itens) } else { @() }); Out = $s.Out; Progress = $s.Prog
    }
    Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
}

# ----------------------------------------------------------------------------
#  FASE 1 - Preparar mestre
# ----------------------------------------------------------------------------

function Detectar-OrigemCheia {
    $vols = @(Get-TodasVolumes | Where-Object { $_.Tipo -eq 'Removable' })
    if ($vols.Count -eq 0) { return $null }
    $melhor = $null
    $maisUsado = -1
    foreach ($v in $vols) {
        $usado = [int64]$v.Bytes - [int64]$v.Livre
        if ($usado -gt $maisUsado -and $usado -gt 1GB) {
            $maisUsado = $usado
            $melhor = $v
        }
    }
    return $melhor
}

function Get-ArquivosMestre([string]$Raiz) {
    return @(Get-ChildItem -LiteralPath $Raiz -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -notin @('desktop.ini', 'thumbs.db') -and
        ($_.FullName.Substring($Raiz.Length).TrimStart('\').Split('\')[0] -notin @('System Volume Information', '$RECYCLE.BIN'))
    })
}

function Invoke-Preparar {
    Write-Secao 'PREPARAR PASTA DE JOGOS (mestre)'

    Write-Host ''
    Write-Host '  A pasta mestre e um DIRETORIO JA EXISTENTE no computador (jogos ISO ou ZSO).' -ForegroundColor Cyan
    Write-Host '  NADA e copiado de pendrive; voce informa onde ela esta. O kit salva Master= e gera o manifesto.'

    # Pergunta PRIMEIRO onde e a pasta mestre.
    $caminhoExistente = ''
    if (-not $Forcar) {
        $caminhoExistente = (Read-Host ("  Onde e a pasta mestre? (diretorio ja existente no PC) [Enter = {0}]" -f $Master)).Trim().Trim('"')
    }
    if (-not $caminhoExistente) { $caminhoExistente = $Master }
    if (-not $caminhoExistente) { throw 'Caminho nao informado.' }
    if (-not (Test-Path -LiteralPath $caminhoExistente -PathType Container)) { throw "Pasta mestre nao encontrada: $caminhoExistente" }

    $dst = (Resolve-Path -LiteralPath $caminhoExistente).Path.TrimEnd('\')
    $script:Master = $dst
    $Master = $script:Master
    Write-Host ''
    Write-Host ("  Usando como mestre (nada copiado): {0}" -f $dst) -ForegroundColor Green

    Write-Host '  Indexando arquivos (rapido; nao le o conteudo dos jogos)...'
    try { $host.UI.RawUI.WindowTitle = 'Preparando mestre PS2 - indexando arquivos...' } catch { }
    try { $res = New-Manifesto -Raiz $dst }
    catch { throw ("{0} (configuracao nao alterada)" -f $_.Exception.Message) }
    $script:Cfg['Master'] = $dst
    Save-Config $script:Cfg
    Write-Host ("  OK: mestre pronto. {0} arquivo(s), {1}. Manifesto: {2}" -f $res.Count, (Format-GB $res.TotalBytes), $script:Manifest) -ForegroundColor Green

    $grandes = @($res.Itens | Where-Object { [int64]$_.Length -gt $script:LimiteFAT32 })
    if ($grandes.Count -gt 0) {
        Write-Host ''
        Write-Item ("ATENCAO: {0} arquivo(s) tem mais de 4 GB e NAO podem ser gravados em FAT32:" -f $grandes.Count) 'Yellow'
        foreach ($g in ($grandes | Select-Object -First 10)) {
            Write-Item ("  {0}  ({1})" -f $g.Path, (Format-GB ([int64]$g.Length))) 'DarkYellow'
        }
        Write-Item 'Converta esses jogos para USBExtreme (OPLUtil/USBUtil) ou use exFAT (OPL 1.2+).' 'Yellow'
        Write-Item 'Eles ficam no mestre, mas serao ignorados na gravacao em FAT32.' 'DarkGray'
    }
    try { $host.UI.RawUI.WindowTitle = 'Mestre PS2 pronto' } catch { }
    Invoke-BeepFim $true
}

# ----------------------------------------------------------------------------
#  FASE 2 - Gravar pendrives
# ----------------------------------------------------------------------------

function Invoke-Gravar {
    Write-Secao 'GRAVAR JOGOS PS2 NOS PENDRIVES'

    if (-not (Test-Path -LiteralPath $Master -PathType Container)) {
        Write-Item ("Mestre nao encontrado em {0}." -f $Master) 'Yellow'
        Write-Item 'A versao PS2 usa uma PASTA DE JOGOS QUE JA EXISTE; defina a LOCALIZACAO do mestre (nao precisa copiar).' 'DarkGray'
        $respLoc = ''
        if (-not $Forcar) {
            $respLoc = (Read-Host '  Caminho da pasta mestre JA EXISTENTE (Enter = Preparar opcao 1; N = cancelar)').Trim().Trim('"')
        }
        if ($respLoc -and (Test-Path -LiteralPath $respLoc -PathType Container)) {
            $script:Master = (Resolve-Path -LiteralPath $respLoc).Path.TrimEnd('\')
            $Master = $script:Master
            $script:Cfg['Master'] = $script:Master
            Save-Config $script:Cfg
            Write-Item ("Mestre definido: {0}" -f $script:Master) 'Green'
            if (Test-Path -LiteralPath $script:Manifest) { Remove-Item -LiteralPath $script:Manifest -Force -ErrorAction SilentlyContinue }
        } elseif (-not $Forcar -and (-not $respLoc -or $respLoc -match '^[SsYy]')) {
            Invoke-Preparar
            $Master = $script:Master
        } else { throw 'Mestre nao existe. Defina a localizacao da pasta mestre (opcao 1 / opcao 8) primeiro.' }
    }
    if (-not (Test-Path -LiteralPath $Master -PathType Container)) { throw "Mestre nao existe: $Master" }
    if (-not (Test-Path -LiteralPath $script:Manifest)) {
        Write-Item 'Manifesto nao encontrado. Vou recriar a partir do mestre (pode demorar).' 'Yellow'
        [void](New-Manifesto -Raiz $Master)
    }
    $novosMestre = Get-ArquivosNovosNoMestre $Master
    if ($novosMestre -and $novosMestre.Quantidade -gt 0) {
        Write-Host ''
        Write-Item ("AVISO: {0} arquivo(s) no mestre NAO estao no manifesto e serao IGNORADOS:" -f $novosMestre.Quantidade) 'Yellow'
        foreach ($n in @($novosMestre.Itens | Select-Object -First 5)) { Write-Item ("  {0}" -f $n) 'DarkYellow' }
        if ($novosMestre.Quantidade -gt 5) { Write-Item ("  ... e mais {0}" -f ($novosMestre.Quantidade - 5)) 'DarkYellow' }
        Write-Item 'Rode a opcao 7 (Recriar manifesto) ou a opcao 1 (Preparar) para inclui-los.' 'DarkGray'
        Write-KitLog 'MANIFESTO_DESATUALIZADO' @{ Quantidade = $novosMestre.Quantidade; Itens = @($novosMestre.Itens); Manifesto = $script:Manifest; Master = $Master }
    }

    $mapa = Get-MapaDestino
    $itens = @($mapa.Itens)
    $grandes = @($mapa.Grandes)
    $ignorados = @($mapa.Ignorados)

    if ($itens.Count -eq 0) { throw ("Nenhum jogo cabe no {0} (todos passam de 4 GB em FAT32 ou sao arquivos USBExtreme)." -f $script:SistemaArquivos) }
    $qtd = $itens.Count
    $tamTotal = Get-TamanhoItens $itens

    Write-Item ("Mestre : {0}" -f $Master)
    Write-Item ("Jogos  : {0} arquivo(s)  {1}  ->  pasta '{2}' do pendrive" -f $qtd, (Format-GB $tamTotal), $script:PastaDestino)

    if ($grandes.Count -gt 0) {
        Write-Host ''
        Write-Item ("ATENCAO: {0} arquivo(s) com mais de 4 GB ficaram de fora (FAT32 nao aceita):" -f $grandes.Count) 'Yellow'
        foreach ($g in ($grandes | Select-Object -First 15)) {
            Write-Item ("  {0}  ({1})" -f $g.Path, (Format-GB ([int64]$g.Length))) 'DarkYellow'
        }
        if ($grandes.Count -gt 15) { Write-Item ("  ... e mais {0}" -f ($grandes.Count - 15)) 'DarkYellow' }
        Write-Item 'Converta esses jogos para USBExtreme (OPLUtil/USBUtil) ou use exFAT (OPL 1.2+).' 'Yellow'
        if (-not $Forcar -and -not $Simular) {
            $resp = Read-Host '  Continuar gravando somente os jogos que cabem no FAT32? (S/N)'
            if ($resp -notmatch '^[SsYy]') { throw 'Cancelado. Nada foi gravado.' }
        }
    }

    if ($ignorados.Count -gt 0) {
        Write-Host ''
        Write-Item ("AVISO: {0} arquivo(s) USBExtreme (ul.*) foram ignorados." -f $ignorados.Count) 'Yellow'
        Write-Item 'Eles devem ficar na RAIZ do pendrive. Copie manualmente se for usar USBExtreme.' 'DarkGray'
    }

    $manifestoGravacao = Join-Path $script:LogDir 'manifest_destino.csv'
    Save-ManifestoAtivo $itens $manifestoGravacao
    Write-KitLog 'GRAVAR_INICIO' @{
        Master = $Master; Manifesto = $script:ManifestAtivo; Destino = $script:PastaDestino
        Jogos = $qtd; Tamanho = $tamTotal; Ignorados = $ignorados.Count; Grandes = $grandes.Count
        Verificar = $Verificar; Paralelo = $Paralelo; SistemaArquivos = $script:SistemaArquivos; Simular = $Simular.IsPresent
        Espelhar = [bool]$script:EspelharAtivo; Motor = $script:MotorCopia; BufferMB = $script:BufferMB
    }
    Write-KitLog 'MANIFESTO_ATIVO' @{ Path = $script:ManifestAtivo; Jogos = $script:TotalJogos; Tamanho = $script:TamanhoAtivo }

    $origemLetra = ''
    if ($Origem) { $origemLetra = $Origem.Trim().TrimEnd(':','\').ToUpper() }
    if ($Drives.Count -gt 0) { $letras = Normalizar-Letras $Drives } else { $letras = Select-Destinos $origemLetra }
    Write-KitLog 'PENDRIVES_SELECIONADOS' @{ Pendrives = @($letras); Origem = $origemLetra; Solicitados = @($Drives) }

    Write-Host ''
    $plano = @()
    $errosPlano = @()
    foreach ($l in $letras) {
        Write-Host ("  conferindo {0}: ..." -f $l) -NoNewline
        try {
            $info = Assert-DestinoSeguro $l
            Assert-FAT32 $info -Maiores4GB @($itens | Where-Object { [int64]$_.Length -gt $script:LimiteFAT32 }).Count
            [void](Ensure-PastaDestino $l)
            $est = Get-EstadoPendrive $l
            $extras = Get-ExtrasPendrive $l
            $plano += [pscustomobject]@{
                Info      = $info
                Faltando  = $est.Faltando
                FaltBytes = $est.Bytes
                UsadoDVD  = $est.Usado
                Extras    = $extras
            }
        } catch {
            $errosPlano += ("{0}: {1}" -f $l, $_.Exception.Message)
        }
        Write-Host ("`r" + (' ' * 80) + "`r") -NoNewline
    }
    Write-Host ''
    if ($errosPlano.Count -gt 0) {
        foreach ($e in $errosPlano) { Write-Item $e 'Red' }
        throw 'Corrija os pendrives acima e tente de novo. Nada foi gravado.'
    }

    $problemas = @()
    foreach ($p in $plano) {
        $precisa = $p.FaltBytes + 64MB
        if ($p.Info.Livre -lt $precisa) {
            $problemas += ("{0}: livre {1}, precisa {2}" -f $p.Info.Letra, (Format-GB $p.Info.Livre), (Format-GB $precisa))
        }
    }

    Write-Host ('  {0,-7} {1,10} {2,10} {3,20} {4,16} {5,18} {6}' -f 'Pendrive','Capacidade','Livre','Do mestre','Falta','Extras','Acao')
    foreach ($p in $plano) {
        $tem = $qtd - $p.Faltando
        $acao = if ($p.Faltando -eq 0) { 'completo' } elseif ($tem -gt 0) { 'completar' } else { 'gravar' }
        $cor = if ($p.Faltando -eq 0) { 'Green' } else { 'Gray' }
        $txtExtras = if ($p.Extras.Quantidade -eq 0) { '-' } else { ("{0} arq. ({1})" -f $p.Extras.Quantidade, (Format-GB $p.Extras.Bytes)) }
        Write-Host ('  {0,-7} {1,10} {2,10} {3,20} {4,16} {5,18} {6}' -f ($p.Info.Letra + ':'), (Format-GB $p.Info.Capacidade), (Format-GB $p.Info.Livre), ("{0} jogo(s) ({1})" -f $tem, (Format-GB ($tamTotal - $p.FaltBytes))), ("{0} jogo(s) ({1})" -f $p.Faltando, (Format-GB $p.FaltBytes)), $txtExtras, $acao) -ForegroundColor $cor
    }
    Write-Host ''

    if (-not $Forcar -and -not $Simular) {
        Write-Host '  Verificacao apos a gravacao?' -ForegroundColor Cyan
        Write-Host '   1 - Completa (SHA256; le tudo de novo, bem mais lenta)'
        Write-Host '   2 - Rapida (confere apenas o tamanho)'
        Write-Host '   3 - Nenhuma (mais rapida: copia igual ao Windows)'
        Write-Host '   4 - Amostra (SHA256 em 1 a cada 10; resto so tamanho)'
        $opVer = (Read-Host ("   Opcao [Enter = {0}]" -f $Verificar)).Trim()
        if ($opVer -eq '1') { $Verificar = 'Completa' }
        elseif ($opVer -eq '2') { $Verificar = 'Rapida' }
        elseif ($opVer -eq '3') { $Verificar = 'Nenhuma' }
        elseif ($opVer -eq '4') { $Verificar = 'Amostra' }
        elseif (-not $opVer) { }
        else { Write-Item 'Opcao invalida, mantendo a configuracao atual.' 'Yellow' }
    }

    if ($problemas.Count -gt 0) {
        foreach ($x in $problemas) { Write-Item ("SEM ESPACO - " + $x) 'Red' }
        throw 'Um ou mais pendrives nao tem espaco suficiente. Nada foi gravado.'
    }

    # Seguranca: arquivos extras so sao apagados com Espelhar=Sim E confirmacao explicita.
    $comExtras = @($plano | Where-Object { $_.Extras.Quantidade -gt 0 })
    if ($comExtras.Count -gt 0) {
        $totalExtras = 0
        $bytesExtras = 0L
        foreach ($p in $comExtras) { $totalExtras += $p.Extras.Quantidade; $bytesExtras += $p.Extras.Bytes }
        Write-Host ''
        $confirmado = [bool]$Forcar
        if ($script:EspelharAtivo) {
            Write-Item ("ATENCAO: {0} arquivo(s) ({1}) na pasta {2} NAO estao no mestre e SERAO APAGADOS." -f $totalExtras, (Format-GB $bytesExtras), $script:PastaDestino) 'Red'
            foreach ($p in $comExtras) {
                Write-Item ("  {0}: {1} arquivo(s) ({2})" -f ($p.Info.Letra + ':'), $p.Extras.Quantidade, (Format-GB $p.Extras.Bytes)) 'DarkRed'
                foreach ($e in @($p.Extras.Itens | Select-Object -First 5)) { Write-Item ("    {0}" -f $e.Path) 'DarkGray' }
                if ($p.Extras.Quantidade -gt 5) { Write-Item ("    ... e mais {0}" -f ($p.Extras.Quantidade - 5)) 'DarkGray' }
            }
            Write-Item 'As outras pastas do pendrive (OPL, ART, VMC, etc.) NAO serao alteradas.' 'DarkGray'
            if (-not $Forcar -and -not $Simular) {
                $confirmado = ((Read-Host '  Digite APAGAR para excluir esses arquivos (outra coisa cancela)') -eq 'APAGAR')
                if (-not $confirmado) { throw 'Cancelado. Nenhum arquivo foi apagado e nada foi gravado.' }
            }
            if ($Simular) { Write-Item '[simulado] os arquivos extras seriam apagados.' 'Yellow' }
        } else {
            Write-Item ("SEGURANCA: {0} arquivo(s) ({1}) extras na pasta {2} serao MANTIDOS." -f $totalExtras, (Format-GB $bytesExtras), $script:PastaDestino) 'Green'
            Write-Item 'Para transformar a pasta em espelho exato do mestre, use a opcao 8 (Espelhar=Sim).' 'DarkGray'
        }
        Write-KitLog 'EXTRAS_DESTINO' @{
            Espelhar = [bool]$script:EspelharAtivo; Quantidade = $totalExtras; Bytes = $bytesExtras
            Confirmado = $confirmado; Simular = [bool]$Simular
            Pendrives = @($comExtras | ForEach-Object { [pscustomobject]@{ Letra = $_.Info.Letra; Arquivos = $_.Extras.Quantidade; Bytes = $_.Extras.Bytes } })
        }
    }

    $estado = @()
    foreach ($p in $plano) { $estado += New-EstadoItem $p.Info.Letra }
    $fila = New-Object System.Collections.Queue
    foreach ($p in $plano) { $fila.Enqueue($p.Info.Letra) }
    $ultimo = [datetime]::MinValue
    $ultimoCheck = [datetime]::MinValue

    Enable-SemSuspensao
    try {
    while ($fila.Count -gt 0 -or @($estado | Where-Object { $_.Fase -in @('Copiando', 'Verificando') }).Count -gt 0) {
        while ($fila.Count -gt 0 -and @($estado | Where-Object { $_.Fase -in @('Copiando', 'Verificando') }).Count -lt $Paralelo) {
            $l = [string]$fila.Dequeue()
            Start-Copia ($estado | Where-Object Letra -eq $l)
        }
        if (((Get-Date) - $ultimoCheck).TotalSeconds -ge 5) {
            foreach ($s in $estado) {
                if ($s.Fase -in @('Copiando', 'Verificando') -and -not [IO.Directory]::Exists($s.Letra + ':\')) {
                    $s.Fase = 'FALHOU'
                    $s.Resultado = 'pendrive desconectado'
                    if ($s.Job) { Remove-Job -Job $s.Job -Force -ErrorAction SilentlyContinue }
                }
            }
            $ultimoCheck = Get-Date
        }
        foreach ($s in $estado) {
            if ($s.Fase -eq 'Copiando' -and $s.Job -and $s.Job.State -in @('Completed', 'Failed', 'Stopped')) { Complete-Copia $s }
            elseif ($s.Fase -eq 'Verificando' -and $s.Job -and $s.Job.State -in @('Completed', 'Failed', 'Stopped')) { Complete-Verificacao $s }
        }
        if (((Get-Date) - $ultimo).TotalSeconds -ge 5) {
            foreach ($s in $estado) {
                if ($s.Fase -in @('Copiando', 'Verificando')) {
                    $prErr = Read-Progresso $s
                    if ($prErr -and $null -ne $prErr.Falhas -and [int]$prErr.Falhas -gt [int]$s.ErrosVistos) {
                        Write-KitLog 'ARQUIVO_ERRO' @{ Pendrive = $s.Letra; Fase = $s.Fase; Falhas = [int]$prErr.Falhas; UltimoErro = [string]$prErr.UltimoErro; JogoAtual = [string]$prErr.Atual }
                        $s.ErrosVistos = [int]$prErr.Falhas
                    }
                }
            }
            $copiando = @($estado | Where-Object Fase -eq 'Copiando').Count
            $verificando = @($estado | Where-Object Fase -eq 'Verificando').Count
            Show-Painel $estado ("GRAVANDO PS2 - {0} copiando, {1} verificando" -f $copiando, $verificando)
            $ultimo = Get-Date
        }
        Start-Sleep -Milliseconds 500
    }
    } finally { Disable-SemSuspensao }
    Show-Painel $estado 'GRAVACAO PS2 CONCLUIDA'

    $ruins = @($estado | Where-Object { $_.Fase -ne 'OK' })
    $ok = @($estado | Where-Object { $_.Fase -eq 'OK' })
    if ($ruins.Count -gt 0) {
        $script:Falhas = $ruins.Count
        Write-Host ''
        Write-Item ("ATENCAO: {0} pendrive(s) com problema." -f $ruins.Count) 'Red'
        foreach ($r in $ruins) {
            Write-Item ("{0}: {1}" -f $r.Letra, $r.Resultado) 'Red'
            foreach ($e in @($r.ErrosItens | Select-Object -First 10)) { Write-Item ("  - {0}" -f $e) 'DarkRed' }
            if (@($r.ErrosItens).Count -gt 10) { Write-Item ("  ... e mais {0} erro(s) no log/json" -f (@($r.ErrosItens).Count - 10)) 'DarkRed' }
        }
    } else {
        Write-Host ''
        if ($Simular) {
            Write-Item ("Simulacao concluida. Pendrives: {0} OK (nao gravou nada)." -f ((@($ok | ForEach-Object { $_.Letra + ':' }) -join ', '))) 'Green'
        } else {
            $txtVer = if ($Verificar -eq 'Nenhuma') { 'sem verificacao extra' } else { "verificacao: $Verificar" }
            Write-Item ("Todos os pendrives foram gravados com a pasta {0} ({1})." -f $script:PastaDestino, $txtVer) 'Green'
        }
    }

    $rel = Join-Path $script:LogDir ("relatorio_{0:yyyyMMdd_HHmmss}.txt" -f (Get-Date))
    $fsDestino = @($plano | ForEach-Object { $_.Info.FS } | Where-Object { $_ } | Select-Object -Unique) -join ','
    $linhasRel = @(
        "Relatorio de gravacao PS2 - " + (Get-Date).ToString('s'),
        "Mestre: $Master",
        "Pasta destino: $script:PastaDestino",
        "Jogos: $qtd  Tamanho: $(Format-GB $tamTotal)",
        "Ignorados >4GB: $($grandes.Count)   USBExtreme: $($ignorados.Count)",
        "Motor: $($script:MotorCopia)  Buffer: $($script:BufferMB)MB  Verificar: $Verificar  Paralelo: $Paralelo",
        "SistemaArquivos: $($script:SistemaArquivos)  FS destino detectado: $fsDestino",
        "Obs: MB/s = bytes efetivamente gravados / tempo de copia (nao inclui preparacao/verificacao).",
        ''
    )
    foreach ($s in ($estado | Sort-Object Letra)) {
        $seg = if ($s.Inicio) { [math]::Round(((Get-Date) - $s.Inicio).TotalSeconds, 1) } else { 0 }
        $pInfo = @($plano | Where-Object { $_.Info.Letra -eq $s.Letra } | Select-Object -First 1)
        $modelo = ''; $fs = ''; $bus = ''
        if ($pInfo) { $modelo = [string]$pInfo.Info.Modelo; $fs = [string]$pInfo.Info.FS; $bus = [string]$pInfo.Info.Disco.BusType }
        $linhasRel += ("{0}: {1} - {2}" -f $s.Letra, $s.Fase, $s.Resultado)
        $linhasRel += ("  Modelo={0} FS={1} Bus={2} Motor={3} BufferMB={4} BytesGravados={5} Prep={6}s Copia={7}s TotalMotor={8}s MBsMedio={9} TempoSessao={10}s" -f $modelo, $fs, $bus, $s.Motor, $s.BufferMB, $s.BytesGravados, $s.PrepSeg, $s.CopiaSeg, $s.TotalSeg, $s.MBsMedio, $seg)
        foreach ($e in @($s.ErrosItens | Select-Object -First 20)) { $linhasRel += ("  ERRO: {0}" -f $e) }
        if (@($s.ErrosItens).Count -gt 20) { $linhasRel += ("  ... e mais {0} erro(s)" -f (@($s.ErrosItens).Count - 20)) }
    }
    Set-Content -LiteralPath $rel -Value $linhasRel -Encoding UTF8
    Write-Item ("Relatorio: " + $rel) 'DarkGray'
    Write-Item ("Eventos JSONL: " + $script:EventLog) 'DarkGray'
    Write-Item ("Transcricao  : " + $script:TranscriptPath) 'DarkGray'
    Write-KitLog 'GRAVAR_FIM' @{
        OK = $ok.Count; Falhas = $ruins.Count; PendrivesOK = @($ok | ForEach-Object { $_.Letra })
        PendrivesRuins = @($ruins | ForEach-Object { [pscustomobject]@{ Letra = $_.Letra; Fase = $_.Fase; Resultado = $_.Resultado; Falhas = $_.Falhas } })
        Motor = $script:MotorCopia; BufferMB = $script:BufferMB; Verificar = $Verificar
        Pendrives = @($estado | ForEach-Object { [pscustomobject]@{ Letra = $_.Letra; Fase = $_.Fase; Motor = $_.Motor; BufferMB = $_.BufferMB; BytesGravados = $_.BytesGravados; PrepSeg = $_.PrepSeg; CopiaSeg = $_.CopiaSeg; TotalSeg = $_.TotalSeg; MBsMedio = $_.MBsMedio; Falhas = $_.Falhas } })
        Relatorio = $rel; EventLog = $script:EventLog; Transcript = $script:TranscriptPath
    }

    try { $host.UI.RawUI.WindowTitle = "Concluido - $($ok.Count) OK, $($ruins.Count) falha(s)" } catch { }
    Invoke-BeepFim ($ruins.Count -eq 0)

    if ($ok.Count -gt 0 -and -not $Simular) {
        $resp = Read-Host ("  Ejetar com seguranca os pendrives OK ({0})? (S/N)" -f (($ok | ForEach-Object { $_.Letra + ':' }) -join ', '))
        if ($resp -match '^[SsYy]') { Invoke-Ejetar @($ok | ForEach-Object { $_.Letra }) }
    }
}

# ----------------------------------------------------------------------------
#  FASE 3 - Verificar pendrives
# ----------------------------------------------------------------------------

function Invoke-Verificar {
    Write-Secao 'VERIFICAR PENDRIVES - JOGOS PS2'

    if (-not (Test-Path -LiteralPath $script:Manifest)) { throw 'Manifesto nao encontrado. Rode Preparar primeiro.' }

    $mapa = Get-MapaDestino
    $itens = @($mapa.Itens)
    if ($itens.Count -eq 0) { throw 'Nenhum jogo para verificar.' }
    if (@($mapa.Grandes).Count -gt 0) {
        Write-Item ("AVISO: {0} arquivo(s) >4GB serao ignorados (nao cabem em FAT32)." -f @($mapa.Grandes).Count) 'Yellow'
    }
    if (@($mapa.Ignorados).Count -gt 0) {
        Write-Item ("AVISO: {0} arquivo(s) USBExtreme (ul.*) serao ignorados." -f @($mapa.Ignorados).Count) 'Yellow'
    }

    $manifesto = Join-Path $script:LogDir 'manifest_destino.csv'
    Save-ManifestoAtivo $itens $manifesto

    if ($Drives.Count -gt 0) { $letras = Normalizar-Letras $Drives } else { $letras = Select-Destinos '' }

    $estado = @()
    foreach ($l in $letras) {
        $info = Assert-DestinoSeguro $l
        Assert-FAT32 $info
        $estado += New-EstadoItem $l
    }

    $fila = New-Object System.Collections.Queue
    foreach ($l in $letras) { $fila.Enqueue($l) }
    $ultimo = [datetime]::MinValue
    $ultimoCheck = [datetime]::MinValue

    Enable-SemSuspensao
    try {
    while ($fila.Count -gt 0 -or @($estado | Where-Object Fase -eq 'Verificando').Count -gt 0) {
        while ($fila.Count -gt 0 -and @($estado | Where-Object Fase -eq 'Verificando').Count -lt $Paralelo) {
            $l = [string]$fila.Dequeue()
            Start-Verificacao ($estado | Where-Object Letra -eq $l)
        }
        if (((Get-Date) - $ultimoCheck).TotalSeconds -ge 5) {
            foreach ($s in $estado) {
                if ($s.Fase -eq 'Verificando' -and -not [IO.Directory]::Exists($s.Letra + ':\')) {
                    $s.Fase = 'FALHOU'
                    $s.Resultado = 'pendrive desconectado'
                    if ($s.Job) { Remove-Job -Job $s.Job -Force -ErrorAction SilentlyContinue }
                }
            }
            $ultimoCheck = Get-Date
        }
        foreach ($s in $estado) {
            if ($s.Fase -eq 'Verificando' -and $s.Job -and $s.Job.State -in @('Completed', 'Failed', 'Stopped')) { Complete-Verificacao $s }
        }
        if (((Get-Date) - $ultimo).TotalSeconds -ge 5) {
            Show-Painel $estado ("VERIFICANDO PS2 - {0} em andamento" -f @($estado | Where-Object Fase -eq 'Verificando').Count)
            $ultimo = Get-Date
        }
        Start-Sleep -Milliseconds 500
    }
    } finally { Disable-SemSuspensao }
    Show-Painel $estado 'VERIFICACAO PS2 CONCLUIDA'

    $ruins = @($estado | Where-Object { $_.Fase -ne 'OK' })
    if ($ruins.Count -gt 0) {
        $script:Falhas = $ruins.Count
        Write-Host ''
        foreach ($r in $ruins) {
            Write-Item ("{0}: {1}" -f $r.Letra, $r.Resultado) 'Red'
            $json = Join-Path $script:LogDir ("verificar_{0}.json" -f $r.Letra)
            if (Test-Path -LiteralPath $json) {
                $d = Get-Content -LiteralPath $json -Raw | ConvertFrom-Json
                foreach ($it in @($d.Itens | Select-Object -First 5)) { Write-Item ("   " + $it.Path + " -> " + $it.Motivo) 'DarkRed' }
            }
        }
    } else {
        Write-Host ''
        Write-Item 'Todos os pendrives conferem com o mestre.' 'Green'
    }
    try { $host.UI.RawUI.WindowTitle = "Verificacao PS2 concluida - $(@($estado | Where-Object Fase -eq 'OK').Count) OK, $($ruins.Count) falha(s)" } catch { }
    Invoke-BeepFim ($ruins.Count -eq 0)
}

# ----------------------------------------------------------------------------
#  Testar pendrive
# ----------------------------------------------------------------------------

function Invoke-Testar {
    param([switch]$Completo)

    Write-Secao 'TESTAR PENDRIVE - velocidade e integridade'
    if ($Drives.Count -gt 0) { $letras = Normalizar-Letras $Drives } else { $letras = Select-Destinos '' }

    $bloco = 4MB
    $capacidade = ($Completo -or $TesteCapacidade)
    $mb = if ($TesteMB -gt 0) { $TesteMB } else { 256 }
    $sha = [Security.Cryptography.SHA256]::Create()

    $resultadosTeste = @()
    foreach ($l in $letras) {
        $info = Assert-DestinoSeguro $l
        $raiz = $l + ':\'
        Write-Host ''
        Write-Host ("  === {0}: === {1} | {2} | {3}" -f $l, $info.Disco.FriendlyName, $info.Volume.FileSystem, (Format-GB $info.Capacidade)) -ForegroundColor Cyan
        $tipoPart = if ($info.OffsetMB -eq 0) { 'superfloppy (alguns aparelhos antigos nao gostam)' } else { 'MBR normal' }
        Write-Host ("  Particao: offset {0} MB - {1}" -f $info.OffsetMB, $tipoPart) -ForegroundColor DarkGray

        $buf = New-Object byte[] $bloco
        $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
        $rng.GetBytes($buf)
        $rng.Dispose()
        $hashBuf = $sha.ComputeHash($buf)

        $arquivo = Join-Path $raiz ("_teste_kit_{0}.bin" -f (Get-Random))
        $chunks = if ($capacidade) { [int][math]::Floor(($info.Livre - 64MB) / $bloco) } else { [int][math]::Floor(($mb * 1MB) / $bloco) }
        if ($chunks -lt 1) { Write-Item 'Espaco livre insuficiente para testar.' 'Red'; continue }
        Write-Host ("  Testando {0}..." -f (Format-GB ($chunks * $bloco)))

        $sw = [Diagnostics.Stopwatch]::StartNew()
        $gravados = 0
        $erroGravacao = ''
        try {
            # Mesmo buffer e dica sequencial do motor de copia: o teste mede o gargalo real.
            $fs = New-Object IO.FileStream($arquivo, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None, 4MB, [IO.FileOptions]::SequentialScan)
            try {
                for ($i = 0; $i -lt $chunks; $i++) {
                    $fs.Write($buf, 0, $buf.Length)
                    $gravados++
                    if ($capacidade -and ($i % 64 -eq 0)) {
                        Write-Host ("`r  gravando {0} de {1}   " -f (Format-GB ($gravados * $bloco)), (Format-GB ($chunks * $bloco))) -NoNewline
                    }
                }
                $fs.Flush($true)
            } finally { $fs.Dispose() }
        } catch { $erroGravacao = $_.Exception.Message }
        $sw.Stop()
        if ($capacidade) { Write-Host '' }
        $velW = if ($sw.Elapsed.TotalSeconds -gt 0) { ($gravados * $bloco / 1MB) / $sw.Elapsed.TotalSeconds } else { 0 }

        $sw.Restart()
        $lidos = 0
        $ruins = 0
        $primeiroRuim = -1
        if ($gravados -gt 0) {
            $fs = New-Object IO.FileStream($arquivo, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read, 4MB, [IO.FileOptions]::SequentialScan)
            try {
                $rd = New-Object byte[] $bloco
                for ($i = 0; $i -lt $gravados; $i++) {
                    $n = 0
                    while ($n -lt $rd.Length) {
                        $r = $fs.Read($rd, $n, $rd.Length - $n)
                        if ($r -le 0) { break }
                        $n += $r
                    }
                    if ($n -ne $rd.Length) { $ruins++; if ($primeiroRuim -lt 0) { $primeiroRuim = $i }; break }
                    $h = $sha.ComputeHash($rd)
                    $igual = $true
                    for ($k = 0; $k -lt $h.Length; $k++) { if ($h[$k] -ne $hashBuf[$k]) { $igual = $false; break } }
                    if (-not $igual) { $ruins++; if ($primeiroRuim -lt 0) { $primeiroRuim = $i } }
                    $lidos++
                }
            } finally { $fs.Dispose() }
        }
        $sw.Stop()
        $velR = if ($sw.Elapsed.TotalSeconds -gt 0) { ($lidos * $bloco / 1MB) / $sw.Elapsed.TotalSeconds } else { 0 }
        try { Remove-Item -LiteralPath $arquivo -Force -ErrorAction SilentlyContinue } catch { }

        Write-Host ("  Gravou {0} | Leu {1} | Escrita {2:N1} MB/s | Leitura {3:N1} MB/s" -f (Format-GB ($gravados * $bloco)), (Format-GB ($lidos * $bloco)), $velW, $velR)
        $statusTeste = 'OK'
        if ($erroGravacao) { $statusTeste = 'ERRO_GRAVACAO'; Write-Item ("ERRO ao gravar: " + $erroGravacao) 'Red' }
        elseif ($ruins -gt 0) { $statusTeste = 'CORROMPIDO'; Write-Item ("FALHOU: {0} trecho(s) corrompido(s). Primeiro erro em ~{1}." -f $ruins, (Format-GB ($primeiroRuim * $bloco))) 'Red'; $script:Falhas++ }
        elseif ($gravados -ne $chunks) { $statusTeste = 'INCOMPLETO'; Write-Item 'ATENCAO: a gravacao parou antes do fim - pode ser capacidade falsa ou pendrive ruim.' 'Yellow'; $script:Falhas++ }
        else { Write-Item 'OK: gravou e leu de volta sem nenhuma diferenca.' 'Green' }
        $resultadosTeste += [pscustomobject]@{
            Letra = $l; Modelo = $info.Disco.FriendlyName; FS = $info.Volume.FileSystem; CapacidadeGB = [math]::Round($info.Capacidade / 1GB, 2)
            OffsetMB = $info.OffsetMB; TestadoMB = [math]::Round(($gravados * $bloco) / 1MB, 1)
            EscritaMBs = [math]::Round($velW, 2); LeituraMBs = [math]::Round($velR, 2)
            Status = $statusTeste; Erro = $erroGravacao; Ruins = $ruins
        }
    }
    try { $sha.Dispose() } catch { }
    if ($resultadosTeste.Count -gt 0) {
        $relTeste = Join-Path $script:LogDir ("teste_{0:yyyyMMdd_HHmmss}.txt" -f (Get-Date))
        $linhasTeste = @("Teste de pendrive PS2 - $(Get-Date -Format s)", "Motor atual: $($script:MotorCopia)  BufferMB: $($script:BufferMB)", '')
        foreach ($rt in $resultadosTeste) {
            $linhasTeste += ("{0}: {1} | FS={2} | {3}GB | OffsetMB={4} | Testado={5}MB | Escrita={6}MB/s | Leitura={7}MB/s | {8}" -f $rt.Letra, $rt.Modelo, $rt.FS, $rt.CapacidadeGB, $rt.OffsetMB, $rt.TestadoMB, $rt.EscritaMBs, $rt.LeituraMBs, $rt.Status)
            if ($rt.Erro) { $linhasTeste += ("  ERRO: " + $rt.Erro) }
        }
        Set-Content -LiteralPath $relTeste -Value $linhasTeste -Encoding UTF8
        Write-Item ("Relatorio de teste: " + $relTeste) 'DarkGray'
        Write-KitLog 'TESTE_PENDRIVE' @{ Resultados = @($resultadosTeste); Relatorio = $relTeste }
    }
}

# ----------------------------------------------------------------------------
#  Formatar
# ----------------------------------------------------------------------------

function Invoke-Formatar {
    Write-Secao ("FORMATAR PENDRIVES - {0} / MBR (PS2/OPL)" -f $script:SistemaArquivos)

    if (-not (Test-Admin)) { throw 'Abra como Administrador (use FORMATAR-COMO-ADMIN-PS2.bat).' }
    if ($Drives.Count -gt 0) { $letras = Normalizar-Letras $Drives } else { $letras = Select-Destinos '' }

    Write-Item 'Feche o Explorer e qualquer programa que esteja usando os pendrives.' 'DarkGray'
    foreach ($l in $letras) {
        try {
            $info = Assert-DestinoSeguro $l
            Write-Host ''
            Write-Host ("  {0}: | disco {1} | {2} | {3} | FS atual: {4}" -f $info.Letra, $info.Disco.Number, $info.Disco.FriendlyName, (Format-GB $info.Capacidade), $info.Volume.FileSystem) -ForegroundColor Cyan
            if ($Simular) { Write-Item ("[simulado] Clear-Disk + Initialize-Disk MBR + {0} + pasta destino" -f $script:SistemaArquivos) 'Yellow'; continue }
            if (-not $Forcar -and (Read-Host '  Digite APAGAR para reformatar este pendrive') -ne 'APAGAR') { Write-Item 'pulado' 'DarkGray'; continue }

            if ($script:UsaFAT32 -and $info.Capacidade -gt 32GB) {
                Write-Item ("AVISO: {0}: tem {1}. O Windows nao formata FAT32 acima de 32 GB." -f $info.Letra, (Format-GB $info.Capacidade)) 'Yellow'
                Write-Item 'Use o programa FAT32 Format (guiformat) e depois volte para gravar (opcao 2), ou SistemaArquivos=exFAT.' 'Yellow'
                if (-not $Forcar -and (Read-Host '  Tentar mesmo assim? (S/N)') -notmatch '^[SsYy]') { continue }
            }

            Clear-Disk -Number $info.Disco.Number -RemoveData -Confirm:$false -ErrorAction Stop
            $d2 = Get-Disk -Number $info.Disco.Number
            if ($d2.PartitionStyle -eq 'RAW') {
                Initialize-Disk -Number $info.Disco.Number -PartitionStyle MBR -Confirm:$false -ErrorAction Stop
            }
            $part = New-Partition -DiskNumber $info.Disco.Number -UseMaximumSize -DriveLetter ([char]$info.Letra) -ErrorAction Stop
            Format-Volume -Partition $part -FileSystem $script:SistemaArquivos -NewFileSystemLabel $script:NomeVolume -Confirm:$false -ErrorAction Stop | Out-Null
            Start-Sleep -Seconds 2
            $v2 = Get-Volume -DriveLetter $info.Letra -ErrorAction SilentlyContinue
            $pasta = Get-PastaDestinoPendrive $info.Letra
            $criou = $false
            for ($i = 0; $i -lt 15; $i++) {
                try {
                    if (Test-Path -LiteralPath $pasta -PathType Container) { $criou = $true; break }
                    New-Item -ItemType Directory -Path $pasta -Force -ErrorAction Stop | Out-Null
                    $criou = $true
                    break
                } catch { Start-Sleep -Seconds 1 }
            }
            if ($criou) {
                Write-Item ("OK: {0}: formatado {1} / MBR. Pasta {2} criada." -f $info.Letra, $(if ($v2) { $v2.FileSystem } else { $script:SistemaArquivos }), $script:PastaDestino) 'Green'
            } else {
                Write-Item ("OK: {0}: formatado, mas nao consegui criar a pasta {1}. Crie manualmente." -f $info.Letra, $script:PastaDestino) 'Yellow'
            }
        } catch {
            Write-Item ("FALHOU {0}: {1}" -f $l, $_.Exception.Message) 'Red'
            $script:Falhas++
        }
    }
}

# ----------------------------------------------------------------------------
#  Checagem PS2 / FAT32
# ----------------------------------------------------------------------------

function Invoke-Checagem {
    Write-Secao ("CHECAGEM PS2 / {0}" -f $script:SistemaArquivos)

    $rows = @()
    $origemNome = ''
    if (Test-Path -LiteralPath $script:Manifest) {
        $rows = @(Import-Csv -LiteralPath $script:Manifest)
        $origemNome = 'manifesto'
    } elseif (Test-Path -LiteralPath $Master) {
        Write-Item 'Manifesto nao encontrado; lendo a pasta mestre diretamente...'
        foreach ($f in @(Get-ArquivosMestre $Master)) {
            $rows += [pscustomobject]@{ Path = $f.FullName.Substring($Master.Length).TrimStart('\'); Length = $f.Length; Hash = '' }
        }
        $origemNome = 'pasta mestre'
    } else {
        throw 'Nao encontrei manifesto nem pasta mestre. Rode Preparar primeiro.'
    }

    $totalBytes = 0L
    $grandes = New-Object System.Collections.Generic.List[object]
    $exts = @{}
    $invalidos = New-Object System.Collections.Generic.List[string]
    $longos = New-Object System.Collections.Generic.List[string]
    $naoJogo = New-Object System.Collections.Generic.List[string]
    $ul = New-Object System.Collections.Generic.List[string]
    $nomes = @{}
    $dup = 0
    $nomeRuim = [regex]'[\x00-\x1F"*:<>?|]'

    foreach ($r in $rows) {
        $rel = [string]$r.Path
        $len = [int64]$r.Length
        $totalBytes += $len
        $nome = [IO.Path]::GetFileName($rel)
        $ext = [IO.Path]::GetExtension($nome).ToLowerInvariant()
        if (-not $ext) { $ext = '(sem extensao)' }
        if (-not $exts.ContainsKey($ext)) { $exts[$ext] = 0 }
        $exts[$ext]++

        if ($script:UsaFAT32 -and $len -gt $script:LimiteFAT32) { $grandes.Add([pscustomobject]@{ Path = $rel; Length = $len }) }
        if ($nome -match '^ul\.') { $ul.Add($rel) }
        elseif ($ext -notin @('.iso', '.zso')) { $naoJogo.Add($rel) }

        $partes = $rel -split '[\\/]'
        foreach ($parte in $partes) {
            if (-not $parte) { continue }
            if ($nomeRuim.IsMatch($parte) -or $parte.EndsWith(' ') -or $parte.EndsWith('.')) { $invalidos.Add($rel); break }
        }
        if ($rel.Length -gt 240) { $longos.Add($rel) }

        $nSeguro = Get-NomeDestinoSeguro $nome
        if ($nomes.ContainsKey($nSeguro)) { $dup++ } else { $nomes[$nSeguro] = 1 }
    }

    $avisos = 0
    Write-Item ("Origem: {0}   Arquivos: {1}   Tamanho: {2}" -f $origemNome, $rows.Count, (Format-GB $totalBytes))
    Write-Item ("Pasta destino no pendrive: {0}" -f $script:PastaDestino)
    Write-Host ''

    if ($grandes.Count -gt 0) {
        Write-Item ("BLOQUEIO: {0} arquivo(s) passam de 4 GB e NAO cabem em FAT32:" -f $grandes.Count) 'Red'
        foreach ($g in ($grandes | Select-Object -First 15)) { Write-Item ("  {0}  ({1})" -f $g.Path, (Format-GB ([int64]$g.Length))) 'DarkRed' }
        Write-Item 'Converta para USBExtreme (OPLUtil/USBUtil) ou use exFAT (OPL 1.2+).' 'Yellow'
        $avisos++
    } else {
        Write-Item 'OK: nenhum arquivo passa do limite de 4 GB do FAT32.' 'Green'
    }

    if ($ul.Count -gt 0) {
        Write-Item ("AVISO: {0} arquivo(s) USBExtreme (ul.*). Eles devem ficar na RAIZ do pendrive, nao na pasta {1}." -f $ul.Count, $script:PastaDestino) 'Yellow'
        foreach ($x in ($ul | Select-Object -First 10)) { Write-Item ("  " + $x) 'DarkYellow' }
        $avisos++
    }
    if ($naoJogo.Count -gt 0) {
        Write-Item ("AVISO: {0} arquivo(s) nao sao .iso/.zso (o OPL pode nao reconhecer)." -f $naoJogo.Count) 'Yellow'
        foreach ($x in ($naoJogo | Select-Object -First 10)) { Write-Item ("  " + $x) 'DarkYellow' }
        $avisos++
    } else {
        Write-Item 'OK: todos os arquivos sao .iso ou .zso.' 'Green'
    }
    if ($invalidos.Count -gt 0) {
        Write-Item ("AVISO: {0} arquivo(s) com nome problematico para FAT32 (serao ajustados ao copiar)." -f $invalidos.Count) 'Yellow'
        foreach ($x in ($invalidos | Select-Object -First 10)) { Write-Item ("  " + $x) 'DarkYellow' }
        $avisos++
    } else {
        Write-Item 'OK: nenhum caractere invalido FAT32 nos nomes.' 'Green'
    }
    if ($longos.Count -gt 0) {
        Write-Item ("AVISO: {0} caminho(s) muito longos (>240 caracteres)." -f $longos.Count) 'Yellow'
        foreach ($x in ($longos | Select-Object -First 10)) { Write-Item ("  " + $x) 'DarkYellow' }
        $avisos++
    } else {
        Write-Item 'OK: sem caminhos muito longos.' 'Green'
    }
    if ($dup -gt 0) {
        Write-Item ("AVISO: {0} arquivo(s) com nome repetido em pastas diferentes. Serao renomeados com (2), (3)... na pasta {1}." -f $dup, $script:PastaDestino) 'Yellow'
        $avisos++
    }

    Write-Host ''
    Write-Host '  Extensoes:' -ForegroundColor Cyan
    $exts.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 12 | ForEach-Object {
        Write-Item ("{0,6}  {1}" -f $_.Value, $_.Key)
    }

    $rel = Join-Path $script:LogDir ("checagem_{0:yyyyMMdd_HHmmss}.txt" -f (Get-Date))
    $linhas = @(
        "Checagem PS2/$($script:SistemaArquivos) - $(Get-Date -Format s)",
        "Origem: $origemNome",
        "Arquivos: $($rows.Count)  Tamanho: $(Format-GB $totalBytes)",
        "Pasta destino: $script:PastaDestino",
        "Avisos: $avisos",
        ''
    )
    if ($grandes.Count -gt 0) { $linhas += 'Arquivos >4GB (nao cabem em FAT32):'; $linhas += ($grandes | ForEach-Object { '  ' + $_.Path }); $linhas += '' }
    if ($ul.Count -gt 0) { $linhas += 'USBExtreme (ul.*) - devem ficar na raiz:'; $linhas += ($ul | ForEach-Object { '  ' + $_ }); $linhas += '' }
    if ($naoJogo.Count -gt 0) { $linhas += 'Nao ISO/ZSO:'; $linhas += ($naoJogo | ForEach-Object { '  ' + $_ }); $linhas += '' }
    if ($invalidos.Count -gt 0) { $linhas += 'Nomes problematicos:'; $linhas += ($invalidos | ForEach-Object { '  ' + $_ }); $linhas += '' }
    if ($longos.Count -gt 0) { $linhas += 'Caminhos longos:'; $linhas += ($longos | ForEach-Object { '  ' + $_ }); $linhas += '' }
    Set-Content -LiteralPath $rel -Value $linhas -Encoding UTF8
    Write-Host ''
    Write-Item ("Relatorio salvo: {0}" -f $rel) 'DarkGray'
    if ($avisos -eq 0) { Write-Item 'Nenhum aviso. Pode gravar.' 'Green' }
}

# ----------------------------------------------------------------------------
#  Feedback e ejetar
# ----------------------------------------------------------------------------

function Invoke-BeepFim([bool]$ok) {
    try {
        if ($ok) {
            [Console]::Beep(880, 180); Start-Sleep -Milliseconds 60
            [Console]::Beep(1100, 220)
        } else {
            [Console]::Beep(300, 250); Start-Sleep -Milliseconds 80
            [Console]::Beep(220, 350)
        }
    } catch { }
}

function Invoke-Ejetar([string[]]$letras) {
    $shell = $null
    try { $shell = New-Object -ComObject Shell.Application } catch { $shell = $null }
    foreach ($l in @($letras)) {
        $letra = $l.Trim().TrimEnd(':','\').ToUpper()
        if ($letra -notmatch '^[A-Z]$') { continue }
        $nome = $letra + ':'
        $ok = $false
        if ($shell) {
            try {
                $ns = $shell.Namespace(17) # Meu Computador / This PC
                $item = $ns.ParseName($nome)
                if (-not $item) { $item = $ns.ParseName($nome + '\') }
                if ($item) {
                    $verbo = $item.Verbs() | Where-Object { $_.Name -match 'ejeta|eject' } | Select-Object -First 1
                    if ($verbo) { $verbo.DoIt(); $ok = $true }
                }
            } catch { }
        }
        if ($ok) {
            Start-Sleep -Milliseconds 800
            $ainda = Get-Volume -DriveLetter $letra -ErrorAction SilentlyContinue
            if ($ainda) { Write-Item ("{0}: pedido de ejetar enviado, mas a unidade ainda aparece. Feche programas e tente Remover hardware com seguranca." -f $nome) 'Yellow' }
            else { Write-Item ("{0}: ejetado com seguranca." -f $nome) 'Green' }
        } else {
            Write-Item ("{0}: nao consegui ejetar automaticamente. Use 'Remover hardware com seguranca' na barra de tarefas." -f $nome) 'Yellow'
        }
    }
}

# ----------------------------------------------------------------------------
#  Status
# ----------------------------------------------------------------------------

function Invoke-Status {
    Write-Secao 'STATUS DAS UNIDADES'

    $vols = @(Get-VolumesRemoviveis)
    if ($vols.Count -eq 0) {
        Write-Item 'Nenhum pendrive removivel conectado.' 'Yellow'
    } else {
        $linhas = @()
        foreach ($v in $vols) {
            $linhas += [pscustomobject]@{
                Pendrive = ($v.Letra + ':')
                Rotulo   = $v.Rotulo
                FS       = $v.FS
                'GB'     = [math]::Round($v.Bytes / 1GB, 1)
                LivreGB  = [math]::Round($v.Livre / 1GB, 1)
                Disco    = $v.Disco
                OffsetMB = $v.OffsetMB
                Saude    = $v.Saude
                Modelo   = $v.Modelo
            }
        }
        Write-Host (($linhas | Format-Table -AutoSize | Out-String).TrimEnd())
    }

    Write-Host ''
    Write-Item ("Pasta destino no pendrive: {0}" -f $script:PastaDestino)
    if (Test-Path -LiteralPath $Master) {
        $sz = 0L
        $n = 0
        Get-ChildItem -LiteralPath $Master -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object { $sz += $_.Length; $n++ }
        Write-Item ("Mestre   : {0}  ({1} arquivo(s), {2})" -f $Master, $n, (Format-GB $sz)) 'Gray'
    } else {
        Write-Item ("Mestre   : {0} (ainda nao criado - use a opcao 1)" -f $Master) 'Yellow'
    }
    if (Test-Path -LiteralPath $script:Manifest) {
        $rows = @(Import-Csv -LiteralPath $script:Manifest)
        $grandes = @($rows | Where-Object { [int64]$_.Length -gt $script:LimiteFAT32 })
        Write-Item ("Manifesto: {0} arquivo(s)  ({1} acima de 4 GB)" -f $rows.Count, $grandes.Count) 'Gray'
    } else {
        Write-Item 'Manifesto: nao existe (rode Preparar)' 'Yellow'
    }
}

# ----------------------------------------------------------------------------
#  Configurar / diagnostico / ajuda
# ----------------------------------------------------------------------------

function Invoke-Configurar {
    Write-Secao 'CONFIGURAR KIT PS2'

    Write-Item ("Pasta mestre: {0}" -f $Master)
    $r = Read-Host '  Nova pasta mestre (Enter para manter)'
    if ($r) {
        $r = $r.Trim().Trim('"')
        if ($r.Length -lt 3) { Write-Item 'Caminho muito curto - ignorado.' 'Yellow' }
        elseif (-not (Get-Volume -DriveLetter $r.Substring(0, 1) -ErrorAction SilentlyContinue)) { Write-Item 'Unidade nao existe - ignorado.' 'Yellow' }
        else {
            $rResolved = $r.TrimEnd('\')
            if (Test-Path -LiteralPath $r) { $rResolved = (Resolve-Path -LiteralPath $r).Path.TrimEnd('\') }
            $script:Master = $rResolved
            $Master = $script:Master
            $script:Cfg['Master'] = $script:Master
        }
    }

    Write-Item ("Pasta destino no pendrive: {0}" -f $script:PastaDestino)
    $p = Read-Host '  Nova pasta destino (Enter para manter; padrao DVD)'
    if ($p) {
        try {
            $nova = Normalize-PastaDestino $p
            $script:PastaDestino = $nova
            $script:Cfg['PastaDestino'] = $nova
        } catch { Write-Item $_.Exception.Message 'Yellow' }
    }

    $v = (Read-Host ("  Verificacao [Nenhuma/Rapida/Amostra/Completa] (atual: {0})" -f $script:Cfg['Verificar'])).Trim()
    if ($v -in @('Completa', 'Rapida', 'Amostra', 'Nenhuma')) { $script:Cfg['Verificar'] = $v; $script:Verificar = $v }

    $p = Read-Host ("  Pendrives ao mesmo tempo (1 = um por vez, 2 a 8 = paralelo; atual: {0})" -f $script:Cfg['Paralelo'])
    $n = 0
    if ([int]::TryParse($p, [ref]$n) -and $n -ge 1 -and $n -le 8) { $script:Cfg['Paralelo'] = [string]$n; $script:Paralelo = $n }

    $nv = Read-Host ("  Nome do volume ao formatar (atual: {0}, Enter para manter)" -f $script:NomeVolume)
    if ($nv) {
        $nv = ($nv.Trim() -replace '[^A-Za-z0-9 _-]', '')
        if (-not $nv) { Write-Item 'Nome invalido - ignorado.' 'Yellow' }
        elseif ($nv.Length -gt 11) { Write-Item 'Nome muito longo (maximo 11 caracteres) - ignorado.' 'Yellow' }
        else { $script:NomeVolume = $nv; $script:Cfg['NomeVolume'] = $nv }
    }

    $sf = (Read-Host ("  Sistema de arquivos [FAT32/exFAT] (atual: {0})" -f $script:SistemaArquivos)).Trim()
    if ($sf -match '(?i)^(FAT32|exFAT)$') {
        $script:SistemaArquivos = if ($sf -match '(?i)^exfat$') { 'exFAT' } else { 'FAT32' }
        $script:UsaFAT32 = ($script:SistemaArquivos -eq 'FAT32')
        $script:MaxFileSize = if ($script:UsaFAT32) { $script:LimiteFAT32 } else { 0L }
        $script:Cfg['SistemaArquivos'] = $script:SistemaArquivos
        if ($script:UsaFAT32 -eq $false) { Write-Item 'exFAT requer OPL 1.2+; sem limite de 4GB.' 'DarkGray' }
    }

    $scd = (Read-Host ("  Separar jogos CD (pasta {0} na raiz) vs DVD [Sim/Nao] (atual: {1})" -f $script:PastaCD, $script:Cfg['SepararCD'])).Trim().ToLowerInvariant()
    if ($scd -in @('sim', 'nao', '1', '0', 'true', 'false', 's', 'n', 'yes', 'no')) {
        $script:SepararCD = ($scd -in @('sim', '1', 'true', 's', 'yes'))
        $script:Cfg['SepararCD'] = if ($script:SepararCD) { 'Sim' } else { 'Nao' }
    }

    if ($script:SepararCD) {
        $pcd = (Read-Host ("  Pasta de CD na raiz do pendrive (atual: {0})" -f $script:PastaCD)).Trim()
        if ($pcd) {
            try { $script:PastaCD = Normalize-PastaDestino $pcd; $script:Cfg['PastaCD'] = $script:PastaCD }
            catch { Write-Item $_.Exception.Message 'Yellow' }
        }
    }

    $ue = (Read-Host ("  Gravar arquivos USBExtreme (ul.*) na RAIZ do pendrive [Sim/Nao] (atual: {0})" -f $script:Cfg['UsbExtreme'])).Trim().ToLowerInvariant()
    if ($ue -in @('sim', 'nao', '1', '0', 'true', 'false', 's', 'n', 'yes', 'no')) {
        $script:UsbExtreme = ($ue -in @('sim', '1', 'true', 's', 'yes'))
        $script:Cfg['UsbExtreme'] = if ($script:UsbExtreme) { 'Sim' } else { 'Nao' }
    }

    $so = (Read-Host ("  Copiar apenas .iso/.zso [Sim/Nao] (atual: {0})" -f $script:Cfg['SomenteISO'])).Trim().ToLowerInvariant()
    if ($so -in @('sim', 'nao', '1', '0', 'true', 'false', 's', 'n', 'yes', 'no')) {
        $script:SomenteISO = ($so -in @('sim', '1', 'true', 's', 'yes'))
        $script:Cfg['SomenteISO'] = if ($script:SomenteISO) { 'Sim' } else { 'Nao' }
    }

    $mc = (Read-Host ("  Motor de copia [FileStream/Robocopy] (atual: {0}; Robocopy=experimental)" -f $script:MotorCopia)).Trim()
    if ($mc -match '(?i)^(FileStream|Robocopy)$') {
        $script:MotorCopia = if ($mc -match '(?i)^robocopy$') { 'Robocopy' } else { 'FileStream' }
        $script:Cfg['MotorCopia'] = $script:MotorCopia
    }

    $bm = (Read-Host ("  Buffer FileStream em MB [4-64] (atual: {0}; ignorado no Robocopy)" -f $script:BufferMB)).Trim()
    $nBuf = 0
    if ($bm -and [int]::TryParse($bm, [ref]$nBuf) -and $nBuf -ge 4 -and $nBuf -le 64) {
        $script:BufferMB = [int]$nBuf
        $script:Cfg['BufferMB'] = [string]$script:BufferMB
    } elseif ($bm) {
        Write-Item 'Buffer invalido (use 4 a 64) - ignorado.' 'Yellow'
    }

    Write-Host ''
    Write-Item 'SEGURANCA: Espelhar=Sim APAGA da pasta DVD/CD todo arquivo que nao estiver no mestre.' 'Yellow'
    $es = (Read-Host ("  Espelhar (Sim/Nao) - padrao seguro = Nao (atual: {0})" -f $(if ($script:EspelharAtivo) { 'Sim' } else { 'Nao' }))).Trim()
    if ($es -match '^[SsYy]') {
        $script:EspelharAtivo = $true
        Write-Item 'ATENCAO: espelhamento ativado. A gravacao pedira APAGAR antes de excluir qualquer arquivo.' 'Yellow'
    } elseif ($es -match '^[Nn]') {
        $script:EspelharAtivo = $false
        Write-Item 'Espelhamento desativado: arquivos extras do pendrive serao mantidos.' 'Green'
    }
    $script:Cfg['Espelhar'] = if ($script:EspelharAtivo) { 'Sim' } else { 'Nao' }

    # Aceleracao: exclusoes do Windows Defender (precisa Administrador; e reversivel).
    Write-Host ''
    $av = (Read-Host '  Adicionar mestre e pasta do kit as exclusoes do Windows Defender? (S/N)').Trim()
    if ($av -match '^[SsYy]') {
        if (-not (Test-Admin)) {
            Write-Item 'Precisa de Administrador. Feche e abra como Admin, ou adicione manualmente.' 'Yellow'
        } elseif (-not (Get-Command Add-MpPreference -ErrorAction SilentlyContinue)) {
            Write-Item 'Windows Defender nao encontrado (ou gerenciado por outro antivirus).' 'Yellow'
        } else {
            $caminhos = @()
            if ($Master) { $caminhos += $Master }
            if ($script:Root) { $caminhos += $script:Root }
            $caminhos = @($caminhos | Where-Object { $_ } | Select-Object -Unique)
            $jaExcl = @()
            try { $jaExcl = @((Get-MpPreference).ExclusionPath) } catch { }
            foreach ($p in $caminhos) {
                try {
                    if ($jaExcl -contains $p) { Write-Item ("ja excluido: " + $p) 'DarkGray'; continue }
                    Add-MpPreference -ExclusionPath $p -ErrorAction Stop
                    Write-Item ("excluido: " + $p) 'Green'
                } catch { Write-Item ("falha ao excluir {0}: {1}" -f $p, $_.Exception.Message) 'Yellow' }
            }
            Write-Item 'Para reverter: Settings -> Virus & threat protection -> Manage settings -> Exclusions.' 'DarkGray'
        }
    }

    Save-Config $script:Cfg
    Write-Item 'Configuracao salva em config.ini' 'Green'
}

function Invoke-Diagnostico {
    Write-Secao 'DIAGNOSTICO'

    Write-Item ("Data        : {0}" -f (Get-Date).ToString('s'))
    Write-Item ("Computador  : {0}" -f $env:COMPUTERNAME)
    Write-Item ("Windows     : {0}" -f [Environment]::OSVersion.VersionString)
    Write-Item ("PowerShell  : {0}" -f $PSVersionTable.PSVersion)
    Write-Item ("Administrador: {0}" -f (Test-Admin))
    Write-Item ("Pasta do kit: {0}" -f $script:Root)
    Write-Item ("Mestre      : {0}  (existe: {1})" -f $Master, (Test-Path -LiteralPath $Master))
    Write-Item ("Pasta destino: {0}" -f $script:PastaDestino)
    if (Test-Path -LiteralPath $script:Manifest) {
        $rows = @(Import-Csv -LiteralPath $script:Manifest)
        $grandes = @($rows | Where-Object { [int64]$_.Length -gt $script:LimiteFAT32 })
        Write-Item ("Manifesto   : {0} arquivo(s), {1} acima de 4 GB" -f $rows.Count, $grandes.Count)
    } else {
        Write-Item 'Manifesto   : nao existe'
    }
    Write-Item ("Paralelo    : {0}   Verificacao: {1}" -f $Paralelo, $Verificar)
    Write-Item ("SistemaArquivos: {0}   SepararCD: {1}   PastaCD: {2}" -f $script:SistemaArquivos, $(if ($script:SepararCD) { 'Sim' } else { 'Nao' }), $script:PastaCD)
    Write-Item ("MotorCopia  : {0}   BufferMB: {1}   Robocopy: {2}" -f $script:MotorCopia, $script:BufferMB, [bool](Get-Command robocopy.exe -ErrorAction SilentlyContinue))
    Write-Item ("Espelhar    : {0}  ({1})" -f $(if ($script:EspelharAtivo) { 'Sim' } else { 'Nao' }), $(if ($script:EspelharAtivo) { 'apaga extras do pendrive' } else { 'seguro: mantem extras' }))

    Write-Host ''
    Write-Host '  Discos USB:' -ForegroundColor Cyan
    $usb = @(Get-Disk -ErrorAction SilentlyContinue | Where-Object BusType -eq 'USB')
    if ($usb.Count -eq 0) { Write-Item 'nenhum' }
    else {
        Write-Host (($usb | Select-Object Number, FriendlyName, @{n = 'GB'; e = { [math]::Round($_.Size / 1GB, 1) } }, HealthStatus, OperationalStatus, PartitionStyle | Format-Table -AutoSize | Out-String).TrimEnd())
    }

    Write-Host '  Volumes removiveis:' -ForegroundColor Cyan
    $vols = @(Get-VolumesRemoviveis)
    if ($vols.Count -eq 0) { Write-Item 'nenhum' }
    else {
        Write-Host (($vols | Select-Object Letra, FS, @{n = 'GB'; e = { [math]::Round($_.Bytes / 1GB, 1) } }, @{n = 'LivreGB'; e = { [math]::Round($_.Livre / 1GB, 1) } }, OffsetMB, Modelo | Format-Table -AutoSize | Out-String).TrimEnd())
    }

    try {
        $mp = Get-MpComputerStatus -ErrorAction SilentlyContinue
        if ($mp) { Write-Item ("Antivirus em tempo real: {0}" -f $mp.RealTimeProtectionEnabled) }
    } catch { }

    Write-Host ''
    Write-Host '  Erros de disco nas ultimas 24h:' -ForegroundColor Cyan
    try {
        $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = (Get-Date).AddHours(-24) } -ErrorAction SilentlyContinue |
            Where-Object { $_.ProviderName -match 'disk|volmgr|Ntfs|storahci|usbstor|USBSTOR' -and $_.LevelDisplayName -in @('Erro', 'Aviso', 'Error', 'Warning') } |
            Select-Object -First 10 TimeCreated, ProviderName, Id, LevelDisplayName)
        if ($ev.Count -eq 0) { Write-Item 'nenhum' 'Green' }
        else { Write-Host (($ev | Format-Table -AutoSize | Out-String).TrimEnd()) }
    } catch { Write-Item 'nao foi possivel ler o log do sistema' 'DarkGray' }
}

function Show-Ajuda {
    Write-Secao 'AJUDA - KIT DE JOGOS PS2 (OPL)'
    Write-Host @'
  PASSO 1 - PREPARAR (so uma vez por colecao)
     Na opcao 1, PERGUNTA PRIMEIRO onde e a pasta: voce digita a
     LOCALIZACAO de um DIRETORIO JA EXISTENTE no computador (mestre;
     jogos ISO/ZSO). NADA e copiado de pendrive; o kit salva Master=,
     reutiliza a pasta como esta e cria o manifesto. [Enter=atual]

  PASSO 2 - GRAVAR
     Conecte os pendrives e escolha a opcao 2.
     O kit usa exFAT (padrao; OPL 1.2+) ou FAT32 (SistemaArquivos=FAT32,
     para OPL antigo); usa a pasta DVD se ja existir ou a cria, e copia os
     jogos para ela. SepararCD=Sim coloca jogos de CD numa pasta CD na raiz.
     Aceita pendrive removivel e USB HDD/SSD (Fixed USB); MBR.
     Mostra porcentagem, velocidade e tempo que falta. Ao terminar,
     apita e oferece ejetar os pendrives OK.

  PASSO 3 - VERIFICAR (opcional)
     A opcao 3 le cada pendrive e confere o tamanho; com Verificar=Completa
     tambem compara o SHA256 com o mestre. Por padrao a gravacao nao
     verifica (mais rapida, igual a copia do Windows).

  PASTA DE DESTINO
     O padrao e DVD (o OPL procura jogos em DVD). Para mudar, use a
     opcao 8 (Configurar kit) ou edite PastaDestino= no config.ini.
     O kit cria a pasta automaticamente no pendrive.

  LIMITE DE 4 GB (IMPORTANTE)
     FAT32 nao aceita arquivo maior que 4 GB. Muitos jogos de DVD
     passam desse tamanho. Com exFAT (padrao, OPL 1.2+) nao ha limite:
     os jogos >4GB sao gravados normalmente. No modo FAT32 o kit avisa e
     ignora esses arquivos; converta para USBExtreme com OPLUtil/USBUtil
     (os arquivos ul.* devem ficar na RAIZ do pendrive).

  FORMATAR (opcao 5)
     Formata no SistemaArquivos configurado (exFAT padrao; FAT32 na opcao 8)
     com particao MBR e cria a pasta DVD.
     Precisa rodar como Administrador: use FORMATAR-COMO-ADMIN-PS2.bat.
     APAGA TUDO do pendrive. O Windows nao formata FAT32 acima de
     32 GB; nesse caso use o programa FAT32 Format (guiformat) ou exFAT.

  MOTOR DE COPIA E BENCHMARK
     - Padrao: FileStream (estavel). Experimental: Robocopy (/J por arquivo).
       Configure em config.ini (MotorCopia=, BufferMB=) ou opcao 8.
     - BufferMB (4-64, padrao 16) so afeta FileStream. Teste antes de mudar.
     - Para medir o gargalo real: opcao 4 (teste 256MB) e compare escrita/leitura.
       Se o teste ja der 2-5MB/s, o limite e pendrive/USB, nao o script.

   ARQUIVOS EXTRAS / ESPELHAMENTO (SEGURANCA)
      - Padrao: Espelhar=Nao. O kit NUNCA apaga arquivos do pendrive;
        arquivos que nao estao no mestre sao apenas ignorados e mantidos.
      - Se quiser que a pasta DVD/CD fique EXATAMENTE igual ao mestre,
        use opcao 8 ou Espelhar=Sim no config.ini. Antes de apagar, o kit
        mostra quantos arquivos/GB serao removidos e pede para digitar APAGAR.
      - Outros arquivos do pendrive (OPL, ART, VMC, CAPAS, ul.* na raiz)
        nunca sao alterados pela gravacao.

  DICAS
     - Feche o Explorer durante a gravacao.
     - Use as portas USB traseiras ou um hub com fonte.
     - Nao adicione/remova arquivos depois de gravar: o OPL gosta de
       arquivos sem fragmentacao.
     - Se um pendrive falhar, grave de novo: o que ja existe e aproveitado.
     - Nomes de jogos nao precisam de ID (SLUS/SLES), mas ajudam a
       organizar. O OPL 0.9.3+ aceita qualquer nome .iso/.zso.
'@ -ForegroundColor Gray
}

# ----------------------------------------------------------------------------
#  Menu principal
# ----------------------------------------------------------------------------

function Get-ResumoMestre {
    if (-not (Test-Path -LiteralPath $Master)) { return 'NAO CRIADO - use a opcao 1' }
    if (Test-Path -LiteralPath $script:Manifest) {
        # Le o manifesto (rapido) em vez de varrer a pasta inteira a cada menu.
        $sz = 0L
        $n = 0
        foreach ($r in (Import-Csv -LiteralPath $script:Manifest)) { $sz += [int64]$r.Length; $n++ }
        return ("{0} arquivo(s), {1} - manifesto OK" -f $n, (Format-GB $sz))
    }
    $sz = 0L
    $n = 0
    Get-ChildItem -LiteralPath $Master -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object { $sz += $_.Length; $n++ }
    return ("{0} arquivo(s), {1} - SEM manifesto (opcao 7)" -f $n, (Format-GB $sz))
}

function Show-Menu {
    while ($true) {
        try { Clear-Host } catch { }
        Write-Host ''
        Write-Host '  ==============================================================' -ForegroundColor DarkCyan
        Write-Host ("    DUPLICAR PENDRIVES DE JOGOS PS2  v{0}" -f $script:Version) -ForegroundColor Cyan
        Write-Host '  ==============================================================' -ForegroundColor DarkCyan
        Write-Host ("   Mestre   : {0}" -f $Master) -ForegroundColor Gray
        Write-Host ("              {0}" -f (Get-ResumoMestre)) -ForegroundColor DarkGray
        Write-Host ("   Destino  : {0}\ (pasta no pendrive)" -f $script:PastaDestino) -ForegroundColor Gray
        Write-Host ("   FS       : {0}   CD/DVD separados: {1}" -f $script:SistemaArquivos, $(if ($script:SepararCD) { 'Sim' } else { 'Nao' })) -ForegroundColor Gray
        Write-Host ("   Motor    : {0}   Buffer: {1}MB   Verificacao: {2}" -f $script:MotorCopia, $script:BufferMB, $Verificar) -ForegroundColor Gray
        Write-Host ("   Extras   : {0}" -f $(if ($script:EspelharAtivo) { 'apaga os que nao estao no mestre (pede APAGAR)' } else { 'mantidos (seguro)' })) -ForegroundColor $(if ($script:EspelharAtivo) { 'Yellow' } else { 'DarkGray' })
        $pend = @(Get-LetrasPendrivesRapida)
        $txtPend = if ($pend.Count -eq 0) { 'nenhum' } else { (($pend | ForEach-Object { $_ + ':' }) -join ', ') }
        Write-Host ("   Pendrives: {0}" -f $txtPend) -ForegroundColor Gray
        Write-Host ''
        Write-Host '   1 - Preparar pasta de jogos (mestre)'
        Write-Host '   2 - Gravar pendrives (jogos na pasta DVD)'
        Write-Host '   3 - Verificar pendrives'
        Write-Host '   4 - Testar pendrive (velocidade e integridade)'
        Write-Host ("   5 - Formatar pendrive {0}/MBR (precisa Admin)" -f $script:SistemaArquivos)
        Write-Host '   6 - Status das unidades'
        Write-Host '   7 - Recriar manifesto do mestre'
        Write-Host '   8 - Configurar kit (mestre, pasta destino, paralelo, verificacao)'
        Write-Host '   9 - Diagnostico'
        Write-Host '   C - Checagem PS2 (limite 4GB se FAT32, nomes, formatos)'
        Write-Host '   A - Ajuda'
        Write-Host '   0 - Sair'
        Write-Host ''
        $op = (Read-Host '   Opcao').Trim().ToUpper()
        Write-KitLog 'MENU_OPCAO' @{ Opcao = $op }

        try {
            switch ($op) {
                '1' { Invoke-Preparar }
                '2' { Invoke-Gravar }
                '3' { Invoke-Verificar }
                '4' {
                    $r = Read-Host '   Teste completo de capacidade (grava o pendrive todo, demorado)? (s/N)'
                    if ($r -match '^[SsYy]') { Invoke-Testar -Completo } else { Invoke-Testar }
                }
                '5' {
                    if (-not (Test-Admin)) {
                        Write-Item 'Para formatar, feche e abra FORMATAR-COMO-ADMIN-PS2.bat (pede permissao do Windows).' 'Yellow'
                    } else { Invoke-Formatar }
                }
                '6' { Invoke-Status }
                '7' {
                    if (-not (Test-Path -LiteralPath $Master)) { Write-Item 'Mestre nao existe ainda.' 'Yellow' }
                    else {
                        Write-Item 'Recriando manifesto (rapido)...'
                        $r = New-Manifesto -Raiz $Master
                        Write-Item ("OK: {0} arquivo(s) no manifesto." -f $r.Count) 'Green'
                    }
                }
                '8' { Invoke-Configurar }
                '9' { Invoke-Diagnostico }
                'C' { Invoke-Checagem }
                'A' { Show-Ajuda }
                '0' { return }
                default { Write-Item 'Opcao invalida.' 'Yellow' }
            }
        } catch {
            Write-Host ''
            Write-Item ("ERRO: " + $_.Exception.Message) 'Red'
            Write-KitLog 'ERRO_MENU' @{ Mensagem = $_.Exception.Message; Tipo = $_.Exception.GetType().FullName; ScriptStackTrace = $_.ScriptStackTrace }
            $script:Falhas++
        }

        Write-Host ''
        Read-Host '   Enter para voltar ao menu' | Out-Null
    }
}

# ----------------------------------------------------------------------------
#  Execucao
# ----------------------------------------------------------------------------

try {
    switch ($Modo) {
        'Status' { Invoke-Status }
        'Preparar' { Invoke-Preparar }
        'Gravar' { Invoke-Gravar }
        'Verificar' { Invoke-Verificar }
        'Testar' { Invoke-Testar }
        'Formatar' { Invoke-Formatar }
        'Diagnostico' { Invoke-Diagnostico }
        'Checagem' { Invoke-Checagem }
        'Ajuda' { Show-Ajuda }
        default { Show-Menu }
    }
} catch {
    Write-Host ''
    Write-Host ("ERRO: " + $_.Exception.Message) -ForegroundColor Red
    Write-KitLog 'ERRO' @{ Mensagem = $_.Exception.Message; Tipo = $_.Exception.GetType().FullName; ScriptStackTrace = $_.ScriptStackTrace }
    $script:Falhas++
} finally {
    Write-KitLog 'SESSAO_FIM' @{ Falhas = $script:Falhas; EventLog = $script:EventLog; Transcript = $script:TranscriptPath }
    if ($script:TranscriptStarted) {
        try { Stop-Transcript | Out-Null } catch { }
        $script:TranscriptStarted = $false
    }
}
if ($script:Falhas -gt 0) { exit 1 }
