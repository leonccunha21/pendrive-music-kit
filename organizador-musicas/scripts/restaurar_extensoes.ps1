# ============================================================================
# REPARO - Restaurar extensão .mp3 de arquivos que perderam a extensão
# - Procura arquivos SEM extensão na pasta de trabalho
# - Confirma que é MP3 de verdade pelo cabeçalho (ID3 ou frame MPEG),
#   nunca pelo nome - arquivo que nao for MP3 e' ignorado
# - Renomeia adicionando ".mp3" (com "(1)", "(2)"... se houver conflito)
# - Uso: powershell -File restaurar_extensoes.ps1 -Preview  (so mostra)
# ============================================================================
param(
    [switch]$Preview
)

$raiz = if ($env:MUSICA_RAIZ) { $env:MUSICA_RAIZ } else { "D:\Musicas" }

if (-not (Test-Path -LiteralPath $raiz)) {
    Write-Host ("Pasta nao encontrada: " + $raiz) -ForegroundColor Red
    return
}

function Test-Mp3Header {
    param([string]$caminho)
    $fs = $null
    try {
        $fs = [System.IO.File]::OpenRead($caminho)
        $buf = New-Object byte[] 3
        if ($fs.Read($buf, 0, 3) -lt 3) { return $false }
        # ID3v2: "ID3"
        if ($buf[0] -eq 0x49 -and $buf[1] -eq 0x44 -and $buf[2] -eq 0x33) { return $true }
        # Frame MPEG: 0xFF seguido de byte com 3 bits altos setados (sincronia)
        if ($buf[0] -eq 0xFF -and ($buf[1] -band 0xE0) -eq 0xE0) { return $true }
        return $false
    } catch {
        return $false
    } finally {
        if ($fs) { $fs.Dispose() }
    }
}

$arquivos = Get-ChildItem -Path $raiz -Recurse -File | Where-Object {
    $_.Extension -eq "" -and $_.DirectoryName -notlike "*\Scripts"
} | Sort-Object FullName

$renomeados = 0
$ignorados = 0
$falharam = 0

foreach ($arquivo in $arquivos) {
    if (-not (Test-Mp3Header $arquivo.FullName)) {
        $ignorados++
        continue
    }

    $novo = $arquivo.Name + ".mp3"
    $caminhoFinal = Join-Path $arquivo.DirectoryName $novo
    $suffix = 1
    while (Test-Path -LiteralPath $caminhoFinal) {
        $caminhoFinal = Join-Path $arquivo.DirectoryName ($arquivo.Name + " (" + $suffix + ").mp3")
        $suffix++
    }

    if ($Preview) {
        Write-Host ("SIMULACAO: " + $arquivo.Name + " -> " + (Split-Path $caminhoFinal -Leaf)) -ForegroundColor Yellow
        $renomeados++
        continue
    }

    try {
        Rename-Item -Path $arquivo.FullName -NewName (Split-Path $caminhoFinal -Leaf) -ErrorAction Stop
        $renomeados++
        Write-Host ("OK: " + $arquivo.Name + " -> " + (Split-Path $caminhoFinal -Leaf)) -ForegroundColor Green
    } catch {
        $falharam++
        Write-Host ("FALHOU: " + $arquivo.Name) -ForegroundColor Red
    }
}

Write-Host ""
if ($Preview) {
    Write-Host ("Modo preview: " + $renomeados + " arquivo(s) seriam reparados.") -ForegroundColor Yellow
} else {
    Write-Host ("Total reparados: " + $renomeados) -ForegroundColor Cyan
}
Write-Host ("Sem extensao mas nao sao MP3 (ignorados): " + $ignorados) -ForegroundColor Gray
Write-Host ("Falharam: " + $falharam) -ForegroundColor Red
Write-Host "Reparo de extensoes concluido." -ForegroundColor Green
