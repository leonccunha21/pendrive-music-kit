@{
    ExcludeRules = @(
        'PSAvoidUsingWriteHost'                        # CLI interativo: Write-Host e intencional
        'PSUseShouldProcessForStateChangingFunctions'  # Ferramenta interativa, nao cmdlet de pipeline
        'PSUseSingularNouns'                           # Renomear funcoes quebraria compatibilidade
        'PSUseApprovedVerbs'                           # Normalizar-Letras e nome claro em PT-BR
        'PSReviewUnusedParameter'                      # Parametros do script sao usados em funcoes via escopo de script
        'PSAvoidUsingEmptyCatchBlock'                  # Best-effort em UI/cleanup (beep, titulo da janela, etc.)
    )
}
