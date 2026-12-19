#Requires -Version 5.1
<#
  DuplicarPendrive.ps1 - kit para gravar uma colecao de musica em varios pendrives.

  O que ele faz:
    1) Copia a colecao UMA vez do pendrive de origem para o SSD (pasta mestre).
    2) Grava a pasta mestre em varios pendrives ao mesmo tempo, mostrando
       porcentagem, velocidade e tempo restante.
    3) Confere arquivo por arquivo (tamanho + SHA256) e avisa quais pendrives
       estao prontos para usar.
    4) Testa pendrive (velocidade e integridade) e formata em FAT32/MBR.

  Uso normal: clique duas vezes em ABRIR-KIT.bat e use o menu.

  Uso avancado (linha de comando):
    .\DuplicarPendrive.ps1 -Modo Preparar -Origem E:\
    .\DuplicarPendrive.ps1 -Modo Gravar -Drives F,G,H,I -Paralelo 4 -Verificar Completa
    .\DuplicarPendrive.ps1 -Modo Verificar -Drives F,G
    .\DuplicarPendrive.ps1 -Modo Testar -Drives F -TesteMB 256
    .\DuplicarPendrive.ps1 -Modo Formatar -Drives F,G      (PowerShell como Administrador)
    .\DuplicarPendrive.ps1 -Modo Status
    .\DuplicarPendrive.ps1 -Modo Diagnostico
    .\DuplicarPendrive.ps1 -Modo Compatibilidade
    .\DuplicarPendrive.ps1 -Modo Organizador

  -Simular mostra o que seria feito, sem copiar/formatar.
  -Forcar  nao pede confirmacao (use com cuidado).
#>
[CmdletBinding()]
param(
    [ValidateSet('Menu','Preparar','Gravar','Verificar','Testar','Formatar','Status','Diagnostico','Compatibilidade','Organizador','Ajuda')]
    [string]$Modo = 'Menu',
    [string]$Origem = '',
    [string]$Master = '',
    [string[]]$Drives = @(),
    [int]$Paralelo = 0,
    [ValidateSet('Auto','Nenhuma','Rapida','Amostra','Completa')]
    [string]$Verificar = 'Auto',
    [int]$TesteMB = 256,
    [switch]$TesteCapacidade,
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
$script:ListaOrigem = Join-Path $script:Root 'lista_origem.csv'
$script:Falhas = 0
$script:Version = '1.1.0'
if (-not (Test-Path -LiteralPath $script:LogDir)) { New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null }

# ----------------------------------------------------------------------------
#  Texto e formatacao
# ----------------------------------------------------------------------------

function Write-Secao([string]$t) {
    Write-Host ''
    Write-Host ('=' * 72) -ForegroundColor DarkCyan
    Write-Host (" " + $t) -ForegroundColor Cyan
    Write-Host ('=' * 72) -ForegroundColor DarkCyan
}

function Write-Item([string]$t, [string]$cor = 'Gray') { Write-Host ("  " + $t) -ForegroundColor $cor }

function Format-GB([double]$bytes) {
    if ([math]::Abs($bytes) -ge 1GB) { return ('{0:N2} GB' -f ($bytes / 1GB)) }
    return ('{0:N0} MB' -f ($bytes / 1MB))
}

function Format-Tempo([double]$seg) {
    if ($seg -lt 0 -or [double]::IsNaN($seg)) { return '--' }
    if ($seg -ge 3600) { return ('{0}h{1:00}' -f [int][math]::Floor($seg / 3600), [int](($seg % 3600) / 60)) }
    return ('{0}m{1:00}s' -f [int][math]::Floor($seg / 60), [int]($seg % 60))
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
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
    $cfg = [ordered]@{ Master = (Join-Path $script:DesktopPath 'PendriveMaster'); Verificar = 'Completa'; Paralelo = '4' }
    $chaves = @{
        'master'    = 'Master'
        'verificar' = 'Verificar'
        'paralelo'  = 'Paralelo'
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
        '# Configuracao do kit. Pode editar com o Bloco de Notas.',
        '# Master    = pasta no SSD onde fica a copia mestre',
        '# Verificar = Completa, Amostra (SHA256 em 1 de cada 10), Rapida ou Nenhuma',
        '# Paralelo  = quantos pendrives gravar ao mesmo tempo (1 a 8)'
    )
    foreach ($k in @($cfg.Keys)) { $linhas += ("{0}={1}" -f $k, $cfg[$k]) }
    Set-Content -LiteralPath $script:ConfigPath -Value $linhas -Encoding UTF8
}

$script:Cfg = Get-Config
if (-not $Master) { $Master = [string]$script:Cfg['Master'] }
if (-not $Master) { $Master = 'C:\PendriveMaster' }
if ($Master.Length -gt 3) { $Master = $Master.TrimEnd('\') }
if ($Verificar -eq 'Auto') {
    $v = [string]$script:Cfg['Verificar']
    if ($v -in @('Nenhuma','Rapida','Amostra','Completa')) { $Verificar = $v } else { $Verificar = 'Completa' }
}
if ($Paralelo -le 0) {
    $Paralelo = 0
    [void][int]::TryParse([string]$script:Cfg['Paralelo'], [ref]$Paralelo)
    if ($Paralelo -le 0) { $Paralelo = 4 }
}
if ($Paralelo -gt 8) { $Paralelo = 8 }
if (-not (Test-Path -LiteralPath $script:ConfigPath)) { Save-Config $script:Cfg }

# ----------------------------------------------------------------------------
#  Unidades e selecao
# ----------------------------------------------------------------------------

function Get-LetrasPendrivesRapida {
    # So para o cabecalho do menu: .NET e praticamente instantaneo.
    # A enumeracao detalhada (Get-VolumesRemoviveis, com WMI) continua nas
    # opcoes 2/3/4/5/6, onde os detalhes importam.
    $letras = New-Object System.Collections.Generic.List[string]
    foreach ($d in @([IO.DriveInfo]::GetDrives())) {
        if ($d.DriveType -eq 'Removable' -and $d.Name) { [void]$letras.Add(($d.Name.Substring(0, 1).ToUpper())) }
    }
    return $letras.ToArray()
}

function Get-VolumesRemoviveis {
    $lista = @()
    $vols = @(Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveType -eq 'Removable' -and $_.DriveLetter })
    foreach ($v in ($vols | Sort-Object DriveLetter)) {
        $p = Get-Partition -DriveLetter $v.DriveLetter -ErrorAction SilentlyContinue
        $d = if ($p) { Get-Disk -Number $p.DiskNumber -ErrorAction SilentlyContinue } else { $null }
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
    Write-Host '  De qual unidade vamos copiar a colecao?' -ForegroundColor Cyan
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
    if ($v.DriveType -ne 'Removable') { throw "$l`: nao e removivel (nao parece pendrive)." }
    $p = Get-Partition -DriveLetter $l -ErrorAction SilentlyContinue
    if (-not $p) { throw "$l`: sem particao." }
    $d = Get-Disk -Number $p.DiskNumber -ErrorAction SilentlyContinue
    if (-not $d) { throw "$l`: disco nao encontrado." }
    # Aceita qualquer barramento (alguns pendrives/hubs relatam outro tipo)
    if ($d.IsBoot -or $d.IsSystem) { throw "$l`: disco de boot/sistema." }
    if ($d.Size -gt 256GB) { throw "$l`: grande demais para pendrive." }
    if ($l -eq $Master.Substring(0, 1).ToUpper()) { throw "$l`: e a unidade do mestre." }
    return [pscustomobject]@{
        Letra = $l; Volume = $v; Disco = $d; Capacidade = [int64]$v.Size; Livre = [int64]$v.SizeRemaining
        OffsetMB = [int][math]::Round($p.Offset / 1MB)
    }
}

# ----------------------------------------------------------------------------
#  Manifesto do mestre
# ----------------------------------------------------------------------------

function New-Manifesto {
    param([string]$Raiz, [switch]$Silencioso)
    $todos = @(Get-ChildItem -LiteralPath $Raiz -Recurse -File -Force -ErrorAction SilentlyContinue)
    $validos = @($todos | Where-Object {
        $_.Name -notin @('desktop.ini', 'thumbs.db') -and
        ($_.FullName.Substring($Raiz.Length).TrimStart('\').Split('\')[0] -notin @('System Volume Information', '$RECYCLE.BIN'))
    })
    $lista = New-Object System.Collections.Generic.List[object]
    $i = 0
    $total = $validos.Count
    foreach ($f in $validos) {
        $i++
        $rel = $f.FullName.Substring($Raiz.Length).TrimStart('\')
        $lista.Add([pscustomobject]@{ Path = $rel; Length = $f.Length; Hash = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash })
        if (-not $Silencioso -and ($i % 50 -eq 0 -or $i -eq $total)) {
            Write-Host ("`r  gerando manifesto {0,5}/{1} arquivos  " -f $i, $total) -NoNewline
        }
    }
    if (-not $Silencioso) { Write-Host '' }
    $lista | Export-Csv -LiteralPath $script:Manifest -NoTypeInformation -Encoding UTF8
    return $lista.Count
}

function Get-TamanhoMestre {
    if (-not (Test-Path -LiteralPath $script:Manifest)) { throw "Manifesto nao encontrado: $($script:Manifest)" }
    $t = 0L
    foreach ($r in (Import-Csv -LiteralPath $script:Manifest)) { $t += [int64]$r.Length }
    return $t
}

function Test-MestreConsistente {
    $rows = @(Import-Csv -LiteralPath $script:Manifest)
    $esperado = 0L
    foreach ($r in $rows) { $esperado += [int64]$r.Length }
    $real = 0L
    $count = 0
    Get-ChildItem -LiteralPath $Master -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -notin @('desktop.ini', 'thumbs.db') -and
        ($_.FullName.Substring($Master.Length).TrimStart('\').Split('\')[0] -notin @('System Volume Information', '$RECYCLE.BIN'))
    } | ForEach-Object { $real += $_.Length; $count++ }
    if ($count -ne $rows.Count -or $real -ne $esperado) {
        throw ("Mestre inconsistente com o manifesto: {0} arquivo(s)/{1} no disco vs {2} arquivo(s)/{3} no manifesto. Rode 'Preparar' ou 'Recriar manifesto'." -f $count, (Format-GB $real), $rows.Count, (Format-GB $esperado))
    }
}

function Get-Faltante([string]$Letra) {
    $raiz = $Letra + ':\'
    $rows = @(Import-Csv -LiteralPath $script:Manifest)
    $mapa = @{}
    foreach ($f in @(Get-ChildItem -LiteralPath $raiz -Recurse -File -Force -ErrorAction SilentlyContinue)) {
        $mapa[$f.FullName.Substring($raiz.Length)] = [int64]$f.Length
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
    return [pscustomobject]@{ Faltando = $n; Bytes = $b }
}

# ----------------------------------------------------------------------------
#  Motor de copia (roda em segundo plano, um por pendrive)
# ----------------------------------------------------------------------------

$script:CopyEngine = {
    param($ListaPath, $SourceRoot, $DestRoot, $ProgPath, $LogPath, $OutPath, $Mirror)
    $ErrorActionPreference = 'Continue'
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

    if ($Mirror) {
        $esperados = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($r in $rows) { [void]$esperados.Add([string]$r.Path) }
        foreach ($f in @(Get-ChildItem -LiteralPath $raiz -Recurse -File -Force -ErrorAction SilentlyContinue)) {
            $rel = $f.FullName.Substring($raiz.Length)
            if ($arqExcl -contains $f.Name) { continue }
            if ($dirsExcl -contains $rel.Split('\')[0]) { continue }
            if (-not $esperados.Contains($rel)) {
                try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $apagados++ }
                catch { $erros.Add(("apagar {0}: {1}" -f $rel, $_.Exception.Message)) }
            }
        }
        foreach ($d in @(Get-ChildItem -LiteralPath $raiz -Recurse -Directory -Force -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length } -Descending)) {
            $rel = $d.FullName.Substring($raiz.Length)
            if ($dirsExcl -contains $rel.Split('\')[0]) { continue }
            try {
                if (-not (Get-ChildItem -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $d.FullName -Force -ErrorAction Stop }
            } catch { }
        }
    }

    $buf = New-Object byte[] (1MB)
    Set-Content -LiteralPath $ProgPath -Value ("0|$total|0|$total") -Encoding ASCII
    $i = 0
    foreach ($r in $rows) {
        $i++
        $len = [int64]$r.Length
        $dst = Join-Path $raiz ([string]$r.Path)
        $ok = $false
        if (Test-Path -LiteralPath $dst) {
            $fi = Get-Item -LiteralPath $dst -Force -ErrorAction SilentlyContinue
            if ($fi -and $fi.Length -eq $len) { $ok = $true }
        }
        if ($ok) {
            $pulados++
            $feito += $len
        } else {
            $src = Join-Path $SourceRoot ([string]$r.Path)
            try {
                $pai = Split-Path -Parent $dst
                if (-not (Test-Path -LiteralPath $pai)) { New-Item -ItemType Directory -Path $pai -Force | Out-Null }
                $fsIn = [IO.File]::Open($src, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
                try {
                    $fsOut = [IO.File]::Open($dst, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
                    try { while (($n = $fsIn.Read($buf, 0, $buf.Length)) -gt 0) { $fsOut.Write($buf, 0, $n) } }
                    finally { $fsOut.Dispose() }
                } finally { $fsIn.Dispose() }
                try { [IO.File]::SetLastWriteTimeUtc($dst, [IO.File]::GetLastWriteTimeUtc($src)) } catch { }
                $copiados++
                $feito += $len
            } catch {
                $erros.Add(("{0}: {1}" -f $r.Path, $_.Exception.Message))
            }
        }
        if (($i % 20) -eq 0) { Set-Content -LiteralPath $ProgPath -Value ("$feito|$total|$feito|$total") -Encoding ASCII }
        if ($erros.Count -ge 1000) { break }
    }
    Set-Content -LiteralPath $ProgPath -Value ("$feito|$total|$feito|$total") -Encoding ASCII

    $res = [pscustomobject]@{
        Destino = $raiz; Total = $rows.Count; Copiados = $copiados; Pulados = $pulados
        Apagados = $apagados; Erros = $erros.Count; Itens = @($erros | Select-Object -First 100); Fim = (Get-Date).ToString('s')
    }
    try { $res | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $OutPath -Encoding UTF8 } catch { }

    $linhas = New-Object System.Collections.Generic.List[string]
    $linhas.Add(("Destino {0}: {1} copiados, {2} ja existentes, {3} apagados, {4} erro(s)" -f $raiz, $copiados, $pulados, $apagados, $erros.Count))
    foreach ($e in $erros) { $linhas.Add("  ERRO $e") }
    try { Set-Content -LiteralPath $LogPath -Value $linhas -Encoding UTF8 } catch { }
    $res
}

$script:VerifBlock = {
    param($ManifestPath, $Letra, $Tipo, $OutPath, $ProgPath)
    $ErrorActionPreference = 'Continue'
    $rows = @(Import-Csv -LiteralPath $ManifestPath)
    $raiz = $Letra + ':\'
    $falhas = New-Object System.Collections.Generic.List[object]
    $totBytes = 0L
    foreach ($r in $rows) { $totBytes += [int64]$r.Length }
    $bytes = 0L
    $i = 0
    foreach ($r in $rows) {
        $i++
        $caminho = Join-Path -Path $raiz -ChildPath $r.Path
        $motivo = $null
        if (-not (Test-Path -LiteralPath $caminho)) {
            $motivo = 'faltando'
        } else {
            $fi = Get-Item -LiteralPath $caminho -Force -ErrorAction SilentlyContinue
            if (-not $fi) { $motivo = 'inacessivel' }
            elseif ($fi.Length -ne [int64]$r.Length) { $motivo = ("tamanho {0} != {1}" -f $fi.Length, $r.Length) }
            elseif ($Tipo -eq 'Completa' -or ($Tipo -eq 'Amostra' -and ($i % 10) -eq 0)) {
                if ((Get-FileHash -LiteralPath $caminho -Algorithm SHA256).Hash -ne $r.Hash) { $motivo = 'conteudo (hash)' }
            }
        }
        if ($motivo) { $falhas.Add([pscustomobject]@{ Path = $r.Path; Motivo = $motivo }) }
        else { $bytes += [int64]$r.Length }
        if ($i % 10 -eq 0) { Set-Content -LiteralPath $ProgPath -Value ("{0}|{1}|{2}|{3}" -f $i, $rows.Count, $bytes, $totBytes) -Encoding ASCII }
    }
    Set-Content -LiteralPath $ProgPath -Value ("{0}|{1}|{2}|{3}" -f $rows.Count, $rows.Count, $totBytes, $totBytes) -Encoding ASCII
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
        Letra = $Letra; Fase = 'Na fila'; Job = $null; Log = $null; Out = $null; Prog = $null
        Livre0 = 0L; Inicio = $null; Resultado = ''; Falhas = $null
        Vel = 0.0; VelBytes = $null; VelTempo = $null
    }
}

function Read-Progresso($s) {
    if (-not $s.Prog) { return $null }
    if (-not (Test-Path -LiteralPath $s.Prog)) { return $null }
    $p = (Get-Content -LiteralPath $s.Prog -ErrorAction SilentlyContinue) -split '\|'
    if ($p.Count -lt 4) { return $null }
    return [pscustomobject]@{
        Feito = [int64]$p[0]; Total = [int64]$p[1]; Bytes = [int64]$p[2]; TotalBytes = [int64]$p[3]
    }
}

function Show-Painel($estado, [string]$titulo) {
    $linhas = @()
    $somaPct = 0
    foreach ($s in ($estado | Sort-Object Letra)) {
        $pct = 0
        $vel = 0.0
        $falta = '--'
        if ($s.Fase -in @('Copiando', 'Verificando')) {
            $pr = Read-Progresso $s
            if ($pr -and $pr.Total -gt 0) {
                $pct = [math]::Round(($pr.Feito / $pr.Total) * 100, 0)
                $agora = Get-Date
                if ($null -ne $s.VelBytes) {
                    $dt = ($agora - $s.VelTempo).TotalSeconds
                    if ($dt -ge 3) {
                        $vel = (($pr.Bytes - $s.VelBytes) / 1MB) / $dt
                        if ($vel -lt 0) { $vel = 0 }
                        $s.VelBytes = $pr.Bytes
                        $s.VelTempo = $agora
                        $s.Vel = $vel
                    } else { $vel = $s.Vel }
                } else {
                    $s.VelBytes = $pr.Bytes
                    $s.VelTempo = $agora
                }
                if ($vel -gt 0.1 -and $pr.TotalBytes -gt $pr.Bytes) { $falta = Format-Tempo ((($pr.TotalBytes - $pr.Bytes) / 1MB) / $vel) }
            }
            if ($pct -lt 0) { $pct = 0 }
        } elseif ($s.Fase -eq 'OK' -or $s.Fase -eq 'FALHOU') { $pct = 100 }
        $somaPct += $pct

        $t = if ($s.Inicio) { (Get-Date) - $s.Inicio } else { [timespan]::Zero }
        $linhas += [pscustomobject]@{
            Pendrive = "$($s.Letra):"
            Fase     = $s.Fase
            '%'      = $pct
            'MB/s'   = [math]::Round($vel, 1)
            Tempo    = ('{0:hh\:mm\:ss}' -f $t)
            Falta    = $falta
            Obs      = $s.Resultado
        }
    }

    $pctGeral = if ($estado.Count -gt 0) { [int][math]::Round($somaPct / $estado.Count) } else { 0 }
    $tituloJanela = ("[{0}%] {1}" -f $pctGeral, $titulo)
    try { Clear-Host } catch { }
    try { $host.UI.RawUI.WindowTitle = $tituloJanela } catch { }
    Write-Host ''
    Write-Host ("  " + $titulo) -ForegroundColor Cyan
    Write-Host ("  Progresso geral: {0}%   Mestre: {1}   {2}   Verificacao: {3}" -f $pctGeral, $Master, (Format-GB (Get-TamanhoMestre)), $Verificar) -ForegroundColor DarkGray
    Write-Host ''
    Write-Host (($linhas | Format-Table -AutoSize | Out-String).TrimEnd())
    Write-Host '  OK = pode retirar com seguranca (opcao de ejetar ao final)' -ForegroundColor DarkGray
}

# ----------------------------------------------------------------------------
#  Controle de copia / verificacao por pendrive
# ----------------------------------------------------------------------------

function Start-Copia($s) {
    $s.Log = Join-Path $script:LogDir ("gravar_{0}_{1:yyyyMMdd_HHmmss}.log" -f $s.Letra, (Get-Date))
    $s.Out = Join-Path $script:LogDir ("copiar_{0}.json" -f $s.Letra)
    $s.Prog = Join-Path $script:LogDir ("copiar_{0}.progress" -f $s.Letra)
    Remove-Item -LiteralPath $s.Out, $s.Prog -Force -ErrorAction SilentlyContinue
    $s.Livre0 = (Get-Volume -DriveLetter $s.Letra).SizeRemaining
    $s.Inicio = Get-Date
    $s.Fase = 'Copiando'
    if ($Simular) {
        Write-Item ("[simulado] copiar {0} -> {1}:" -f $Master, $s.Letra) 'Yellow'
        $s.Fase = 'OK'
        $s.Resultado = 'simulado'
        return
    }
    try {
        $s.Job = Start-Job -ScriptBlock $script:CopyEngine -ArgumentList $script:Manifest, $Master, ($s.Letra + ':\'), $s.Prog, $s.Log, $s.Out, $true
    } catch {
        $s.Fase = 'FALHOU'
        $s.Resultado = $_.Exception.Message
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
        if ($s.Falhas -eq 0) {
            $s.Resultado = ("{0} copiados" -f $r.Copiados)
            if ($Verificar -eq 'Nenhuma') { $s.Fase = 'OK' } else { Start-Verificacao $s }
        } else {
            $s.Fase = 'FALHOU'
            $s.Resultado = ("{0} erro(s) ao copiar" -f $r.Erros)
        }
    } else {
        $s.Fase = 'FALHOU'
        $s.Resultado = 'falha na copia'
        if ($job.ChildJobs.Count -gt 0 -and $job.ChildJobs[0].Error.Count -gt 0) {
            $s.Resultado = 'falha na copia: ' + $job.ChildJobs[0].Error[0].ToString()
        }
    }
    Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
}

function Start-Verificacao($s) {
    $s.Out = Join-Path $script:LogDir ("verificar_{0}.json" -f $s.Letra)
    $s.Prog = Join-Path $script:LogDir ("verificar_{0}.progress" -f $s.Letra)
    Remove-Item -LiteralPath $s.Out, $s.Prog -Force -ErrorAction SilentlyContinue
    $s.Fase = 'Verificando'
    $s.VelBytes = $null
    $s.VelTempo = $null
    $s.Vel = 0.0
    if (-not $s.Inicio) { $s.Inicio = Get-Date }
    $s.Job = Start-Job -ScriptBlock $script:VerifBlock -ArgumentList $script:Manifest, $s.Letra, $Verificar, $s.Out, $s.Prog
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
    }
    Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
}

# ----------------------------------------------------------------------------
#  FASE 1 - Preparar mestre
# ----------------------------------------------------------------------------
#  Detecta origem automaticamente (pendrive mais cheio)
# ----------------------------------------------------------------------------

function Detectar-OrigemCheia {
    $vols = @(Get-TodasVolumes | Where-Object { $_.Tipo -eq 'Removible' -or $_.Tipo -eq 'Removable' })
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

# ----------------------------------------------------------------------------

function Invoke-Preparar {
    Write-Secao 'PREPARAR MESTRE - copia a colecao para o SSD (uma vez)'

    Write-Host ''
    Write-Host '  Como voce quer obter a colecao mestre?' -ForegroundColor Cyan
    Write-Host '   1 - Copiar de um pendrive/unidade de origem'
    Write-Host '   2 - Importar pasta ja existente no computador'
    $opPrep = (Read-Host '   Opcao [1]').Trim()
    if (-not $opPrep) { $opPrep = '1' }

    if ($opPrep -eq '2') {
        Write-Host ''
        $caminhoExistente = Read-Host '   Caminho da pasta mestre ja existente'
        if (-not $caminhoExistente) { throw 'Caminho nao informado.' }
        $caminhoExistente = $caminhoExistente.Trim().Trim('"')
        if (-not (Test-Path -LiteralPath $caminhoExistente)) { throw "Pasta nao encontrada: $caminhoExistente" }
        $dst = (Resolve-Path -LiteralPath $caminhoExistente).Path.TrimEnd('\')
        $src = $dst
        $srcRaiz = $src.TrimEnd('\')
        Write-Host ""
        Write-Host "  Importando pasta existente: $dst" -ForegroundColor Green
    } else {
        # Tenta detectar automaticamente o pendrive cheio (origem) se nao foi passado via linha de comando
        if (-not $Origem) {
            $origemAuto = Detectar-OrigemCheia
            if ($origemAuto) {
                Write-Host ''
                Write-Host ("  Pendrive detectado automaticamente como origem: {0}:  ({1:N1} GB usados)" -f $origemAuto.Letra, (($origemAuto.Bytes - $origemAuto.Livre) / 1GB)) -ForegroundColor Green
                Write-Host '  Pressione Enter para confirmar ou digite outra letra para mudar:' -NoNewline
                $respOrigem = (Read-Host).Trim()
                if (-not $respOrigem) {
                    $src = ($origemAuto.Letra + ':\')
                } else {
                    $src = Select-Origem $respOrigem
                }
            } else {
                Write-Host ''
                Write-Item 'Nenhum pendrive com dados detectado automaticamente.' 'Yellow'
                $src = Select-Origem $Origem
            }
        } else {
            $src = Select-Origem $Origem
        }
        $srcRaiz = $src.TrimEnd('\')
        $dst = $Master

        if ($srcRaiz -eq $dst) { throw 'Origem e destino sao a mesma pasta.' }
        if ($dst.StartsWith($srcRaiz + '\')) { throw 'A pasta mestre nao pode ficar dentro da origem.' }

        if (-not (Test-Path -LiteralPath $dst)) {
            New-Item -ItemType Directory -Path $dst -Force | Out-Null
            Write-Host ("  Pasta mestre criada automaticamente: {0}" -f $dst) -ForegroundColor Green
        }
        $dst = (Resolve-Path -LiteralPath $dst).Path.TrimEnd('\')
    }

    $importarExistente = ($opPrep -eq '2')

    if (-not $importarExistente) {
        Write-Host ''
        Write-Host '  Lendo a origem...' -NoNewline
    $arquivos = @(Get-ChildItem -LiteralPath $src -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -notin @('desktop.ini', 'thumbs.db') -and
        ($_.FullName.Substring($src.Length).Split('\')[0] -notin @('System Volume Information', '$RECYCLE.BIN'))
    })
    if ($arquivos.Count -eq 0) { throw "Nenhum arquivo encontrado em $src" }

    $lista = New-Object System.Collections.Generic.List[object]
    $total = 0L
    foreach ($f in $arquivos) {
        $rel = $f.FullName.Substring($src.Length)
        $lista.Add([pscustomobject]@{ Path = $rel; Length = $f.Length })
        $total += $f.Length
    }
    $lista | Export-Csv -LiteralPath $script:ListaOrigem -NoTypeInformation -Encoding UTF8
    Write-Host ("`r  Origem : {0}  ({1} arquivos, {2})            " -f $srcRaiz, $lista.Count, (Format-GB $total))

    $letraDst = $dst.Substring(0, 1)
    $volDst = Get-Volume -DriveLetter $letraDst -ErrorAction SilentlyContinue
    if (-not $volDst) { throw "Unidade $letraDst`: do mestre nao encontrada." }
    if ($volDst.SizeRemaining -lt ($total * 1.02)) {
        throw ("Espaco insuficiente em {0}: (livre {1}, precisa {2})." -f $dst, (Format-GB $volDst.SizeRemaining), (Format-GB $total))
    }
    Write-Host ("  Mestre : {0}  (livre {1})" -f $dst, (Format-GB $volDst.SizeRemaining))

    if ($Master -ne [string]$script:Cfg['Master']) {
        $script:Cfg['Master'] = $Master
        Save-Config $script:Cfg
    }

    if ($Simular) {
        Write-Item ("[simulado] copiar {0} -> {1} ({2} arquivos, {3})" -f $srcRaiz, $dst, $lista.Count, (Format-GB $total)) 'Yellow'
        return
    }

    $prog = Join-Path $script:LogDir 'preparar.progress'
    $log = Join-Path $script:LogDir ("preparar_{0:yyyyMMdd_HHmmss}.log" -f (Get-Date))
    $out = Join-Path $script:LogDir 'preparar.json'
    Remove-Item -LiteralPath $prog, $out -Force -ErrorAction SilentlyContinue

    $job = Start-Job -ScriptBlock $script:CopyEngine -ArgumentList $script:ListaOrigem, $src, $dst, $prog, $log, $out, $true
    $baseBytes = $null
    $baseTempo = Get-Date
    while ($job.State -in @('NotStarted', 'Running')) {
        $p = $null
        if (Test-Path -LiteralPath $prog) {
            $campos = (Get-Content -LiteralPath $prog -ErrorAction SilentlyContinue) -split '\|'
            if ($campos.Count -ge 4) { $p = [pscustomobject]@{ Bytes = [int64]$campos[2]; Total = [int64]$campos[3] } }
        }
        if ($p -and $p.Total -gt 0) {
            $agora = Get-Date
            if ($null -eq $baseBytes) { $baseBytes = $p.Bytes; $baseTempo = $agora }
            $dt = ($agora - $baseTempo).TotalSeconds
            $vel = 0.0
            if ($dt -ge 3) { $vel = (($p.Bytes - $baseBytes) / 1MB) / $dt }
            $pct = [math]::Round(($p.Bytes / $p.Total) * 100, 0)
            $falta = if ($vel -gt 0.1) { Format-Tempo ((($p.Total - $p.Bytes) / 1MB) / $vel) } else { '--' }
            Write-Host ("`r  copiando {0,3}%  {1} / {2}  {3,5:N1} MB/s  faltam {4}   " -f $pct, (Format-GB $p.Bytes), (Format-GB $p.Total), $vel, $falta) -NoNewline
            try { $host.UI.RawUI.WindowTitle = "[${pct}%] Preparando mestre" } catch { }
        }
        Start-Sleep -Milliseconds 1500
    }
    $job | Wait-Job | Out-Null
    $r = @(Receive-Job -Job $job -ErrorAction SilentlyContinue | Where-Object { $_.PSObject.Properties['Erros'] }) | Select-Object -Last 1
    Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
    Write-Host ''

    if (-not $r) { throw "Falha ao copiar para o mestre. Veja $log" }
    Write-Host ("  Copiados: {0}   Ja existentes: {1}   Removidos: {2}   Erros: {3}" -f $r.Copiados, $r.Pulados, $r.Apagados, $r.Erros)
    if ([int]$r.Erros -gt 0) {
        foreach ($e in @($r.Itens | Select-Object -First 10)) { Write-Item ("ERRO " + $e) 'Red' }
        throw "A copia do mestre teve $($r.Erros) erro(s). Veja $log e rode de novo (o que ja foi copiado e aproveitado)."
    }
    }

    else {
        Write-Host ''
        Write-Host "  Lendo pasta existente: $dst" -NoNewline
        $arquivos = @(Get-ChildItem -LiteralPath $dst -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -notin @('desktop.ini', 'thumbs.db') -and
            ($_.FullName.Substring($dst.Length).Split('\')[0] -notin @('System Volume Information', '$RECYCLE.BIN'))
        })
        if ($arquivos.Count -eq 0) { throw "Nenhum arquivo encontrado em $dst" }
        $total = 0L
        foreach ($f in $arquivos) { $total += $f.Length }
        Write-Host ("`r  {0} arquivos, {1}            " -f $arquivos.Count, (Format-GB $total)) -NoNewline
        Write-Host ''
    }

    Write-Host '  Gerando manifesto SHA256...'
    try { $host.UI.RawUI.WindowTitle = 'Preparando mestre - gerando manifesto...' } catch { }
    $n = New-Manifesto -Raiz $dst
    Write-Host ("  OK: mestre pronto. {0} arquivos, {1}. Manifesto: {2}" -f $n, (Format-GB $total), $script:Manifest) -ForegroundColor Green
    try { $host.UI.RawUI.WindowTitle = 'Mestre pronto' } catch { }
    Invoke-BeepFim $true
}

# ----------------------------------------------------------------------------
#  FASE 2 - Gravar pendrives
# ----------------------------------------------------------------------------

function Test-MestrePronto {
    if (-not (Test-Path -LiteralPath $Master)) { return $false }
    if (-not (Test-Path -LiteralPath $script:Manifest)) { return $false }
    return $true
}

function Invoke-Gravar {
    Write-Secao 'GRAVAR PENDRIVES'

    if (-not (Test-Path -LiteralPath $Master)) {
        Write-Item ("Mestre nao encontrado em {0}." -f $Master) 'Yellow'
        if (-not $Forcar -and (Read-Host '  Preparar o mestre agora? (S/N)') -match '^[SsYy]') {
            Invoke-Preparar
        } else { throw 'Mestre nao existe. Use a opcao 1 (Preparar mestre) primeiro.' }
    }
    if (-not (Test-Path -LiteralPath $script:Manifest)) {
        Write-Item 'Manifesto nao encontrado. Vou recriar a partir do mestre (leva alguns minutos).' 'Yellow'
        [void](New-Manifesto -Raiz $Master)
    }

    $tamMestre = Get-TamanhoMestre
    Test-MestreConsistente
    $qtdMestre = @(Import-Csv -LiteralPath $script:Manifest).Count
    Write-Item ("Mestre: {0}   {1} arquivos   {2}" -f $Master, $qtdMestre, (Format-GB $tamMestre))
    if (($qtdMestre) -gt 999) {
        Write-Item ("AVISO: {0} arquivos no mestre. Muitos radios de carro antigos leem no maximo ~999 itens - teste no aparelho. Use menu C para relatorio completo." -f $qtdMestre) 'Yellow'
    }

    $origemLetra = ''
    if ($Origem) { $origemLetra = $Origem.Trim().TrimEnd(':','\').ToUpper() }

    if ($Drives.Count -gt 0) { $letras = Normalizar-Letras $Drives } else { $letras = Select-Destinos $origemLetra }

    # Pre-checagem: espaco livre x quanto falta
    Write-Host ''
    $plano = @()
    foreach ($l in $letras) {
        Write-Host ("  conferindo {0}: ..." -f $l) -NoNewline
        $info = Assert-DestinoSeguro $l
        $falt = Get-Faltante $l
        $plano += [pscustomobject]@{ Info = $info; Faltando = $falt.Faltando; FaltBytes = $falt.Bytes }
        Write-Host ("`r" + (' ' * 60) + "`r") -NoNewline
    }
    Write-Host ''

    $problemas = @()
    foreach ($p in $plano) {
        $precisa = $p.FaltBytes + 128MB
        if ($p.Info.Livre -lt $precisa) {
            $problemas += ("{0}: livre {1}, precisa {2}" -f $p.Info.Letra, (Format-GB $p.Info.Livre), (Format-GB $precisa))
        }
    }

    Write-Host ''
    Write-Host ('  {0,-7} {1,10} {2,10} {3,18} {4,16}  {5}' -f 'Pendrive','Capacidade','Livre','Ja tem','Falta','Acao')
    foreach ($p in $plano) {
        $tem = $qtdMestre - $p.Faltando
        $acao = if ($p.Faltando -eq 0) { 'completo' } elseif ($tem -gt 0) { 'completar' } else { 'gravar' }
        $cor = if ($p.Faltando -eq 0) { 'Green' } else { 'Gray' }
        Write-Host ('  {0,-7} {1,10} {2,10} {3,18} {4,16}  {5}' -f ($p.Info.Letra + ':'), (Format-GB $p.Info.Capacidade), (Format-GB $p.Info.Livre), ("{0} arq. ({1})" -f $tem, (Format-GB ($tamMestre - $p.FaltBytes))), ("{0} arq. ({1})" -f $p.Faltando, (Format-GB $p.FaltBytes)), $acao) -ForegroundColor $cor
    }
    Write-Host ''

    # Pergunta sobre verificacao se nao veio da linha de comando
    if (-not $Forcar -and -not $Simular) {
        Write-Host ''
        Write-Host '  Verificacao apos a gravacao?' -ForegroundColor Cyan
        Write-Host '   1 - Completa (recomendada: confere SHA256 de cada arquivo, mais lenta)'
        Write-Host '   2 - Rapida (confere apenas o tamanho)'
        Write-Host '   3 - Nenhuma (mais rapida, menos segura)'
        Write-Host '   4 - Amostra (tamanho de tudo + SHA256 em 1 a cada 10 arquivos)'
        $opVer = (Read-Host ("   Opcao [atual: {0}]" -f $Verificar)).Trim()
        if ($opVer -eq '1') { $Verificar = 'Completa' }
        elseif ($opVer -eq '2') { $Verificar = 'Rapida' }
        elseif ($opVer -eq '3') { $Verificar = 'Nenhuma' }
        elseif ($opVer -eq '4') { $Verificar = 'Amostra' }
        elseif (-not $opVer) { } # mantem o atual
        else { Write-Item 'Opcao invalida, mantendo a configuracao atual.' 'Yellow' }
        $script:Verificar = $Verificar
    }

    if ($problemas.Count -gt 0) {
        foreach ($x in $problemas) { Write-Item ("SEM ESPACO - " + $x) 'Red' }
        throw 'Um ou mais pendrives nao tem espaco suficiente. Nada foi gravado.'
    }

    $naoVazios = @($plano | Where-Object { ($_.Info.Capacidade - $_.Info.Livre) -gt 256MB })
    if ($naoVazios.Count -gt 0 -and -not $Forcar -and -not $Simular) {
        Write-Item ("{0} pendrive(s) ja tem conteudo. O que nao existe no mestre sera APAGADO." -f $naoVazios.Count) 'Yellow'
        if ((Read-Host '  Continuar? (S/N)') -notmatch '^[SsYy]') { throw 'Cancelado.' }
    }

    $estado = @()
    foreach ($p in $plano) { $estado += New-EstadoItem $p.Info.Letra }
    $fila = New-Object System.Collections.Queue
    foreach ($p in $plano) { $fila.Enqueue($p.Info.Letra) }
    $ultimo = [datetime]::MinValue

    while ($fila.Count -gt 0 -or @($estado | Where-Object { $_.Fase -in @('Copiando', 'Verificando') }).Count -gt 0) {
        while ($fila.Count -gt 0 -and @($estado | Where-Object { $_.Fase -in @('Copiando', 'Verificando') }).Count -lt $Paralelo) {
            $l = [string]$fila.Dequeue()
            Start-Copia ($estado | Where-Object Letra -eq $l)
        }
        foreach ($s in $estado) {
            if ($s.Fase -in @('Copiando', 'Verificando')) {
                $v = Get-Volume -DriveLetter $s.Letra -ErrorAction SilentlyContinue
                if (-not $v) {
                    $s.Fase = 'FALHOU'
                    $s.Resultado = 'pendrive desconectado'
                    if ($s.Job) { Remove-Job -Job $s.Job -Force -ErrorAction SilentlyContinue }
                }
            }
        }
        foreach ($s in $estado) {
            if ($s.Fase -eq 'Copiando' -and $s.Job -and $s.Job.State -in @('Completed', 'Failed', 'Stopped')) { Complete-Copia $s }
            elseif ($s.Fase -eq 'Verificando' -and $s.Job -and $s.Job.State -in @('Completed', 'Failed', 'Stopped')) { Complete-Verificacao $s }
        }
        if (((Get-Date) - $ultimo).TotalSeconds -ge 5) {
            $copiando = @($estado | Where-Object Fase -eq 'Copiando').Count
            $verificando = @($estado | Where-Object Fase -eq 'Verificando').Count
            Show-Painel $estado ("GRAVANDO - {0} copiando, {1} verificando" -f $copiando, $verificando)
            $ultimo = Get-Date
        }
        Start-Sleep -Milliseconds 800
    }
    Show-Painel $estado 'GRAVACAO CONCLUIDA'

    $ruins = @($estado | Where-Object { $_.Fase -ne 'OK' })
    $ok = @($estado | Where-Object { $_.Fase -eq 'OK' })
    if ($ruins.Count -gt 0) {
        $script:Falhas = $ruins.Count
        Write-Host ''
        Write-Item ("ATENCAO: {0} pendrive(s) com problema." -f $ruins.Count) 'Red'
        foreach ($r in $ruins) { Write-Item ("{0}: {1}" -f $r.Letra, $r.Resultado) 'Red' }
    } else {
        Write-Host ''
        Write-Item 'Todos os pendrives gravados e verificados com sucesso.' 'Green'
    }

    $rel = Join-Path $script:LogDir ("relatorio_{0:yyyyMMdd_HHmmss}.txt" -f (Get-Date))
    $linhasRel = @("Relatorio de gravacao - " + (Get-Date).ToString('s'), "Mestre: $Master", "Arquivos: $(@(Import-Csv -LiteralPath $script:Manifest).Count)  Tamanho: $(Format-GB $tamMestre)", '')
    foreach ($s in ($estado | Sort-Object Letra)) { $linhasRel += ("{0}: {1} - {2}" -f $s.Letra, $s.Fase, $s.Resultado) }
    Set-Content -LiteralPath $rel -Value $linhasRel -Encoding UTF8
    Write-Item ("Relatorio: " + $rel) 'DarkGray'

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
    Write-Secao 'VERIFICAR PENDRIVES'

    if (-not (Test-Path -LiteralPath $script:Manifest)) { throw 'Manifesto nao encontrado. Rode Preparar primeiro.' }

    if ($Drives.Count -gt 0) { $letras = Normalizar-Letras $Drives } else { $letras = Select-Destinos '' }

    $estado = @()
    foreach ($l in $letras) {
        [void](Assert-DestinoSeguro $l)
        $estado += New-EstadoItem $l
    }

    $fila = New-Object System.Collections.Queue
    foreach ($l in $letras) { $fila.Enqueue($l) }
    $ultimo = [datetime]::MinValue

    while ($fila.Count -gt 0 -or @($estado | Where-Object Fase -eq 'Verificando').Count -gt 0) {
        while ($fila.Count -gt 0 -and @($estado | Where-Object Fase -eq 'Verificando').Count -lt $Paralelo) {
            $l = [string]$fila.Dequeue()
            Start-Verificacao ($estado | Where-Object Letra -eq $l)
        }
        foreach ($s in $estado) {
            if ($s.Fase -eq 'Verificando') {
                $v = Get-Volume -DriveLetter $s.Letra -ErrorAction SilentlyContinue
                if (-not $v) {
                    $s.Fase = 'FALHOU'
                    $s.Resultado = 'pendrive desconectado'
                    if ($s.Job) { Remove-Job -Job $s.Job -Force -ErrorAction SilentlyContinue }
                }
            }
        }
        foreach ($s in $estado) {
            if ($s.Fase -eq 'Verificando' -and $s.Job -and $s.Job.State -in @('Completed', 'Failed', 'Stopped')) { Complete-Verificacao $s }
        }
        if (((Get-Date) - $ultimo).TotalSeconds -ge 5) {
            Show-Painel $estado ("VERIFICANDO - {0} em andamento" -f @($estado | Where-Object Fase -eq 'Verificando').Count)
            $ultimo = Get-Date
        }
        Start-Sleep -Milliseconds 800
    }
    Show-Painel $estado 'VERIFICACAO CONCLUIDA'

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
    try { $host.UI.RawUI.WindowTitle = "Verificacao concluida - $(@($estado | Where-Object Fase -eq 'OK').Count) OK, $($ruins.Count) falha(s)" } catch { }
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

    foreach ($l in $letras) {
        $info = Assert-DestinoSeguro $l
        $raiz = $l + ':\'
        Write-Host ''
        Write-Host ("  === {0}: === {1} | {2} | {3}" -f $l, $info.Disco.FriendlyName, $info.Volume.FileSystem, (Format-GB $info.Capacidade)) -ForegroundColor Cyan
        $tipoPart = if ($info.OffsetMB -eq 0) { 'superfloppy (alguns radios antigos nao gostam)' } else { 'MBR normal' }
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
            $fs = [IO.File]::Open($arquivo, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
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
            $fs = [IO.File]::Open($arquivo, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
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
        if ($erroGravacao) { Write-Item ("ERRO ao gravar: " + $erroGravacao) 'Red' }
        if ($ruins -eq 0 -and -not $erroGravacao -and $gravados -eq $chunks) {
            Write-Item 'OK: gravou e leu de volta sem nenhuma diferenca.' 'Green'
        } elseif ($ruins -gt 0) {
            Write-Item ("FALHOU: {0} trecho(s) corrompido(s). Primeiro erro em ~{1}." -f $ruins, (Format-GB ($primeiroRuim * $bloco))) 'Red'
            $script:Falhas++
        } else {
            Write-Item 'ATENCAO: a gravacao parou antes do fim - pode ser capacidade falsa ou pendrive ruim.' 'Yellow'
            $script:Falhas++
        }
    }
    try { $sha.Dispose() } catch { }
}

# ----------------------------------------------------------------------------
#  Formatar
# ----------------------------------------------------------------------------

function Invoke-Formatar {
    Write-Secao 'FORMATAR PENDRIVES - FAT32 / MBR'

    if (-not (Test-Admin)) { throw 'Abra como Administrador (use FORMATAR-COMO-ADMIN.bat).' }
    if ($Drives.Count -gt 0) { $letras = Normalizar-Letras $Drives } else { $letras = Select-Destinos '' }

    foreach ($l in $letras) {
        try {
            $info = Assert-DestinoSeguro $l
            Write-Host ''
            Write-Host ("  {0}: | disco {1} | {2} | {3} | FS atual: {4}" -f $info.Letra, $info.Disco.Number, $info.Disco.FriendlyName, (Format-GB $info.Capacidade), $info.Volume.FileSystem) -ForegroundColor Cyan
            if ($Simular) { Write-Item '[simulado] Clear-Disk + Initialize-Disk MBR + FAT32' 'Yellow'; continue }
            if (-not $Forcar -and (Read-Host '  Digite APAGAR para reformatar este pendrive') -ne 'APAGAR') { Write-Item 'pulado' 'DarkGray'; continue }

            Clear-Disk -Number $info.Disco.Number -RemoveData -Confirm:$false -ErrorAction Stop
            $d2 = Get-Disk -Number $info.Disco.Number
            if ($d2.PartitionStyle -eq 'RAW') {
                Initialize-Disk -Number $info.Disco.Number -PartitionStyle MBR -Confirm:$false -ErrorAction Stop
            }
            $part = New-Partition -DiskNumber $info.Disco.Number -UseMaximumSize -DriveLetter ([char]$info.Letra) -ErrorAction Stop
            Format-Volume -Partition $part -FileSystem FAT32 -NewFileSystemLabel 'MUSIC' -Confirm:$false -ErrorAction Stop | Out-Null
            Start-Sleep -Seconds 2
            $v2 = Get-Volume -DriveLetter $info.Letra -ErrorAction SilentlyContinue
            Write-Item ("OK: {0}: formatado {1} / MBR" -f $info.Letra, $(if ($v2) { $v2.FileSystem } else { 'FAT32' })) 'Green'
        } catch {
            Write-Item ("FALHOU {0}: {1}" -f $l, $_.Exception.Message) 'Red'
            $script:Falhas++
        }
    }
}

# ----------------------------------------------------------------------------
#  Pre-checagem de compatibilidade (FAT32 / radio de carro)
# ----------------------------------------------------------------------------

function Invoke-Compatibilidade {
    Write-Secao 'PRE-CHECAGEM - COMPATIBILIDADE FAT32 / RADIO DE CARRO'

    $rows = @()
    $origemNome = ''
    if (Test-Path -LiteralPath $script:Manifest) {
        $rows = @(Import-Csv -LiteralPath $script:Manifest)
        $origemNome = 'manifesto'
    } elseif (Test-Path -LiteralPath $Master) {
        Write-Item 'Manifesto nao encontrado; lendo a pasta mestre diretamente...'
        foreach ($f in @(Get-ChildItem -LiteralPath $Master -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -notin @('desktop.ini', 'thumbs.db') -and
            ($_.FullName.Substring($Master.Length).TrimStart('\').Split('\')[0] -notin @('System Volume Information', '$RECYCLE.BIN'))
        })) {
            $rows += [pscustomobject]@{ Path = $f.FullName.Substring($Master.Length).TrimStart('\'); Length = $f.Length }
        }
        $origemNome = 'pasta mestre'
    } else {
        throw 'Nao encontrei manifesto nem pasta mestre. Rode Preparar primeiro.'
    }

    $totalArquivos = $rows.Count
    $totalBytes = 0L
    $pastas = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $porPasta = @{}
    $exts = @{}
    $invalidos = New-Object System.Collections.Generic.List[string]
    $longos = New-Object System.Collections.Generic.List[string]
    $m4aWma = New-Object System.Collections.Generic.List[string]
    $nomeRuim = [regex]'[\x00-\x1F"*:<>?|]'

    foreach ($r in $rows) {
        $rel = [string]$r.Path
        $totalBytes += [int64]$r.Length
        $ext = [IO.Path]::GetExtension($rel).ToLowerInvariant()
        if (-not $ext) { $ext = '(sem extensao)' }
        if (-not $exts.ContainsKey($ext)) { $exts[$ext] = 0 }
        $exts[$ext]++

        $pai = [IO.Path]::GetDirectoryName($rel)
        if ($pai) {
            [void]$pastas.Add($pai)
            if (-not $porPasta.ContainsKey($pai)) { $porPasta[$pai] = 0 }
            $porPasta[$pai]++
        } else {
            if (-not $porPasta.ContainsKey('(raiz)')) { $porPasta['(raiz)'] = 0 }
            $porPasta['(raiz)']++
        }

        $partes = $rel -split '[\\/]'
        foreach ($parte in $partes) {
            if (-not $parte) { continue }
            if ($nomeRuim.IsMatch($parte) -or $parte.EndsWith(' ') -or $parte.EndsWith('.')) {
                $invalidos.Add($rel)
                break
            }
        }
        if ($rel.Length -gt 240) { $longos.Add($rel) }
        if ($ext -in @('.m4a', '.wma', '.aac', '.flac', '.ogg', '.wav')) { $m4aWma.Add($rel) }
    }

    $maxPorPasta = 0
    foreach ($k in $porPasta.Keys) { if ($porPasta[$k] -gt $maxPorPasta) { $maxPorPasta = $porPasta[$k] } }

    Write-Item ("Origem: {0}   Arquivos: {1}   Pastas: {2}   Tamanho: {3}" -f $origemNome, $totalArquivos, $pastas.Count, (Format-GB $totalBytes))
    Write-Item ("Maior pasta: {0} arquivos" -f $maxPorPasta)
    Write-Host ''

    $avisos = 0
    if (($totalArquivos + $pastas.Count) -gt 999) {
        Write-Item ("AVISO: total {0} itens (arquivos+pastas). Muitos radios antigos leem no maximo ~999 itens. Teste no seu aparelho." -f ($totalArquivos + $pastas.Count)) 'Yellow'
        $avisos++
    } else {
        Write-Item 'OK: total de itens dentro do limite comum de 999.' 'Green'
    }
    if ($totalBytes -gt 15.5GB) {
        Write-Item ("AVISO: {0} pode nao caber em pendrives de 16 GB reais." -f (Format-GB $totalBytes)) 'Yellow'
        $avisos++
    }
    if ($invalidos.Count -gt 0) {
        Write-Item ("AVISO: {0} arquivo(s) com nome potencialmente problematico no FAT32/Windows." -f $invalidos.Count) 'Yellow'
        foreach ($x in ($invalidos | Select-Object -First 10)) { Write-Item ("  " + $x) 'DarkYellow' }
        $avisos++
    } else {
        Write-Item 'OK: nenhum caractere invalido FAT32 encontrado nos nomes.' 'Green'
    }
    if ($longos.Count -gt 0) {
        Write-Item ("AVISO: {0} caminho(s) muito longos (>240 caracteres)." -f $longos.Count) 'Yellow'
        foreach ($x in ($longos | Select-Object -First 10)) { Write-Item ("  " + $x) 'DarkYellow' }
        $avisos++
    } else {
        Write-Item 'OK: sem caminhos muito longos.' 'Green'
    }
    if ($m4aWma.Count -gt 0) {
        Write-Item ("AVISO: {0} arquivo(s) nao-MP3 que alguns radios antigos nao tocam (.m4a/.wma/.aac/.flac/.ogg/.wav)." -f $m4aWma.Count) 'Yellow'
        $avisos++
    } else {
        Write-Item 'OK: todos os arquivos parecem compativeis (sem m4a/wma/flac/etc.).' 'Green'
    }

    Write-Host ''
    Write-Host '  Extensoes:' -ForegroundColor Cyan
    $exts.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 12 | ForEach-Object {
        Write-Item ("{0,6}  {1}" -f $_.Value, $_.Key)
    }

    $rel = Join-Path $script:LogDir ("compatibilidade_{0:yyyyMMdd_HHmmss}.txt" -f (Get-Date))
    $linhas = @(
        "Compatibilidade - $(Get-Date -Format s)",
        "Origem: $origemNome",
        "Arquivos: $totalArquivos  Pastas: $($pastas.Count)  Tamanho: $(Format-GB $totalBytes)",
        "Avisos: $avisos",
        ''
    )
    if ($invalidos.Count -gt 0) { $linhas += 'Nomes problematicos:'; $linhas += ($invalidos | ForEach-Object { '  ' + $_ }); $linhas += '' }
    if ($longos.Count -gt 0) { $linhas += 'Caminhos longos:'; $linhas += ($longos | ForEach-Object { '  ' + $_ }); $linhas += '' }
    if ($m4aWma.Count -gt 0) { $linhas += 'Formatos potencialmente incompativeis:'; $linhas += ($m4aWma | ForEach-Object { '  ' + $_ }); $linhas += '' }
    Set-Content -LiteralPath $rel -Value $linhas -Encoding UTF8
    Write-Host ''
    Write-Item ("Relatorio salvo: {0}" -f $rel) 'DarkGray'
    if ($avisos -eq 0) { Write-Item 'Nenhum aviso de compatibilidade.' 'Green' }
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
    if (Test-Path -LiteralPath $Master) {
        $sz = 0L
        $n = 0
        Get-ChildItem -LiteralPath $Master -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object { $sz += $_.Length; $n++ }
        Write-Item ("Mestre   : {0}  ({1} arquivos, {2})" -f $Master, $n, (Format-GB $sz)) 'Gray'
    } else {
        Write-Item ("Mestre   : {0} (ainda nao criado - use a opcao 1)" -f $Master) 'Yellow'
    }
    if (Test-Path -LiteralPath $script:Manifest) {
        Write-Item ("Manifesto: {0} arquivos" -f @(Import-Csv -LiteralPath $script:Manifest).Count) 'Gray'
    } else {
        Write-Item 'Manifesto: nao existe (rode Preparar)' 'Yellow'
    }
}

# ----------------------------------------------------------------------------
#  Configurar / diagnostico / ajuda
# ----------------------------------------------------------------------------

function Invoke-Configurar {
    Write-Secao 'CONFIGURAR KIT'
    Write-Item ("Pasta do mestre: {0}" -f $Master)
    $r = Read-Host '  Nova pasta do mestre (Enter para manter)'
    if ($r) {
        $r = $r.Trim().Trim('"')
        if ($r.Length -lt 3) { Write-Item 'Caminho muito curto - ignorado.' 'Yellow' }
        elseif (-not (Get-Volume -DriveLetter $r.Substring(0, 1) -ErrorAction SilentlyContinue)) { Write-Item 'Unidade nao existe - ignorado.' 'Yellow' }
        else {
            $script:Master = $r.TrimEnd('\')
            $script:Cfg['Master'] = $script:Master
        }
    }

    $v = Read-Host ("  Verificacao [Completa/Rapida/Nenhuma] (atual: {0})" -f $script:Cfg['Verificar'])
    if ($v -in @('Completa', 'Rapida', 'Nenhuma')) { $script:Cfg['Verificar'] = $v; $script:Verificar = $v }

    $p = Read-Host ("  Pendrives em paralelo (1 a 8, atual: {0})" -f $script:Cfg['Paralelo'])
    $n = 0
    if ([int]::TryParse($p, [ref]$n) -and $n -ge 1 -and $n -le 8) { $script:Cfg['Paralelo'] = [string]$n; $script:Paralelo = $n }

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
    if (Test-Path -LiteralPath $script:Manifest) {
        Write-Item ("Manifesto   : {0} arquivos" -f @(Import-Csv -LiteralPath $script:Manifest).Count)
    } else {
        Write-Item 'Manifesto   : nao existe'
    }
    Write-Item ("Paralelo    : {0}   Verificacao: {1}" -f $Paralelo, $Verificar)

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
    Write-Secao 'AJUDA - COMO USAR O KIT'
    Write-Host @'
  PASSO 1 - PREPARAR (so uma vez por computador)
     Conecte o pendrive com a colecao original e escolha a opcao 1.
     O kit copia tudo para o SSD (pasta mestre) e cria o manifesto.
     Depois disso o pendrive original pode ser desconectado.

  PASSO 2 - GRAVAR
     Conecte os pendrives vazios (4 a 6 por vez) e escolha a opcao 2.
     O kit mostra porcentagem, velocidade e tempo que falta (tambem no
     titulo da janela). Ao terminar, ele apita e oferece ejetar os OK.

  PASSO 3 - VERIFICAR (opcional, mas recomendado)
     A opcao 3 le cada pendrive e compara o conteudo com o mestre.
     Use se quiser conferir pendrives gravados antes, ou se desconfiar
     de algum pendrive.

  COMPATIBILIDADE (opcao C)
     Verifica limite de ~999 itens de radios antigos, nomes invalidos
     no FAT32, caminhos longos e formatos nao-MP3. Gera relatorio.

  TESTAR PENDRIVE (opcao 4)
     Grava e le de volta um arquivo de teste, medindo a velocidade real.
     A opcao de teste completo grava o pendrive inteiro para descobrir
     capacidade falsa (demora bastante).

  FORMATAR (opcao 5)
     Formata em FAT32 com particao MBR, que e o mais compativel com
     radios de carro. Precisa rodar como Administrador: use
     FORMATAR-COMO-ADMIN.bat. APAGA TUDO do pendrive.

  DICAS
     - Se um pendrive falhar, grave de novo: o que ja existe e aproveitado.
     - Nao abra as pastas no Explorer durante a gravacao.
     - Use as portas USB traseiras ou um hub com fonte.
     - Para retirar: use "Remover hardware com seguranca" ou a opcao de ejetar ao final.
     - O relatorio de cada rodada fica na pasta logs.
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
        return ("{0} arquivos, {1} - manifesto OK" -f $n, (Format-GB $sz))
    }
    $sz = 0L
    $n = 0
    Get-ChildItem -LiteralPath $Master -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object { $sz += $_.Length; $n++ }
    return ("{0} arquivos, {1} - SEM manifesto (opcao 7)" -f $n, (Format-GB $sz))
}

function Invoke-Organizador {
    $hud = Join-Path $script:Root 'organizador-musicas\HUD_Musicas.bat'
    if (-not (Test-Path -LiteralPath $hud)) {
        Write-Item ("Nao encontrei o organizador em: {0}" -f $hud) 'Yellow'
        Write-Item 'A pasta organizador-musicas faz parte do kit; confira se ela nao foi apagada.' 'Yellow'
        return
    }
    Write-Item 'Abrindo o organizador de musicas (feche o HUD para voltar ao kit)...'
    $arg = '/c "{0}"' -f $hud
    Start-Process -FilePath $env:ComSpec -ArgumentList $arg -Wait -NoNewWindow
    Write-Item 'Organizador encerrado.' 'Gray'
}

function Show-Menu {
    while ($true) {
        try { Clear-Host } catch { }
        Write-Host ''
        Write-Host '  ==============================================================' -ForegroundColor DarkCyan
        Write-Host ("    DUPLICAR PENDRIVES DE MUSICA  v{0}" -f $script:Version) -ForegroundColor Cyan
        Write-Host '  ==============================================================' -ForegroundColor DarkCyan
        Write-Host ("   Mestre   : {0}" -f $Master) -ForegroundColor Gray
        Write-Host ("              {0}" -f (Get-ResumoMestre)) -ForegroundColor DarkGray
        $pend = @(Get-LetrasPendrivesRapida)
        $txtPend = if ($pend.Count -eq 0) { 'nenhum' } else { (($pend | ForEach-Object { $_ + ':' }) -join ', ') }
        Write-Host ("   Pendrives: {0}" -f $txtPend) -ForegroundColor Gray
        Write-Host ''
        Write-Host '   1 - Preparar mestre (copia a origem para o SSD, uma vez)'
        Write-Host '   2 - Gravar pendrives'
        Write-Host '   3 - Verificar pendrives'
        Write-Host '   4 - Testar pendrive (velocidade e integridade)'
        Write-Host '   5 - Formatar pendrive FAT32/MBR (precisa Admin)'
        Write-Host '   6 - Status das unidades'
        Write-Host '   7 - Recriar manifesto do mestre'
        Write-Host '   8 - Configurar kit (pasta do mestre, paralelo, verificacao)'
        Write-Host '   9 - Diagnostico'
        Write-Host '   C - Compatibilidade FAT32/radio (pre-checagem)'
        Write-Host '   O - Organizador de musicas (limpar nomes, duplicatas, Title Case)'
        Write-Host '   A - Ajuda'
        Write-Host '   0 - Sair'
        Write-Host ''
        $op = (Read-Host '   Opcao').Trim().ToUpper()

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
                        Write-Item 'Para formatar, feche e abra FORMATAR-COMO-ADMIN.bat (pede permissao do Windows).' 'Yellow'
                    } else { Invoke-Formatar }
                }
                '6' { Invoke-Status }
                '7' {
                    if (-not (Test-Path -LiteralPath $Master)) { Write-Item 'Mestre nao existe ainda.' 'Yellow' }
                    else {
                        Write-Item 'Recriando manifesto (pode levar alguns minutos)...'
                        $n = New-Manifesto -Raiz $Master
                        Write-Item ("OK: {0} arquivos no manifesto." -f $n) 'Green'
                    }
                }
                '8' { Invoke-Configurar }
                '9' { Invoke-Diagnostico }
                'C' { Invoke-Compatibilidade }
                'O' { Invoke-Organizador }
                'A' { Show-Ajuda }
                '0' { return }
                default { Write-Item 'Opcao invalida.' 'Yellow' }
            }
        } catch {
            Write-Host ''
            Write-Item ("ERRO: " + $_.Exception.Message) 'Red'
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
        'Compatibilidade' { Invoke-Compatibilidade }
        'Organizador' { Invoke-Organizador }
        'Ajuda' { Show-Ajuda }
        default { Show-Menu }
    }
} catch {
    Write-Host ''
    Write-Host ("ERRO: " + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
if ($script:Falhas -gt 0) { exit 1 }





