#Requires -Version 5.1
<#
  Testes Pester do kit de musica. Roda no CI (pwsh) e localmente:
    Invoke-Pester -Path ./tests -Output Detailed
  Extrai as funcoes do motor via AST (sem executar o script inteiro).
#>
[CmdletBinding()]
param()

BeforeAll {
    $script:Kit = (Resolve-Path (Join-Path $PSScriptRoot '..\DuplicarPendrive.ps1')).Path
    $script:Tok = $null; $script:Errs = $null
    $script:Ast = [System.Management.Automation.Language.Parser]::ParseFile($script:Kit, [ref]$script:Tok, [ref]$script:Errs)

    function Get-FuncText([string]$nome) {
        $n = $script:Ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $nome }, $true)[0]
        return $n.Extent.Text
    }

    $nomes = @('Format-GB', 'Get-Config', 'Get-LetrasPendrivesRapida', 'Get-ResumoMestre', 'Invoke-RotacaoLogs')
    . ([scriptblock]::Create((($nomes | ForEach-Object { Get-FuncText $_ }) -join "`n")))

    $script:Tmp = Join-Path ([IO.Path]::GetTempPath()) ('kit-musica-tests-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $script:Tmp | Out-Null
    $script:DesktopPath = $script:Tmp
    $script:ConfigPath = Join-Path $script:Tmp 'config.ini'
    $script:Manifest = Join-Path $script:Tmp 'manifest.csv'
    $script:Master = Join-Path $script:Tmp 'Mestre'
}

AfterAll {
    if ($script:Tmp -and (Test-Path -LiteralPath $script:Tmp)) { Remove-Item -LiteralPath $script:Tmp -Recurse -Force }
}

Describe 'Sintaxe' {
    It 'ParseFile sem erros' {
        $script:Errs.Count | Should -Be 0
    }
}

Describe 'Format-GB' {
    It 'zero vira 0 MB' { Format-GB 0 | Should -Be '0 MB' }
    It 'abaixo de 1GB usa MB' { Format-GB 500MB | Should -BeLike '*MB' }
    It 'a partir de 1GB usa GB' { Format-GB 1GB | Should -BeLike '1*GB' }
}

Describe 'Get-Config' {
    It 'sem config.ini usa os padroes' {
        if (Test-Path -LiteralPath $script:ConfigPath) { Remove-Item -LiteralPath $script:ConfigPath -Force }
        $cfg = Get-Config
        $cfg['Master'] | Should -Be (Join-Path $script:Tmp 'PendriveMaster')
        $cfg['Verificar'] | Should -Be 'Completa'
        $cfg['Paralelo'] | Should -Be '4'
    }

    It 'le chaves validas (case-insensitive) e ignora desconhecidas' {
        Set-Content -LiteralPath $script:ConfigPath -Value @('master=D:\OutroMaster', 'VERIFICAR=Rapida', 'Paralelo=3', 'ChaveDesconhecida=lixo')
        $cfg = Get-Config
        $cfg['Master'] | Should -Be 'D:\OutroMaster'
        $cfg['Verificar'] | Should -Be 'Rapida'
        $cfg['Paralelo'] | Should -Be '3'
        $cfg.Contains('ChaveDesconhecida') | Should -BeFalse
    }

    It 'aceita Verificar=Amostra' {
        Set-Content -LiteralPath $script:ConfigPath -Value @('Verificar=Amostra')
        (Get-Config)['Verificar'] | Should -Be 'Amostra'
    }
}

Describe 'Get-LetrasPendrivesRapida' {
    It 'devolve letras sem dois-pontos' {
        $letras = @(Get-LetrasPendrivesRapida)
        foreach ($l in $letras) { $l | Should -Match '^[A-Z]$' }
    }
}

Describe 'Get-ResumoMestre' {
    It 'sem pasta mestre avisa' {
        $script:Master = Join-Path $script:Tmp 'NaoExiste'
        Get-ResumoMestre | Should -Be 'NAO CRIADO - use a opcao 1'
    }

    It 'com manifesto conta pelo CSV (rapido)' {
        $script:Master = Join-Path $script:Tmp 'MestreCsv'
        New-Item -ItemType Directory -Path $script:Master -Force | Out-Null
        Set-Content -LiteralPath $script:Manifest -Value @('"Path","Length","Hash"', '"a.mp3","100","AA"', '"b.mp3","200","BB"', '"c.mp3","300","CC"')
        Get-ResumoMestre | Should -BeLike '3 arquivos*manifesto OK'
    }

    It 'sem manifesto conta varrendo a pasta' {
        $script:Master = Join-Path $script:Tmp 'MestreCsv'
        Remove-Item -LiteralPath $script:Manifest -Force
        Set-Content -Path (Join-Path $script:Master 'x1.mp3') -Value 'x'
        Set-Content -Path (Join-Path $script:Master 'x2.mp3') -Value 'xx'
        Get-ResumoMestre | Should -BeLike '2 arquivos*SEM manifesto*'
    }
}

Describe 'Invoke-RotacaoLogs' {
    It 'apaga logs velhos e mantem os novos' {
        $pasta = Join-Path $script:Tmp 'logs-teste'
        New-Item -ItemType Directory -Path $pasta -Force | Out-Null
        $velho = Join-Path $pasta 'velho.log'
        $novo = Join-Path $pasta 'novo.log'
        Set-Content -Path $velho -Value 'v'
        Set-Content -Path $novo -Value 'n'
        (Get-Item -LiteralPath $velho).LastWriteTime = (Get-Date).AddDays(-40)
        Invoke-RotacaoLogs -Pasta $pasta -Dias 30
        Test-Path -LiteralPath $velho | Should -BeFalse
        Test-Path -LiteralPath $novo | Should -BeTrue
    }
}
