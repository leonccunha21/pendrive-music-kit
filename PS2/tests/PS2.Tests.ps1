#Requires -Version 5.1
<#
  Testes Pester do kit PS2. Roda no CI (pwsh) e localmente:
    Invoke-Pester -Path ./PS2/tests -Output Detailed
  Usa 'subst' para simular um pendrive (nao formata nada, nao toca em nenhuma unidade real).
#>
[CmdletBinding()]
param()

$script:Kit = (Resolve-Path (Join-Path $PSScriptRoot '..\DuplicarPendrivePS2.ps1')).Path

BeforeAll {
    $script:Kit = (Resolve-Path (Join-Path $PSScriptRoot '..\DuplicarPendrivePS2.ps1')).Path
    $script:Tok = $null; $script:Errs = $null
    $script:Ast = [System.Management.Automation.Language.Parser]::ParseFile($script:Kit, [ref]$script:Tok, [ref]$script:Errs)

    function Get-FuncText([string]$nome) {
        $n = $script:Ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $nome }, $true)[0]
        return $n.Extent.Text
    }
    function Get-ScriptBlockVar([string]$nome) {
        $a = $script:Ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] -and $x.Left.Extent.Text -eq ('$script:' + $nome) }, $true)[0]
        return [scriptblock]::Create($a.Right.Extent.Text.Trim().TrimStart('{').TrimEnd('}'))
    }

    $nomes = @('Get-NomeDestinoSeguro','Get-MapaDestino','DetectarTipoMidia','Get-EstadoPendrive','Normalize-PastaDestino')
    . ([scriptblock]::Create((($nomes | ForEach-Object { Get-FuncText $_ }) -join "`n")))

    $script:CopyEngine = Get-ScriptBlockVar 'CopyEngine'
    $script:VerifBlock = Get-ScriptBlockVar 'VerifBlock'

    # Valores de script usados pelas funcoes.
    $script:UsbExtreme = $false
    $script:SomenteISO = $false
    $script:UsaFAT32 = $true
    $script:LimiteFAT32 = 4294967295L
    $script:SepararCD = $false
    $script:PastaCD = 'CD'
    $script:PastaDestino = 'DVD'
    $script:PastaCD = 'CD'
    $script:Master = ''
    $script:Manifest = ''
    $script:ManifestAtivo = ''
    $script:SleepHelper = $null

    function Get-FreeDriveLetter {
        foreach ($c in [char[]]'VWXYZQKJ') {
            if (-not (Test-Path ($c.ToString() + ':\'))) { return $c.ToString() }
        }
        throw 'nenhuma letra livre'
    }
}

Describe 'Sintaxe' {
    It 'ParseFile sem erros' {
        $script:Errs.Count | Should -Be 0
    }
}

Describe 'Get-NomeDestinoSeguro' {
    It 'remove caracteres invalidos do FAT32' {
        $r = Get-NomeDestinoSeguro 'jogo: ruim?.iso'
        $r | Should -Not -Match '[\\/:*?"<>|]'
    }
    It 'nao termina com espaco ou ponto' {
        (Get-NomeDestinoSeguro 'nome. ') | Should -Not -Match '\s$'
    }
}

Describe 'Get-MapaDestino' {
    BeforeAll {
        $script:tmp = Join-Path $env:TEMP ('pester_mapa_' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:tmp -Force | Out-Null
        $script:man = Join-Path $script:tmp 'manifest.csv'
    }
    AfterAll { if (Test-Path $script:tmp) { Remove-Item $script:tmp -Recurse -Force } }

    It 'renomeia duplicados de forma segura' {
        @(
            [pscustomobject]@{ Path = 'x\a.iso'; Length = 1MB; Hash = '' },
            [pscustomobject]@{ Path = 'y\a.iso'; Length = 1MB; Hash = '' }
        ) | Export-Csv -LiteralPath $script:man -NoTypeInformation -Encoding UTF8
        $m = Get-MapaDestino -ManifestPath $script:man
        @($m.Itens).Count | Should -Be 2
        $caminhos = @($m.Itens | ForEach-Object { $_.Path })
        $caminhos | Should -Contain 'DVD\a.iso'
        $caminhos | Should -Contain 'DVD\a (2).iso'
    }

    It 'ignora arquivos USBExtreme ul.*' {
        @(
            [pscustomobject]@{ Path = 'ul.cfg'; Length = 10; Hash = '' },
            [pscustomobject]@{ Path = 'ul.00.00.iso'; Length = 1MB; Hash = '' },
            [pscustomobject]@{ Path = 'a.iso'; Length = 1MB; Hash = '' }
        ) | Export-Csv -LiteralPath $script:man -NoTypeInformation -Encoding UTF8
        $m = Get-MapaDestino -ManifestPath $script:man
        @($m.Itens).Count | Should -Be 1
        @($m.Ignorados).Count | Should -Be 2
    }

    It 'separa arquivos >4GB no FAT32' {
        @(
            [pscustomobject]@{ Path = 'grande.iso'; Length = 5GB; Hash = '' },
            [pscustomobject]@{ Path = 'pequeno.iso'; Length = 1MB; Hash = '' }
        ) | Export-Csv -LiteralPath $script:man -NoTypeInformation -Encoding UTF8
        $m = Get-MapaDestino -ManifestPath $script:man
        @($m.Itens).Count | Should -Be 1
        @($m.Grandes).Count | Should -Be 1
    }
}

Describe 'Motor de copia + verificacao' {
    BeforeAll {
        $script:tmp = Join-Path $env:TEMP ('pester_engine_' + [Guid]::NewGuid().ToString('N'))
        $script:src = Join-Path $script:tmp 'master'
        $script:dst = Join-Path $script:tmp 'dest'
        New-Item -ItemType Directory -Path (Join-Path $script:src 'sub') -Force | Out-Null
        New-Item -ItemType Directory -Path $script:dst -Force | Out-Null
        [IO.File]::WriteAllBytes((Join-Path $script:src 'a.iso'), (New-Object byte[] 5MB))
        [IO.File]::WriteAllBytes((Join-Path $script:src 'sub\b.iso'), (New-Object byte[] 1MB))
        $script:list = Join-Path $script:tmp 'lista.csv'
        @(
            [pscustomobject]@{ Path = 'DVD\a.iso'; Origem = 'a.iso'; Length = 5MB },
            [pscustomobject]@{ Path = 'DVD\sub\b.iso'; Origem = 'sub\b.iso'; Length = 1MB }
        ) | Export-Csv -LiteralPath $script:list -NoTypeInformation -Encoding UTF8
        $script:man = Join-Path $script:tmp 'manifest_destino.csv'
        @(
            [pscustomobject]@{ Path = 'DVD\a.iso'; Origem = 'a.iso'; Length = 5MB; Hash = '' },
            [pscustomobject]@{ Path = 'DVD\sub\b.iso'; Origem = 'sub\b.iso'; Length = 1MB; Hash = '' }
        ) | Export-Csv -LiteralPath $script:man -NoTypeInformation -Encoding UTF8
        $script:letra = Get-FreeDriveLetter
        & subst.exe ($script:letra + ':') $script:dst | Out-Null
    }
    AfterAll {
        if ($script:letra) { & subst.exe ($script:letra + ':') /D | Out-Null }
        if (Test-Path $script:tmp) { Remove-Item $script:tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'copia os arquivos' {
        $prog = Join-Path $script:tmp 'p1.txt'; $log = Join-Path $script:tmp 'c1.log'; $out = Join-Path $script:tmp 'c1.json'; $hash = Join-Path $script:tmp 'h1.csv'
        $r = & $script:CopyEngine $script:list $script:src ($script:letra + ':\') $prog $log $out $false @('DVD') 0 $hash 'Completa'
        $r.Erros | Should -Be 0
        $r.Copiados | Should -Be 2
        (Test-Path (Join-Path $script:dst 'DVD\sub\b.iso')) | Should -Be $true
        @([IO.File]::ReadAllLines($hash)).Count | Should -Be 2
    }

    It 'grava log incremental (checkpoint)' {
        $ck = Join-Path $script:tmp 'c1.ok.csv'
        (Test-Path $ck) | Should -Be $true
        $linhas = @([IO.File]::ReadAllLines($ck))
        $linhas.Count | Should -BeGreaterOrEqual 3
        $linhas[0] | Should -Match 'Hora\|Status\|Path\|Length'
    }

    It 'retoma pulando arquivos ja existentes' {
        $prog = Join-Path $script:tmp 'p2.txt'; $log = Join-Path $script:tmp 'c2.log'; $out = Join-Path $script:tmp 'c2.json'; $hash = Join-Path $script:tmp 'h2.csv'
        $r = & $script:CopyEngine $script:list $script:src ($script:letra + ':\') $prog $log $out $false @('DVD') 0 $hash ''
        $r.Copiados | Should -Be 0
        $r.Pulados | Should -Be 2
        $r.Erros | Should -Be 0
    }

    It 'verificacao Rapida nao rele conteudo' {
        $v = & $script:VerifBlock $script:man $script:letra 'Rapida' (Join-Path $script:tmp 'v1.json') (Join-Path $script:tmp 'v1.prog') '' $script:src
        $v.Falhas | Should -Be 0
    }

    It 'verificacao Completa usa hashes e detecta corrupcao' {
        $hash = Join-Path $script:tmp 'h1.csv'
        $v = & $script:VerifBlock $script:man $script:letra 'Completa' (Join-Path $script:tmp 'v2.json') (Join-Path $script:tmp 'v2.prog') $hash $script:src
        $v.Falhas | Should -Be 0

        $f = [IO.File]::Open((Join-Path $script:dst 'DVD\a.iso'), 'Open', 'ReadWrite')
        try { $f.Position = 1000; $f.WriteByte(0xFF) } finally { $f.Dispose() }
        $v2 = & $script:VerifBlock $script:man $script:letra 'Completa' (Join-Path $script:tmp 'v3.json') (Join-Path $script:tmp 'v3.prog') $hash $script:src
        $v2.Falhas | Should -Be 1
    }

    It 'verificacao Amostra confere tamanho de todos e hash de 1 em cada 10' {
        $v = & $script:VerifBlock $script:man $script:letra 'Amostra' (Join-Path $script:tmp 'v4.json') (Join-Path $script:tmp 'v4.prog') '' $script:src
        $v.Falhas | Should -Be 0
    }
}
