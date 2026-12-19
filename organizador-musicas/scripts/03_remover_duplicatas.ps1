# ============================================================================
# SCRIPT 03 - Remover músicas duplicadas
# - Normaliza nomes (minúsculo, sem acento, sem espaços extras)
# - Agrupa arquivos com mesmo nome normalizado dentro de cada pasta
# - Mantém 1 cópia, remove as duplicatas para economizar espaço
# ============================================================================
[CmdletBinding()]
param(
    [switch]$Preview,
    [switch]$Forcar
)

$raiz = if ($env:MUSICA_RAIZ) { $env:MUSICA_RAIZ } else { "D:\Musicas" }

function Normalizar-Nome {
    param($nome)
    $semExt = [System.IO.Path]::GetFileNameWithoutExtension($nome)
    $ext = [System.IO.Path]::GetExtension($nome)

    # Minúsculo
    $s = $semExt.ToLower()
    # Remove acentos comuns
    $map = @{
        'á'='a'; 'à'='a'; 'â'='a'; 'ã'='a'; 'ä'='a'; 'å'='a';
        'é'='e'; 'ê'='e'; 'ë'='e';
        'í'='i'; 'î'='i'; 'ï'='i';
        'ó'='o'; 'ô'='o'; 'õ'='o'; 'ö'='o';
        'ú'='u'; 'û'='u'; 'ü'='u';
        'ç'='c';
        'ñ'='n';
        ' '=''; '-'=''; '_'=''; '('=''; ')'=''; '['=''; ']'=''; '.'=''; ','=''; "'"=''; "’"=''; '`'=''; '´'=''; '~'=''
    }
    foreach ($k in $map.Keys) {
        $s = $s -replace [regex]::Escape($k), $map[$k]
    }
    # Colapsa espaços e remove vazios
    $s = $s -replace '\s+', ''
    return $s + $ext.ToLower()
}

$extensoesValidas = @('.mp3', '.wma', '.m4a', '.wav', '.flac', '.ogg', '.aac')
$arquivos = Get-ChildItem -Path $raiz -Recurse -File | Where-Object {
    $extensoesValidas -contains $_.Extension.ToLower() -and
    $_.DirectoryName -notlike "*\Scripts"
} | Sort-Object FullName

$grupos = @{}

foreach ($arquivo in $arquivos) {
    # Agrupa por pasta + nome normalizado para evitar deletar músicas homônimas de outros cantores
    $chave = Join-Path $arquivo.DirectoryName (Normalizar-Nome $arquivo.Name)
    if (-not $grupos.ContainsKey($chave)) {
        $grupos[$chave] = @()
    }
    $grupos[$chave] += $arquivo
}

$duplicatas = @{}
foreach ($chave in $grupos.Keys) {
    if ($grupos[$chave].Count -gt 1) {
        $duplicatas[$chave] = $grupos[$chave]
    }
}

Write-Host "=== PRÉ-VISUALIZAÇÃO DE DUPLICATAS ===" -ForegroundColor Cyan
Write-Host ""

$totalRemover = 0
$contador = 0

foreach ($chave in ($duplicatas.Keys | Sort-Object)) {
    $membros = $duplicatas[$chave]
    $totalRemover += ($membros.Count - 1)
    $contador++

    if ($contador -le 30) {
        $pastaNome = Split-Path (Split-Path $chave -Parent) -Leaf
        $arquivoNome = Split-Path $chave -Leaf
        Write-Host ("GRUPO: " + $arquivoNome + " [Pasta: " + $pastaNome + "]") -ForegroundColor Yellow
        for ($i = 0; $i -lt $membros.Count; $i++) {
            $marcador = if ($i -eq 0) { "MANTÉM" } else { "REMOVE" }
            $cor = if ($i -eq 0) { "Green" } else { "Red" }
            Write-Host ("    [" + $marcador + "] " + $membros[$i].Name) -ForegroundColor $cor
        }
        Write-Host ""
    }
}

if ($duplicatas.Count -gt 30) {
    Write-Host ("... e mais " + ($duplicatas.Count - 30) + " grupos não mostrados") -ForegroundColor Gray
    Write-Host ""
}

Write-Host ("Total de grupos duplicados: " + $duplicatas.Count) -ForegroundColor Cyan
Write-Host ("Total de arquivos a remover: " + $totalRemover) -ForegroundColor Cyan

if ($Preview) {
    Write-Host "Modo preview: nada foi apagado. Para executar: rode sem -Preview e digite APAGAR (ou use -Forcar)." -ForegroundColor Yellow
    return
}

if (-not $Forcar) {
    $resp = Read-Host "Digite APAGAR para remover as duplicatas acima (Enter cancela)"
    if ($resp -cne 'APAGAR') {
        Write-Host "Cancelado - nada foi apagado." -ForegroundColor Yellow
        return
    }
}

$removidos = 0
$mantidos = 0
foreach ($chave in ($duplicatas.Keys | Sort-Object)) {
    $membros = $duplicatas[$chave]
    $hashBase = (Get-FileHash -LiteralPath $membros[0].FullName -Algorithm SHA256 -ErrorAction SilentlyContinue).Hash
    for ($i = 1; $i -lt $membros.Count; $i++) {
        $cand = $membros[$i]
        # Nome igual nao basta: so apaga se o conteudo (SHA256) for identico ao mantido
        $hashCand = (Get-FileHash -LiteralPath $cand.FullName -Algorithm SHA256 -ErrorAction SilentlyContinue).Hash
        if (-not $hashBase -or $hashCand -ne $hashBase) {
            $mantidos++
            Write-Host ("MANTIDO (conteudo diferente, apesar do nome igual): " + $cand.Name) -ForegroundColor Yellow
            continue
        }
        try {
            Remove-Item -Path $cand.FullName -Force -ErrorAction Stop
            $removidos++
        } catch {
            Write-Host ("FALHOU: " + $cand.Name) -ForegroundColor DarkRed
        }
    }
}
Write-Host ("Total removidos: " + $removidos) -ForegroundColor Cyan
Write-Host ("Mantidos por conteudo diferente: " + $mantidos) -ForegroundColor Yellow
Write-Host "Duplicatas concluídas." -ForegroundColor Green
