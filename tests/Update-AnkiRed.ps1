# Offline regression tests for Update-AnkiRedAddon in Install-PokemonRed.cmd.
# Only that function is loaded from the installer; every filesystem write stays
# inside a unique temporary directory, and all package contents are synthetic.

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$script:Utf8NoBom = New-Object System.Text.UTF8Encoding -ArgumentList $false
$script:FailNextPromotion = $false

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Assert-Equal {
    param([string]$Expected, [string]$Actual, [string]$Message)
    if ($Expected -cne $Actual) {
        throw "$Message`nExpected: <$Expected>`nActual:   <$Actual>"
    }
}

function Write-TestFile {
    param([string]$Path, [string]$Content, [switch]$Hidden)
    $Parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $Parent)) {
        New-Item -ItemType Directory -Path $Parent -Force | Out-Null
    }
    [IO.File]::WriteAllText($Path, $Content, $script:Utf8NoBom)
    if ($Hidden) {
        $Attributes = [IO.File]::GetAttributes($Path)
        [IO.File]::SetAttributes($Path, $Attributes -bor [IO.FileAttributes]::Hidden)
    }
}

function New-SyntheticPackage {
    param([string]$Root, [string]$Version)
    $SourceDir = Join-Path $Root 'package'
    New-Item -ItemType Directory -Path $SourceDir -Force | Out-Null
    Write-TestFile (Join-Path $SourceDir '__init__.py') "# synthetic addon $Version`n"
    Write-TestFile (Join-Path $SourceDir 'module.py') "version = '$Version'`n"
    Write-TestFile (Join-Path $SourceDir 'manifest.json') '{"synthetic":true}'
    Write-TestFile (Join-Path $SourceDir 'hidden-package.dat') "hidden source $Version`n" -Hidden
    return $SourceDir
}

function Assert-TextFile {
    param([string]$Path, [string]$Expected, [string]$Message)
    Assert-True (Test-Path -LiteralPath $Path -PathType Leaf) "$Message (file is missing: $Path)"
    Assert-Equal $Expected ([IO.File]::ReadAllText($Path)) $Message
}

function Assert-HiddenFile {
    param([string]$Path, [string]$Message)
    Assert-True (Test-Path -LiteralPath $Path -PathType Leaf) "$Message (file is missing: $Path)"
    $Attributes = [IO.File]::GetAttributes($Path)
    Assert-True (($Attributes -band [IO.FileAttributes]::Hidden) -ne 0) "$Message (Hidden attribute was not preserved: $Path)"
}

# Ensure an open Anki process on the developer machine cannot stall this offline
# suite. Other process queries are forwarded to the original cmdlet.
function Get-Process {
    [CmdletBinding()]
    param(
        [string[]]$Name,
        [int[]]$Id
    )
    if ($Name -contains 'anki') { return @() }
    Microsoft.PowerShell.Management\Get-Process @PSBoundParameters
}

# A targeted failure hook lets the rollback test fail promotion after the
# existing add-on has been moved aside. All other moves use the real cmdlet.
function Move-Item {
    [CmdletBinding(DefaultParameterSetName = 'Path')]
    param(
        [Parameter(ParameterSetName = 'Path', Mandatory = $true, Position = 0)]
        [string[]]$Path,
        [Parameter(ParameterSetName = 'Literal', Mandatory = $true)]
        [string[]]$LiteralPath,
        [Parameter(Mandatory = $true, Position = 1)]
        [string]$Destination,
        [switch]$Force,
        [switch]$PassThru,
        [switch]$WhatIf,
        [switch]$Confirm
    )

    if ($PSCmdlet.ParameterSetName -eq 'Literal') { $Candidate = $LiteralPath[0] }
    else { $Candidate = $Path[0] }
    if ($script:FailNextPromotion -and (Split-Path -Leaf $Candidate) -eq 'new' -and
        (Split-Path -Leaf $Destination) -eq 'ankired') {
        $script:FailNextPromotion = $false
        throw 'Injected promotion failure for rollback regression test.'
    }

    Microsoft.PowerShell.Management\Move-Item @PSBoundParameters
}

$RepoRoot = Split-Path -Parent $PSScriptRoot
$InstallerPath = Join-Path $RepoRoot 'Install-PokemonRed.cmd'
$Tokens = $null
$ParseErrors = $null
$InstallerAst = [System.Management.Automation.Language.Parser]::ParseFile(
    $InstallerPath, [ref]$Tokens, [ref]$ParseErrors
)
if ($ParseErrors.Count -gt 0) {
    $Details = ($ParseErrors | ForEach-Object { $_.Message }) -join [Environment]::NewLine
    throw "Install-PokemonRed.cmd did not parse cleanly:`n$Details"
}
$FunctionAst = $InstallerAst.FindAll({
    param($Node)
    $Node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $Node.Name -eq 'Update-AnkiRedAddon'
}, $true) | Select-Object -First 1
if ($null -eq $FunctionAst) {
    throw 'Could not find Update-AnkiRedAddon in Install-PokemonRed.cmd.'
}
Invoke-Expression $FunctionAst.Extent.Text

$TempBase = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$RunRoot = Join-Path $TempBase ('ankired-regression-' + [guid]::NewGuid().ToString('N'))
$RunRoot = [IO.Path]::GetFullPath($RunRoot)
if (-not $RunRoot.StartsWith($TempBase, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Refusing to use a test directory outside the temp folder: $RunRoot"
}
New-Item -ItemType Directory -Path $RunRoot | Out-Null

try {
    # Fresh install: synthetic visible and hidden package files are copied,
    # manifest.json is omitted, and default metadata/settings are created.
    $FreshRoot = Join-Path $RunRoot 'fresh'
    New-Item -ItemType Directory -Path $FreshRoot -Force | Out-Null
    $FreshSource = New-SyntheticPackage $FreshRoot 'fresh-v1'
    $FreshAddons = Join-Path $FreshRoot 'addons'
    $FreshBackups = Join-Path $FreshRoot 'backups'
    $FreshGame = Join-Path $FreshRoot 'PokemonRed'
    New-Item -ItemType Directory -Path $FreshAddons -Force | Out-Null
    $FreshResult = Update-AnkiRedAddon -SourceDir $FreshSource -AddonsDir $FreshAddons -BackupRoot $FreshBackups -GameDir $FreshGame

    $FreshDest = Join-Path $FreshAddons 'ankired'
    Assert-Equal $FreshDest ([string]$FreshResult.Destination) 'Fresh install should report the installed destination.'
    Assert-TextFile (Join-Path $FreshDest '__init__.py') "# synthetic addon fresh-v1`n" 'Fresh install should copy the add-on entry point.'
    Assert-TextFile (Join-Path $FreshDest 'module.py') "version = 'fresh-v1'`n" 'Fresh install should copy package code.'
    Assert-TextFile (Join-Path $FreshDest 'hidden-package.dat') "hidden source fresh-v1`n" 'Fresh install should copy hidden package files.'
    Assert-HiddenFile (Join-Path $FreshDest 'hidden-package.dat') 'Fresh install should retain hidden package-file attributes.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $FreshDest 'manifest.json'))) 'Fresh install should omit manifest.json.'
    Assert-True (Test-Path -LiteralPath (Join-Path $FreshDest 'meta.json') -PathType Leaf) 'Fresh install should create meta.json.'
    $FreshSettingsPath = Join-Path $FreshDest 'user_files\settings.json'
    Assert-True (Test-Path -LiteralPath $FreshSettingsPath -PathType Leaf) 'Fresh install should create user_files/settings.json.'
    $FreshSettings = [IO.File]::ReadAllText($FreshSettingsPath) | ConvertFrom-Json
    Assert-Equal $FreshGame ([string]$FreshSettings.game_folder) 'Fresh settings should point at the requested game folder.'

    # Update: code is replaced, hidden per-user data and exact settings/meta
    # bytes survive, and the previous add-on receives a backup archive.
    $UpdateRoot = Join-Path $RunRoot 'update'
    New-Item -ItemType Directory -Path $UpdateRoot -Force | Out-Null
    $UpdateSource = New-SyntheticPackage $UpdateRoot 'new-v2'
    $UpdateAddons = Join-Path $UpdateRoot 'addons'
    $UpdateBackups = Join-Path $UpdateRoot 'backups'
    $UpdateGame = Join-Path $UpdateRoot 'PokemonRed'
    $UpdateDest = Join-Path $UpdateAddons 'ankired'
    New-Item -ItemType Directory -Path $UpdateDest -Force | Out-Null
    $OtherAddon = Join-Path $UpdateAddons 'unrelated-addon'
    New-Item -ItemType Directory -Path $OtherAddon -Force | Out-Null
    Write-TestFile (Join-Path $OtherAddon 'sentinel.txt') 'must not be included in the AnkiRed backup'
    Write-TestFile (Join-Path $UpdateDest '__init__.py') "# previous add-on`n"
    Write-TestFile (Join-Path $UpdateDest 'old-module.py') "old code`n"
    Write-TestFile (Join-Path $UpdateDest 'old-hidden.dat') "old hidden code`n" -Hidden
    Write-TestFile (Join-Path $UpdateDest 'meta.json') '{ "name": "Existing Name", "custom": true }'
    Write-TestFile (Join-Path $UpdateDest 'user_files\settings.json') '{"game_folder":"C:\\Existing\\Game","keep":true}'
    Write-TestFile (Join-Path $UpdateDest 'user_files\progress.dat') 'save-data-keep'
    Write-TestFile (Join-Path $UpdateDest 'user_files\hidden-progress.dat') 'hidden-save-keep' -Hidden
    $OldMeta = [IO.File]::ReadAllText((Join-Path $UpdateDest 'meta.json'))
    $OldSettings = [IO.File]::ReadAllText((Join-Path $UpdateDest 'user_files\settings.json'))

    $UpdateResult = Update-AnkiRedAddon -SourceDir $UpdateSource -AddonsDir $UpdateAddons -BackupRoot $UpdateBackups -GameDir $UpdateGame

    Assert-Equal $UpdateDest ([string]$UpdateResult.Destination) 'Update should report the installed destination.'
    Assert-TextFile (Join-Path $UpdateDest '__init__.py') "# synthetic addon new-v2`n" 'Update should replace the add-on entry point.'
    Assert-TextFile (Join-Path $UpdateDest 'module.py') "version = 'new-v2'`n" 'Update should install new code.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $UpdateDest 'old-module.py'))) 'Update should remove obsolete add-on code.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $UpdateDest 'old-hidden.dat'))) 'Update should remove obsolete hidden add-on code.'
    Assert-TextFile (Join-Path $UpdateDest 'user_files\progress.dat') 'save-data-keep' 'Update should preserve existing user data.'
    Assert-TextFile (Join-Path $UpdateDest 'user_files\hidden-progress.dat') 'hidden-save-keep' 'Update should preserve hidden user data.'
    Assert-HiddenFile (Join-Path $UpdateDest 'user_files\hidden-progress.dat') 'Update should preserve the Hidden attribute on user data.'
    Assert-Equal $OldMeta ([IO.File]::ReadAllText((Join-Path $UpdateDest 'meta.json'))) 'Update should preserve exact existing meta.json bytes.'
    Assert-Equal $OldSettings ([IO.File]::ReadAllText((Join-Path $UpdateDest 'user_files\settings.json'))) 'Update should preserve existing settings without changing the selected game folder.'
    Assert-True (Test-Path -LiteralPath $UpdateResult.BackupPath -PathType Container) 'Update should report the completed backup folder.'
    Assert-TextFile (Join-Path $UpdateResult.BackupPath 'old-module.py') "old code`n" 'Backup should contain the previous add-on code.'
    Assert-TextFile (Join-Path $UpdateResult.BackupPath 'old-hidden.dat') "old hidden code`n" 'Backup should contain hidden previous add-on code.'
    Assert-TextFile (Join-Path $UpdateResult.BackupPath 'user_files\progress.dat') 'save-data-keep' 'Backup should contain the previous save data.'
    Assert-TextFile (Join-Path $UpdateResult.BackupPath 'user_files\hidden-progress.dat') 'hidden-save-keep' 'Backup should contain hidden user data.'
    Assert-Equal $OldMeta ([IO.File]::ReadAllText((Join-Path $UpdateResult.BackupPath 'meta.json'))) 'Backup should contain the original metadata.'
    Assert-Equal $OldSettings ([IO.File]::ReadAllText((Join-Path $UpdateResult.BackupPath 'user_files\settings.json'))) 'Backup should contain the original settings.'
    $BackedUpUnrelatedAddon = @(Get-ChildItem -LiteralPath $UpdateResult.BackupPath -Force -Recurse -ErrorAction Stop | Where-Object { $_.Name -eq 'unrelated-addon' -or $_.Name -eq 'sentinel.txt' })
    Assert-True ($BackedUpUnrelatedAddon.Count -eq 0) 'Backup should exclude unrelated Anki add-ons.'

    # Invalid source must fail before touching the existing add-on.
    $InvalidRoot = Join-Path $RunRoot 'invalid-source'
    $InvalidSource = Join-Path $InvalidRoot 'package'
    $InvalidAddons = Join-Path $InvalidRoot 'addons'
    $InvalidBackups = Join-Path $InvalidRoot 'backups'
    $InvalidDest = Join-Path $InvalidAddons 'ankired'
    New-Item -ItemType Directory -Path $InvalidDest -Force | Out-Null
    New-Item -ItemType Directory -Path $InvalidSource -Force | Out-Null
    Write-TestFile (Join-Path $InvalidSource 'not-an-addon.txt') 'bad package'
    Write-TestFile (Join-Path $InvalidDest '__init__.py') 'keep old entry point'
    Write-TestFile (Join-Path $InvalidDest 'user_files\progress.dat') 'keep old save'
    Write-TestFile (Join-Path $InvalidDest 'meta.json') '{"name":"Keep"}'
    $InvalidGame = Join-Path $InvalidRoot 'PokemonRed'
    $InvalidFailed = $false
    try {
        Update-AnkiRedAddon -SourceDir $InvalidSource -AddonsDir $InvalidAddons -BackupRoot $InvalidBackups -GameDir $InvalidGame
    } catch { $InvalidFailed = $true }
    Assert-True $InvalidFailed 'Invalid source should fail validation.'
    Assert-TextFile (Join-Path $InvalidDest '__init__.py') 'keep old entry point' 'Validation failure should preserve the old add-on.'
    Assert-TextFile (Join-Path $InvalidDest 'user_files\progress.dat') 'keep old save' 'Validation failure should preserve user data.'
    Assert-TextFile (Join-Path $InvalidDest 'meta.json') '{"name":"Keep"}' 'Validation failure should preserve metadata.'

    # Fail the second promotion move to prove the old directory is restored.
    $RollbackRoot = Join-Path $RunRoot 'rollback'
    New-Item -ItemType Directory -Path $RollbackRoot -Force | Out-Null
    $RollbackSource = New-SyntheticPackage $RollbackRoot 'rollback-v2'
    $RollbackAddons = Join-Path $RollbackRoot 'addons'
    $RollbackBackups = Join-Path $RollbackRoot 'backups'
    $RollbackGame = Join-Path $RollbackRoot 'PokemonRed'
    $RollbackDest = Join-Path $RollbackAddons 'ankired'
    New-Item -ItemType Directory -Path $RollbackDest -Force | Out-Null
    Write-TestFile (Join-Path $RollbackDest '__init__.py') 'rollback-old-entry'
    Write-TestFile (Join-Path $RollbackDest 'old-module.py') 'rollback-old-code'
    Write-TestFile (Join-Path $RollbackDest 'user_files\progress.dat') 'rollback-save'
    Write-TestFile (Join-Path $RollbackDest 'meta.json') '{"name":"Rollback"}'
    $script:FailNextPromotion = $true
    $RollbackFailed = $false
    try {
        Update-AnkiRedAddon -SourceDir $RollbackSource -AddonsDir $RollbackAddons -BackupRoot $RollbackBackups -GameDir $RollbackGame
    } catch { $RollbackFailed = $true }
    Assert-True $RollbackFailed 'Injected promotion failure should surface as a failed update.'
    Assert-True (-not $script:FailNextPromotion) 'Rollback regression did not reach the promotion failure hook.'
    Assert-TextFile (Join-Path $RollbackDest '__init__.py') 'rollback-old-entry' 'Promotion failure should restore the old add-on entry point.'
    Assert-TextFile (Join-Path $RollbackDest 'old-module.py') 'rollback-old-code' 'Promotion failure should restore old code.'
    Assert-TextFile (Join-Path $RollbackDest 'user_files\progress.dat') 'rollback-save' 'Promotion failure should preserve old user data.'
    Assert-TextFile (Join-Path $RollbackDest 'meta.json') '{"name":"Rollback"}' 'Promotion failure should preserve old metadata.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $RollbackDest 'module.py'))) 'Promotion failure should not leave partially promoted code.'

    Write-Output 'PASS: fresh install, update, settings, hidden files, backup, validation failure, and rollback.'
    # Native robocopy uses 1-7 for successful copy outcomes. The PowerShell
    # workflow shell propagates a nonzero LASTEXITCODE after the script returns.
    $global:LASTEXITCODE = 0
} finally {
    if (Test-Path -LiteralPath $RunRoot) {
        $ResolvedRoot = [IO.Path]::GetFullPath($RunRoot)
        if (-not $ResolvedRoot.StartsWith($TempBase, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to clean a test directory outside the temp folder: $ResolvedRoot"
        }
        Remove-Item -LiteralPath $ResolvedRoot -Recurse -Force
    }
}
