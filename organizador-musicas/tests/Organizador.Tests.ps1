#Requires -Version 5.1
<#
  Testes Pester do organizador de musicas. Roda no CI (pwsh) e localmente:
    Invoke-Pester -Path ./organizador-musicas/tests -Output Detailed
  Cada teste usa uma pasta temporaria propria (MUSICA_RAIZ) com arquivos ficticios.
  Regressao principal: nenhum script pode comer a extensao .mp3 ao renomear.
#>
[CmdletBinding()]
param()

BeforeAll {
    $script:Org = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:Scr = Join-Path $script:Org 'scripts'
    $script:Base = Join-Path ([IO.Path]::GetTempPath()) ('organizador-tests-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $script:Base | Out-Null

    function New-Fixture([string]$nome) {
        $raiz = Join-Path $script:Base $nome
        $pasta = Join-Path $raiz 'Artista'
        New-Item -ItemType Directory -Path $pasta -Force | Out-Null
        $env:MUSICA_RAIZ = $raiz
        return $pasta
    }

    function Add-Arq {
        param([string]$pasta, [string]$nome, [string]$conteudo, [byte[]]$bytes)
        $caminho = Join-Path $pasta $nome
        if ($bytes) { [IO.File]::WriteAllBytes($caminho, $bytes) } else { Set-Content -LiteralPath $caminho -Value $conteudo }
        return $caminho
    }
}

AfterAll {
    if (Test-Path -LiteralPath $script:Base) { Remove-Item -LiteralPath $script:Base -Recurse -Force }
}

Describe '02 - limpar musicas' {
    It 'remove prefixo e preserva .mp3' {
        $p = New-Fixture 't02'
        Add-Arq $p '01 - teste - musica.mp3' 'x' | Out-Null
        & (Join-Path $script:Scr '02_limpar_musicas.ps1') | Out-Null
        Test-Path -LiteralPath (Join-Path $p 'teste.mp3') | Should -BeTrue
    }
}

Describe '06 - ultimos numeros' {
    It 'nao perde a extensao ao truncar no hifen' {
        $p = New-Fixture 't06'
        Add-Arq $p '048 - Kemuel - Outra Musica.mp3' 'x' | Out-Null
        & (Join-Path $script:Scr '06_ultimos_numeros.ps1') | Out-Null
        Test-Path -LiteralPath (Join-Path $p 'Kemuel.mp3') | Should -BeTrue
    }
}

Describe '07 legado - forcar ultimos 2' {
    It 'mantem .mp3 nos dois arquivos' {
        $p = New-Fixture 't07'
        Add-Arq $p "19-Can't Stop Believing.mp3" 'x' | Out-Null
        Add-Arq $p '048 - Kemuel - Outra Musica.mp3' 'x' | Out-Null
        & (Join-Path $script:Org 'legado\07_forcar_ultimos2.ps1') | Out-Null
        Test-Path -LiteralPath (Join-Path $p "Can't Stop Believing.mp3") | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $p 'Kemuel.mp3') | Should -BeTrue
    }
}

Describe '08 - Title Case' {
    It 'aplica Title Case preservando .mp3 (sem sufixo (1) de si mesmo)' {
        $p = New-Fixture 't08'
        Add-Arq $p '01 - minha musica.mp3' 'x' | Out-Null
        & (Join-Path $script:Scr '08_padronizar_maiusculas.ps1') | Out-Null
        Test-Path -LiteralPath (Join-Path $p '01 - Minha Musica.mp3') | Should -BeTrue
        @(Get-ChildItem -LiteralPath $p -File).Count | Should -Be 1
    }
}

Describe '01 - limpar pastas (preview/confirmacao)' {
    It '-Preview nao mescla; -Forcar mescla na pasta limpa' {
        $raiz = Join-Path $script:Base 't01'
        $env:MUSICA_RAIZ = $raiz
        $a = Join-Path $raiz '01 - Banda Teste - 2024'
        $b = Join-Path $raiz '02-Banda Teste'
        New-Item -ItemType Directory -Path $a, $b -Force | Out-Null
        Set-Content -Path (Join-Path $a 'um.mp3') -Value 'x'
        Set-Content -Path (Join-Path $b 'dois.mp3') -Value 'y'

        & (Join-Path $script:Scr '01_limpar_pastas.ps1') -Preview | Out-Null
        (Test-Path -LiteralPath $a) -and (Test-Path -LiteralPath $b) | Should -BeTrue

        & (Join-Path $script:Scr '01_limpar_pastas.ps1') -Forcar | Out-Null
        $destino = Join-Path $raiz 'Banda Teste'
        Test-Path -LiteralPath (Join-Path $destino 'um.mp3') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $destino 'dois.mp3') | Should -BeTrue
        Test-Path -LiteralPath $a | Should -BeFalse
        Test-Path -LiteralPath $b | Should -BeFalse
    }
}

Describe '03 - duplicatas (preview + hash)' {
    It '-Preview nao apaga; -Forcar apaga so o de conteudo identico' {
        $p = New-Fixture 't03'
        Add-Arq $p 'Minha Musica.mp3' 'AAAA' | Out-Null
        Add-Arq $p 'minha-musica.mp3' 'AAAA' | Out-Null
        Add-Arq $p 'minha_musica.mp3' 'BBBBB' | Out-Null

        & (Join-Path $script:Scr '03_remover_duplicatas.ps1') -Preview | Out-Null
        @(Get-ChildItem -LiteralPath $p -File).Count | Should -Be 3

        & (Join-Path $script:Scr '03_remover_duplicatas.ps1') -Forcar | Out-Null
        Test-Path -LiteralPath (Join-Path $p 'Minha Musica.mp3') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $p 'minha_musica.mp3') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $p 'minha-musica.mp3') | Should -BeFalse
    }
}

Describe 'restaurar extensoes' {
    It 'repara MP3 pelo cabecalho e ignora arquivo texto' {
        $p = New-Fixture 'trec'
        Add-Arq $p 'Sem Extensao' '' ([byte[]](0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0)) | Out-Null
        Add-Arq $p 'Texto Puro' 'isto nao e mp3' | Out-Null
        & (Join-Path $script:Scr 'restaurar_extensoes.ps1') | Out-Null
        Test-Path -LiteralPath (Join-Path $p 'Sem Extensao.mp3') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $p 'Texto Puro') | Should -BeTrue
    }
}

Describe 'executar_tudo -Forcar' {
    It 'organiza a biblioteca sem perder nenhuma extensao' {
        $raiz = Join-Path $script:Base 'tudo'
        $env:MUSICA_RAIZ = $raiz
        $a = Join-Path $raiz '01 - Banda Teste - 2024'
        $b = Join-Path $raiz 'Artista Solo'
        New-Item -ItemType Directory -Path $a, $b -Force | Out-Null
        Set-Content -Path (Join-Path $a '01 - minha musica.mp3') -Value 'x'
        Set-Content -Path (Join-Path $b '048 - Kemuel - Outra Musica.mp3') -Value 'x'
        Set-Content -Path (Join-Path $b '03. faixa boa.mp3') -Value 'x'
        Set-Content -Path (Join-Path $b 'capa.jpg') -Value 'x'

        & (Join-Path $script:Scr 'executar_tudo.ps1') -Forcar | Out-Null

        $arq = @(Get-ChildItem -LiteralPath $raiz -Recurse -File)
        @($arq | Where-Object { $_.Extension -notin @('.mp3', '.jpg') }).Count | Should -Be 0
        @($arq | Where-Object { $_.Extension -eq '.mp3' }).Count | Should -Be 3
        Test-Path -LiteralPath (Join-Path $raiz 'Banda Teste\Minha Musica.mp3') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $b 'Kemuel.mp3') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $b 'Faixa Boa.mp3') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $b 'capa.jpg') | Should -BeTrue
    }
}
