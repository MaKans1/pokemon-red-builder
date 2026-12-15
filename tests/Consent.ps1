$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Installer = [IO.File]::ReadAllText((Join-Path $Root 'Install-PokemonRed.cmd'))
$Terms = [IO.File]::ReadAllText((Join-Path $Root 'TERMS.md'))
$StartMarker = '    $ConsentNotice = @'''
$EndMarker = '    # End of installer consent.'
$Start = $Installer.IndexOf($StartMarker, [StringComparison]::Ordinal)
$End = $Installer.IndexOf($EndMarker, [StringComparison]::Ordinal)
if ($Start -lt 0 -or $End -le $Start) { throw 'Consent block markers are missing or out of order.' }

# Execute only the isolated consent block, with input and output mocked.
$ConsentCode = $Installer.Substring($Start, $End - $Start)
$PromptBlock = [scriptblock]::Create($ConsentCode + "`n'continued'")
function Read-Host {
    param([string]$Prompt)
    $State.Prompt = $Prompt
    return $State.Response
}
function Write-Host {
    param([string]$Object)
    $null = $State.Messages.Add($Object)
}
foreach ($Response in @('YES', 'yes', 'Yes', 'Y', '', 'NO', ' YES ')) {
    $State = @{ Response = $Response; Prompt = ''; Messages = [Collections.ArrayList]::new() }
    $Result = & $PromptBlock
    if ($State.Prompt -cne 'Type YES to accept these terms and continue, or press Enter to cancel') { throw 'Unexpected consent prompt.' }
    $ActualTerms = ([string]$State.Messages[0]).Replace("`r`n", "`n").TrimEnd()
    $ExpectedTerms = $Terms.Replace("`r`n", "`n").TrimEnd()
    if ($ActualTerms -cne $ExpectedTerms) { throw 'Installer notice differs from TERMS.md.' }
    if ($Response -eq 'YES') {
        if ($Result -cne 'continued') { throw 'YES did not continue.' }
    } elseif ($null -ne $Result) {
        throw 'A response other than YES continued.'
    }
}
Write-Output 'Consent prompt and notice checks passed.'
