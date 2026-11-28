#Requires -Version 5.1
#Requires -RunAsAdministrator
<#
  SMOKE-TEST-PS2.ps1 - teste SEGURO de ponta a ponta do kit PS2 num pendrive/USB-HDD DESCARTAVEL.

  NAO roda sozinho. Exige Administrador. Exige -Drive explicito. Exige -Master (pasta JA existente).
  Protege: unidade do sistema, disco de boot/sistema, disco nao-USB, unidade do mestre.
  Pede confirmacao 'PENDRIVE-DESCARTAVEL'. Use -Simular para ensaio sem gravar/formatar.

  Exemplo (Admin):
    .\PS2\SMOKE-TEST-PS2.ps1 -Drive X -Master 'D:\JogosPS2' -Simular
    .\PS2\SMOKE-TEST-PS2.ps1 -Drive X -Master 'D:\JogosPS2' -Formatar
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)][ValidatePattern('^[A-Za-z]$')][string]$Drive,
    [Parameter(Mandatory = $true)][string]$Master,
    [switch]$Formatar,
    [switch]$Simular,
    [string]$Kit = $PSScriptRoot
)

$ErrorActionPreference = 'Stop'

function Write-Step([string]$t) { Write-Host ''; Write-Host ('== ' + $t) -ForegroundColor Cyan }

$l = $Drive.Trim().TrimEnd(':', '\').ToUpper()

# ---- Seguranca ----
if ($l -eq $env:SystemDrive.Substring(0, 1).ToUpper()) { throw "$l`: e a unidade do sistema." }
$v = Get-Volume -DriveLetter $l -ErrorAction SilentlyContinue
if (-not $v) { throw "Unidade $l`: nao encontrada." }
$p = Get-Partition -DriveLetter $l -ErrorAction SilentlyContinue
if (-not $p) { throw "$l`: sem particao." }
$d = Get-Disk -Number $p.DiskNumber -ErrorAction SilentlyContinue
if (-not $d) { throw "$l`: disco nao encontrado." }
if ($d.IsBoot -or $d.IsSystem) { throw "$l`: disco de boot/sistema." }
if ($v.DriveType -eq 'Fixed' -and [string]$d.BusType -ne 'USB') { throw "$l`: unidade fixa nao e USB." }
if ($v.DriveType -notin @('Removable', 'Fixed')) { throw "$l`: nao e pendrive/USB removivel." }

$masterFull = (Resolve-Path -LiteralPath $Master).Path.TrimEnd('\')
if (-not (Test-Path -LiteralPath $masterFull -PathType Container)) { throw "Mestre nao encontrado: $Master" }
if ($masterFull.Substring(0, 1).ToUpper() -eq $l) { throw "$l`: nao use o pendrive de destino como mestre." }

$kitScript = Join-Path $Kit 'DuplicarPendrivePS2.ps1'
if (-not (Test-Path -LiteralPath $kitScript)) { throw "Kit nao encontrado: $kitScript" }

Write-Step 'ALVO'
Write-Host ("  Pendrive: {0}: | {1} | FS={2} | {3} GB | tipo={4} | bus={5}" -f $l, $d.FriendlyName, $v.FileSystem, [math]::Round($v.Size / 1GB, 1), $v.DriveType, $d.BusType)
Write-Host ("  Mestre  : {0}" -f $masterFull)
Write-Host ("  Formatar: {0}   Simular: {1}" -f $Formatar, $Simular)
Write-Host '  ATENCAO: pendrive/USB-HDD DESCARTAVEL. Formatar APAGA TUDO.' -ForegroundColor Yellow

if (-not $Simular) {
    $resp = Read-Host '  Digite PENDRIVE-DESCARTAVEL para confirmar (qualquer outra coisa cancela)'
    if ($resp -ne 'PENDRIVE-DESCARTAVEL') { Write-Host 'Cancelado. Nada foi feito.'; return }
}

$sim = @(); if ($Simular) { $sim = @('-Simular') }

try {
    # 1) Preparar: pasta mestre JA existente + localizacao (nada copiado por padrao); gera manifesto.
    Write-Step '1) PREPARAR (mestre ja existente)'
    if ($PSCmdlet.ShouldProcess($masterFull, 'Preparar + manifesto')) {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $kitScript -Modo Preparar -Master $masterFull -Forcar @sim
    }

    # 2) Formatar FAT32/MBR (opcional). Padrao FAT32; exFAT so se configurado no kit + OPL 1.2+. APAGA TUDO.
    if ($Formatar) {
        Write-Step '2) FORMATAR FAT32/MBR (APAGA TUDO)'
        if ($PSCmdlet.ShouldProcess("$l`:", 'Formatar')) {
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $kitScript -Modo Formatar -Drives $l -Forcar @sim
        }
    }

    # 3) Ensaio (nao grava).
    Write-Step '3) SIMULAR GRAVACAO (dry-run)'
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $kitScript -Modo Gravar -Drives $l -Master $masterFull -Forcar -Simular

    if (-not $Simular) {
        # 4) Gravar + verificar.
        Write-Step '4) GRAVAR + VERIFICAR'
        if ($PSCmdlet.ShouldProcess("$l`:", 'Gravar + verificar')) {
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $kitScript -Modo Gravar -Drives $l -Master $masterFull -Forcar -Verificar Completa
        }

        Write-Step '5) VERIFICAR (SHA256)'
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $kitScript -Modo Verificar -Drives $l -Master $masterFull
    }

    Write-Step 'SMOKE TEST CONCLUIDO'
    Write-Host '  Confira os logs em PS2\logs\ e, por fim, TESTE NO OPL NO PS2.' -ForegroundColor Green
} catch {
    Write-Host ('ERRO: ' + $_.Exception.Message) -ForegroundColor Red
    throw
}
