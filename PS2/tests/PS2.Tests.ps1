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

    $nomes = @('Get-NomeDestinoSeguro','Get-MapaDestino','DetectarTipoMidia','Get-EstadoPendrive','Get-ExtrasPendrive','Get-ArquivosNovosNoMestre','Get-LetrasPendrivesRapida','Normalize-PastaDestino','Save-ManifestoAtivo','Get-TamanhoItens','Format-Tempo','New-Eta','Update-Velocidade','Truncar-Painel')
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
        $r.Motor | Should -Be 'FileStream'
        [int]$r.BufferMB | Should -BeGreaterOrEqual 4
        [double]$r.CopiaSeg | Should -BeGreaterOrEqual 0
        [int64]$r.BytesGravados | Should -BeGreaterThan 0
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

    It 'CopyEngine aceita MotorCopia e BufferMB e registra telemetria' {
        $dst2 = Join-Path $script:tmp 'dest2'
        New-Item -ItemType Directory -Path $dst2 -Force | Out-Null
        $letra2 = Get-FreeDriveLetter
        & subst.exe ($letra2 + ':') $dst2 | Out-Null
        try {
            $prog = Join-Path $script:tmp 'pbuf.txt'; $log = Join-Path $script:tmp 'cbuf.log'; $out = Join-Path $script:tmp 'cbuf.json'; $hash = Join-Path $script:tmp 'hbuf.csv'
            $r = & $script:CopyEngine $script:list $script:src ($letra2 + ':\') $prog $log $out $false @('DVD') 0 $hash '' 'FileStream' 8
            $r.Erros | Should -Be 0
            $r.Motor | Should -Be 'FileStream'
            [int]$r.BufferMB | Should -Be 8
            [double]$r.MBsMedio | Should -BeGreaterOrEqual 0
        } finally {
            & subst.exe ($letra2 + ':') /D | Out-Null
        }
    }

    It 'Mirror=false PRESERVA arquivos extras (bug dos jogos apagados)' {
        $extra = Join-Path $script:dst 'DVD\outro-jogo.iso'
        [IO.File]::WriteAllBytes($extra, (New-Object byte[] 1MB))
        $prog = Join-Path $script:tmp 'pextra.txt'; $log = Join-Path $script:tmp 'cextra.log'; $out = Join-Path $script:tmp 'cextra.json'; $hash = Join-Path $script:tmp 'hextra.csv'
        $r = & $script:CopyEngine $script:list $script:src ($script:letra + ':\') $prog $log $out $false @('DVD') 0 $hash ''
        $r.Apagados | Should -Be 0
        (Test-Path -LiteralPath $extra) | Should -Be $true
        Remove-Item -LiteralPath $extra -Force -ErrorAction SilentlyContinue
    }

    It 'Mirror=true apaga extras somente quando espelhamento e habilitado' {
        $extra = Join-Path $script:dst 'DVD\outro-jogo.iso'
        [IO.File]::WriteAllBytes($extra, (New-Object byte[] 1MB))
        $prog = Join-Path $script:tmp 'pmirror.txt'; $log = Join-Path $script:tmp 'cmirror.log'; $out = Join-Path $script:tmp 'cmirror.json'; $hash = Join-Path $script:tmp 'hmirror.csv'
        $r = & $script:CopyEngine $script:list $script:src ($script:letra + ':\') $prog $log $out $true @('DVD') 0 $hash ''
        $r.Apagados | Should -BeGreaterThan 0
        (Test-Path -LiteralPath $extra) | Should -Be $false
    }

    It 'Get-ExtrasPendrive conta extras sem contar os arquivos do manifesto' {
        $extra = Join-Path $script:dst 'DVD\extra.iso'
        [IO.File]::WriteAllBytes($extra, (New-Object byte[] 1MB))
        $old = $script:ManifestAtivo
        $script:ManifestAtivo = $script:man
        try {
            $e = Get-ExtrasPendrive $script:letra
            $e.Quantidade | Should -Be 1
            $e.Bytes | Should -Be 1MB
        } finally {
            $script:ManifestAtivo = $old
            Remove-Item -LiteralPath $extra -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Tempo restante no painel' {
    It 'New-Eta sempre produz um valor legivel' {
        (New-Eta 100MB 10) | Should -Match '^\d+m\d{2}s$'
        (New-Eta 100MB 0) | Should -Be '--'
        (New-Eta 0 10) | Should -Be '00:00'
        (New-Eta 4GB 1) | Should -Match '^\d+h\d{2}$'
    }

    It 'Update-Velocidade usa media quando o progresso nao anda' {
        $inicio = (Get-Date).AddSeconds(-10)
        $s = [pscustomobject]@{ Vel = 0.0; VelBytes = $null; VelTempo = $null; Inicio = $inicio }
        $agora = Get-Date
        [void](Update-Velocidade $s 10MB $agora)
        $v = Update-Velocidade $s 10MB $agora.AddSeconds(1)
        $v | Should -BeGreaterThan 0
    }
}

Describe 'Manifesto desatualizado' {
    BeforeAll {
        $script:tmpMan = Join-Path $env:TEMP ('pester_man_' + [Guid]::NewGuid().ToString('N'))
        $script:masterNovo = Join-Path $script:tmpMan 'master'
        New-Item -ItemType Directory -Path $script:masterNovo -Force | Out-Null
        [IO.File]::WriteAllBytes((Join-Path $script:masterNovo 'a.iso'), (New-Object byte[] 1MB))
        $script:manNovo = Join-Path $script:tmpMan 'manifest.csv'
        @([pscustomobject]@{ Path = 'a.iso'; Length = 1MB; Hash = '' }) | Export-Csv -LiteralPath $script:manNovo -NoTypeInformation -Encoding UTF8
        [IO.File]::WriteAllBytes((Join-Path $script:masterNovo 'jogo-novo.iso'), (New-Object byte[] 2MB))
        [IO.File]::WriteAllBytes((Join-Path $script:masterNovo 'desktop.ini'), (New-Object byte[] 8))
        $script:manAntigo = $script:Manifest
        $script:Manifest = $script:manNovo
    }
    AfterAll {
        $script:Manifest = $script:manAntigo
        if (Test-Path $script:tmpMan) { Remove-Item $script:tmpMan -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'detecta jogos novos no mestre e ignora desktop.ini' {
        $r = Get-ArquivosNovosNoMestre $script:masterNovo
        $r.Quantidade | Should -Be 1
        $r.Itens[0] | Should -Be 'jogo-novo.iso'
    }
}

Describe 'Menu rapido' {
    It 'Get-LetrasPendrivesRapida devolve letras sem dois pontos' {
        $letras = @(Get-LetrasPendrivesRapida)
        foreach ($l in $letras) { $l | Should -Match '^[A-Z]$' }
    }
}

Describe 'Ordem de gravacao' {
    It 'Save-ManifestoAtivo coloca os jogos menores primeiro' {
        $tmp = Join-Path $env:TEMP ('pester_ordem_' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        try {
            $itens = @(
                [pscustomobject]@{ Path = 'DVD\grande.iso'; Length = 5MB; Hash = '' },
                [pscustomobject]@{ Path = 'DVD\pequeno.iso'; Length = 1MB; Hash = '' },
                [pscustomobject]@{ Path = 'DVD\medio.iso'; Length = 3MB; Hash = '' }
            )
            $ativo = Join-Path $tmp 'ativo.csv'
            Save-ManifestoAtivo $itens $ativo
            $linhas = @(Import-Csv -LiteralPath $ativo)
            $linhas[0].Path | Should -Be 'DVD\pequeno.iso'
            $linhas[1].Path | Should -Be 'DVD\medio.iso'
            $linhas[2].Path | Should -Be 'DVD\grande.iso'
            $script:TotalJogos | Should -Be 3
        } finally {
            if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
}
