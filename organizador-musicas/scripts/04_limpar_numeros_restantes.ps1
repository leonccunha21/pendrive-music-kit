# ============================================================================
# SCRIPT 04 - Limpar números restantes no início de arquivos
# - Remove número + hífen, espaço ou ponto (ex: "01-", "02 ", "03.")
# - Ignora a pasta Scripts
# - Trata conflitos com sufixo (1), (2)...
# ============================================================================
$raiz = if ($env:MUSICA_RAIZ) { $env:MUSICA_RAIZ } else { "D:\Musicas" }

$extensoesValidas = @('.mp3', '.wma', '.m4a', '.wav', '.flac', '.ogg', '.aac')
$arquivos = Get-ChildItem -Path $raiz -Recurse -File | Where-Object { 
    $extensoesValidas -contains $_.Extension.ToLower() -and 
    $_.DirectoryName -notlike "*\Scripts" 
} | Sort-Object FullName

$renomeados = 0
$semMudanca = 0
$falharam = 0

foreach ($arquivo in $arquivos) {
    $nomeAntigo = $arquivo.Name
    $diretorio = $arquivo.DirectoryName
    $ext = $arquivo.Extension
    $novoBase = [System.IO.Path]::GetFileNameWithoutExtension($nomeAntigo)

    # Remove número no início seguido de hífen, ponto ou espaço (só no nome, sem a extensão)
    $novoBase = $novoBase -replace '^\s*\d+\s*[-.\s]+', ''

    # Limpa bordas
    $novoBase = $novoBase -replace '^[\s\-._]+|[\s\-._]+$', ''
    $novoBase = $novoBase -replace '\s+', ' '
    $novoBase = $novoBase.Trim()

    $novo = $novoBase + $ext

    # Pula se o nome ficou vazio (só era número) ou se nada mudou
    if ($novoBase.Length -eq 0 -or $novoBase -match '^\d+$' -or $novo -eq $nomeAntigo) {
        $semMudanca++
        continue
    }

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
Write-Host ("Sem mudança: " + $semMudanca) -ForegroundColor Gray
Write-Host ("Falharam: " + $falharam) -ForegroundColor Red
Write-Host "Números restantes concluídos." -ForegroundColor Green
