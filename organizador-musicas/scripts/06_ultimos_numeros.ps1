# ============================================================================
# SCRIPT 06 - Últimos números restantes
# - Trata os 2 casos específicos: "19-..." e "048 - ..."
# - Ignora pasta Scripts
# ============================================================================
$raiz = if ($env:MUSICA_RAIZ) { $env:MUSICA_RAIZ } else { "D:\Musicas" }

$extensoesValidas = @('.mp3', '.wma', '.m4a', '.wav', '.flac', '.ogg', '.aac')
$arquivos = Get-ChildItem -Path $raiz -Recurse -File | Where-Object { $extensoesValidas -contains $_.Extension.ToLower() -and $_.DirectoryName -notlike "*\Scripts" } | Where-Object { $_.Name -match '^\s*(\d+)\s*[-]\s*' } | Sort-Object FullName

$renomeados = 0
$falharam = 0

foreach ($arquivo in $arquivos) {
    $nomeAntigo = $arquivo.Name
    $diretorio = $arquivo.DirectoryName
    $ext = $arquivo.Extension
    $novoBase = [System.IO.Path]::GetFileNameWithoutExtension($nomeAntigo)

    # Remove número + hífen no início (só no nome, sem a extensão)
    $novoBase = $novoBase -replace '^\s*\d+\s*[-]\s*', ''

    # Remove tudo depois do primeiro hífen (fica só o nome da música)
    if ($novoBase -match '-') {
        $novoBase = ($novoBase -split '-', 2)[0]
    }

    $novoBase = $novoBase -replace '^[\s\-._]+|[\s\-._]+$', ''
    $novoBase = $novoBase -replace '\s+', ' '
    $novoBase = $novoBase.Trim()

    $novo = $novoBase + $ext

    if ($novo -eq $nomeAntigo -or $novoBase.Length -eq 0) { continue }

    $caminhoFinal = Join-Path $diretorio $novo
    $suffix = 1

    while (Test-Path -LiteralPath $caminhoFinal) {
        $semExt = [System.IO.Path]::GetFileNameWithoutExtension($novo)
        $ext = [System.IO.Path]::GetExtension($novo)
        $caminhoFinal = Join-Path $diretorio ($semExt + " (" + $suffix + ")" + $ext)
        $suffix++
    }

    try {
        Rename-Item -Path $arquivo.FullName -NewName (Split-Path $caminhoFinal -Leaf) -ErrorAction Stop
        $renomeados++
        Write-Host ("OK: " + $nomeAntigo + " -> " + (Split-Path $caminhoFinal -Leaf)) -ForegroundColor Green
    } catch {
        $falharam++
        Write-Host ("FALHOU: " + $nomeAntigo) -ForegroundColor Red
    }
}

Write-Host ""
Write-Host ("Total renomeados: " + $renomeados) -ForegroundColor Cyan
Write-Host ("Falharam: " + $falharam) -ForegroundColor Red
Write-Host "Concluído." -ForegroundColor Green
