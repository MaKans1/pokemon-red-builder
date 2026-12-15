# Offline regression checks for the standalone AnkiRed installer.
# Every game/add-on folder and fake package is synthetic and confined to temp.

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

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
    param([string]$Path, [string]$Content)
    $Parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $Parent)) {
        New-Item -ItemType Directory -Path $Parent -Force | Out-Null
    }
    [IO.File]::WriteAllText($Path, $Content, (New-Object System.Text.UTF8Encoding -ArgumentList $false))
}

function New-SyntheticGame {
    param([string]$Path, [switch]$Invalid)
    New-Item -ItemType Directory -Path $Path -Force | Out-Null
    Write-TestFile (Join-Path $Path 'pokered.gbc') $(if ($Invalid) { '' } else { 'synthetic rom' })
    Write-TestFile (Join-Path $Path 'charmap.asm') 'synthetic character map'
    Write-TestFile (Join-Path $Path 'pokered.sym') 'synthetic symbols'
    foreach ($Relative in @('data\maps', 'maps', 'scripts', 'constants', 'engine', 'gfx\blocksets')) {
        $Directory = Join-Path $Path $Relative
        New-Item -ItemType Directory -Path $Directory -Force | Out-Null
        if (-not $Invalid) { Write-TestFile (Join-Path $Directory 'synthetic.txt') 'placeholder' }
    }
    if ($Invalid) {
        Remove-Item -LiteralPath (Join-Path $Path 'gfx') -Recurse -Force
    }
}

function Get-TreeSnapshot {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return '<missing>' }
    $Root = [IO.Path]::GetFullPath($Path).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
    $Entries = @(Get-ChildItem -LiteralPath $Path -Force -Recurse | ForEach-Object {
        $Relative = $_.FullName.Substring($Root.Length).TrimStart([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
        if ($_.PSIsContainer) { 'D|' + $Relative }
        else { 'F|' + $Relative + '|' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
    } | Sort-Object)
    return ($Entries -join "`n")
}

function New-FakeAddonArchive {
    param([string]$Root)
    $PackageRoot = Join-Path $Root 'fake-package'
    New-Item -ItemType Directory -Path $PackageRoot -Force | Out-Null
    Write-TestFile (Join-Path $PackageRoot '__init__.py') "# offline synthetic add-on`n"
    Write-TestFile (Join-Path $PackageRoot 'module.py') "version = 'offline-test'`n"
    Write-TestFile (Join-Path $PackageRoot 'manifest.json') '{"synthetic":true}'
    $Archive = Join-Path $Root 'fake-ankired.zip'
    Compress-Archive -Path (Join-Path $PackageRoot '*') -DestinationPath $Archive -Force
    return $Archive
}

function Run-InstallerCase {
    param(
        [string]$Name,
        [string]$InstallerPath,
        [string]$HarnessPath,
        [string]$PackagePath,
        [string]$GamePath,
        [string]$AddonsPath,
        [string]$Responses,
        [string]$HashResult
    )

    $CaseRoot = Join-Path $script:RunRoot $Name
    New-Item -ItemType Directory -Path $CaseRoot -Force | Out-Null
    $LocalAppData = Join-Path $CaseRoot 'local-appdata'
    $AppData = Join-Path $CaseRoot 'appdata'
    New-Item -ItemType Directory -Path $LocalAppData, $AppData -Force | Out-Null
    $EventsPath = Join-Path $CaseRoot 'events.txt'
    $TempPath = Join-Path $CaseRoot 'installer-temp'
    New-Item -ItemType Directory -Path $TempPath -Force | Out-Null
    Write-TestFile (Join-Path $TempPath 'test-root-sentinel.txt') 'preserve this temp root'
    $TempBefore = Get-TreeSnapshot $TempPath
    $Names = @(
        'POKEMONRED_TEST_INSTALLER', 'POKEMONRED_TEST_PACKAGE', 'POKEMONRED_TEST_URL',
        'POKEMONRED_TEST_HASH_RESULT', 'POKEMONRED_TEST_RESPONSES', 'POKEMONRED_TEST_EVENTS',
        'POKEMONRED_DIR', 'POKEMONRED_ANKI_ADDONS', 'POKEMONRED_NO_ANKIRED',
        'TEMP', 'TMP', 'TMPDIR', 'USERPROFILE', 'APPDATA', 'LOCALAPPDATA'
    )
    $Old = @{}
    foreach ($EnvName in $Names) { $Old[$EnvName] = [Environment]::GetEnvironmentVariable($EnvName, 'Process') }

    try {
        $env:POKEMONRED_TEST_INSTALLER = $InstallerPath
        $env:POKEMONRED_TEST_PACKAGE = $PackagePath
        $env:POKEMONRED_TEST_URL = $PinnedUrl
        $env:POKEMONRED_TEST_HASH_RESULT = $HashResult
        $env:POKEMONRED_TEST_RESPONSES = $Responses
        $env:POKEMONRED_TEST_EVENTS = $EventsPath
        $env:POKEMONRED_DIR = $GamePath
        $env:POKEMONRED_ANKI_ADDONS = $AddonsPath
        $env:POKEMONRED_NO_ANKIRED = ''
        $env:USERPROFILE = $CaseRoot
        $env:APPDATA = $AppData
        $env:LOCALAPPDATA = $LocalAppData
        $env:TEMP = $TempPath
        $env:TMP = $TempPath
        $env:TMPDIR = $TempPath

        $Output = & $script:PowerShellExe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $HarnessPath 2>&1
        $ExitCode = $LASTEXITCODE
        $Events = if (Test-Path -LiteralPath $EventsPath) { @(Get-Content -LiteralPath $EventsPath) } else { @() }
        return [pscustomobject]@{
            Name = $Name
            ExitCode = $ExitCode
            Output = ($Output | Out-String)
            Events = $Events
            TempBefore = $TempBefore
            TempAfter = Get-TreeSnapshot $TempPath
        }
    } finally {
        foreach ($EnvName in $Names) { [Environment]::SetEnvironmentVariable($EnvName, $Old[$EnvName], 'Process') }
    }
}

$InstallerPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'Install-PokemonRed.cmd'
$InstallerText = [IO.File]::ReadAllText($InstallerPath)
$TermsPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'TERMS.md'
$Terms = [IO.File]::ReadAllText($TermsPath).Trim().Replace("`r", '')
Assert-True ($Terms.Length -gt 0 -and $InstallerText.Replace("`r", '').Contains($Terms)) 'The installer notice must match TERMS.md.'
$Tokens = $null
$ParseErrors = $null
[System.Management.Automation.Language.Parser]::ParseInput($InstallerText, [ref]$Tokens, [ref]$ParseErrors) | Out-Null
if ($ParseErrors.Count -gt 0) {
    throw "Installer did not parse cleanly: $($ParseErrors[0].Message)"
}

$UrlMatch = [regex]::Match($InstallerText, 'https://github\.com/[^''"\s]+/AnkiRed\.ankiaddon', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
Assert-True $UrlMatch.Success 'Installer must contain a pinned AnkiRed release URL.'
$PinnedUrl = $UrlMatch.Value
Assert-True (-not ($InstallerText -match 'POKEMONRED_ANKIRED_URL')) 'Installer must not allow replacing the pinned package URL through the environment.'
$HashMatch = [regex]::Match($InstallerText, '\$AnkiRedSha256\s*=\s*["'']([A-Fa-f0-9]{64})["'']', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
Assert-True $HashMatch.Success 'Installer must contain a fixed 64-character AnkiRed SHA-256 checksum.'
$PinnedHash = $HashMatch.Groups[1].Value.ToUpperInvariant()

$HarnessPath = Join-Path ([IO.Path]::GetTempPath()) ('pokemonred-installer-harness-' + [guid]::NewGuid().ToString('N') + '.ps1')
$Harness = @'
$ErrorActionPreference = 'Stop'
$script:ResponseIndex = 0
$script:Responses = @($env:POKEMONRED_TEST_RESPONSES -split "`r?`n")
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding -ArgumentList $false

function Add-TestEvent([string]$Event) {
    [IO.File]::AppendAllText($env:POKEMONRED_TEST_EVENTS, $Event + [Environment]::NewLine, $script:Utf8NoBom)
}

function Read-Host {
    [CmdletBinding()]
    param([string]$Prompt, [switch]$AsSecureString)
    Add-TestEvent ('PROMPT|' + $Prompt)
    if ($script:ResponseIndex -ge $script:Responses.Count) { throw 'Offline harness ran out of prompt responses.' }
    $Answer = $script:Responses[$script:ResponseIndex]
    $script:ResponseIndex++
    return $Answer
}

function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$OutFile, [switch]$UseBasicParsing)
    Add-TestEvent ('DOWNLOAD|' + $Uri)
    if ($Uri -cne $env:POKEMONRED_TEST_URL) { throw 'Offline harness rejected an unexpected URL.' }
    if (-not $OutFile) { throw 'Offline harness received a download without an output file.' }
    [IO.File]::Copy($env:POKEMONRED_TEST_PACKAGE, $OutFile, $true)
}

function Get-FileHash {
    [CmdletBinding()]
    param([string]$Path, [string]$LiteralPath, [string]$Algorithm = 'SHA256')
    Add-TestEvent ('HASH|' + $Algorithm)
    [pscustomobject]@{ Algorithm = $Algorithm; Hash = $env:POKEMONRED_TEST_HASH_RESULT }
}

function Expand-Archive {
    [CmdletBinding()]
    param([string]$Path, [string]$LiteralPath, [string]$DestinationPath, [switch]$Force)
    Add-TestEvent 'EXPAND'
    Microsoft.PowerShell.Archive\Expand-Archive @PSBoundParameters
}

function Get-Process {
    [CmdletBinding()]
    param([string[]]$Name, [int[]]$Id)
    if ($Name -contains 'anki') { return @() }
    Microsoft.PowerShell.Management\Get-Process @PSBoundParameters
}

$InstallerText = [IO.File]::ReadAllText($env:POKEMONRED_TEST_INSTALLER)
try {
    & ([scriptblock]::Create($InstallerText))
} catch {
    [Console]::Out.WriteLine('OFFLINE INSTALLER ERROR: ' + $_.Exception.Message)
    exit 1
}
'@
[IO.File]::WriteAllText($HarnessPath, $Harness, (New-Object System.Text.UTF8Encoding -ArgumentList $false))

$TempBase = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$script:RunRoot = Join-Path $TempBase ('pokemonred-installer-regression-' + [guid]::NewGuid().ToString('N'))
$script:RunRoot = [IO.Path]::GetFullPath($script:RunRoot)
if (-not $script:RunRoot.StartsWith($TempBase, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Refusing to use a test directory outside temp: $script:RunRoot"
}
New-Item -ItemType Directory -Path $script:RunRoot | Out-Null

try {
    if ($PSVersionTable.PSEdition -eq 'Core') { $script:PowerShellExe = Join-Path $PSHOME 'pwsh.exe' }
    else { $script:PowerShellExe = Join-Path $PSHOME 'powershell.exe' }
    Assert-True (Test-Path -LiteralPath $script:PowerShellExe -PathType Leaf) 'Could not locate the current PowerShell executable for the offline harness.'

    # Declining the explicit YES prompt must not download or touch the source/add-on trees.
    $RefusalGame = Join-Path $script:RunRoot 'refusal-game'
    New-SyntheticGame $RefusalGame
    $RefusalAddons = Join-Path $script:RunRoot 'refusal-addons'
    $RefusalGameBefore = Get-TreeSnapshot $RefusalGame
    $Refusal = Run-InstallerCase 'refusal' $InstallerPath $HarnessPath (Join-Path $script:RunRoot 'unused.zip') $RefusalGame $RefusalAddons "nO" $PinnedHash
    Assert-Equal '0' ([string]$Refusal.ExitCode) "Refusing the terms must exit cleanly. $($Refusal.Output)"
    Assert-True (@($Refusal.Events | Where-Object { $_ -like 'PROMPT|*' }).Count -eq 1) 'Refusal should reach one confirmation prompt.'
    Assert-True (@($Refusal.Events | Where-Object { $_ -like 'DOWNLOAD|*' -or $_ -like 'HASH|*' -or $_ -eq 'EXPAND' }).Count -eq 0) 'Refusal must not download, check a package, or extract it.'
    Assert-Equal $RefusalGameBefore (Get-TreeSnapshot $RefusalGame) 'Refusal must leave the selected source folder unchanged.'
    Assert-Equal '<missing>' (Get-TreeSnapshot $RefusalAddons) 'Refusal must not create the add-on folder.'
    Assert-Equal $Refusal.TempBefore $Refusal.TempAfter 'Refusal must preserve the temp root without creating or deleting files.'

    # An invalid configured folder must lead to local-folder selection and reject an invalid selection.
    $InvalidDefault = Join-Path $script:RunRoot 'invalid-default'
    New-SyntheticGame $InvalidDefault -Invalid
    $InvalidAddons = Join-Path $script:RunRoot 'invalid-addons'
    $InvalidBefore = Get-TreeSnapshot $InvalidDefault
    $Invalid = Run-InstallerCase 'invalid-folder' $InstallerPath $HarnessPath (Join-Path $script:RunRoot 'unused.zip') $InvalidDefault $InvalidAddons $InvalidDefault $PinnedHash
    Assert-True ($Invalid.ExitCode -ne 0) 'An invalid selected game folder must be rejected.'
    Assert-True (@($Invalid.Events | Where-Object { $_ -like 'PROMPT|*' }).Count -ge 1) 'An invalid configured folder should prompt for a local folder.'
    Assert-True (@($Invalid.Events | Where-Object { $_ -like 'PROMPT|*YES*' }).Count -eq 0) 'An invalid folder must be rejected before the install confirmation.'
    Assert-True (@($Invalid.Events | Where-Object { $_ -like 'DOWNLOAD|*' -or $_ -like 'HASH|*' -or $_ -eq 'EXPAND' }).Count -eq 0) 'An invalid folder must not start a download.'
    Assert-Equal $InvalidBefore (Get-TreeSnapshot $InvalidDefault) 'Folder validation must leave the selected source folder unchanged.'
    Assert-Equal '<missing>' (Get-TreeSnapshot $InvalidAddons) 'Folder validation must not create the add-on folder.'
    Assert-Equal $Invalid.TempBefore $Invalid.TempAfter 'Folder validation must preserve the temp root.'

    # A checksum mismatch must stop before extraction and add-on installation.
    $MismatchGame = Join-Path $script:RunRoot 'mismatch-game'
    New-SyntheticGame $MismatchGame
    $MismatchAddons = Join-Path $script:RunRoot 'mismatch-addons'
    $MismatchGameBefore = Get-TreeSnapshot $MismatchGame
    $FakePackage = New-FakeAddonArchive $script:RunRoot
    $Mismatch = Run-InstallerCase 'checksum-mismatch' $InstallerPath $HarnessPath $FakePackage $MismatchGame $MismatchAddons 'YES' ('0' * 64)
    Assert-True ($Mismatch.ExitCode -ne 0) 'A mismatched package checksum must fail.'
    Assert-True (@($Mismatch.Events | Where-Object { $_ -eq ('DOWNLOAD|' + $PinnedUrl) }).Count -eq 1) 'Checksum test should make one stubbed request to the pinned URL.'
    Assert-True (@($Mismatch.Events | Where-Object { $_ -eq 'HASH|SHA256' }).Count -eq 1) 'Checksum test should check the downloaded package with SHA-256.'
    Assert-True (@($Mismatch.Events | Where-Object { $_ -eq 'EXPAND' }).Count -eq 0) 'A mismatched package must not be extracted.'
    Assert-Equal $MismatchGameBefore (Get-TreeSnapshot $MismatchGame) 'Checksum failure must leave the source folder unchanged.'
    Assert-Equal '<missing>' (Get-TreeSnapshot $MismatchAddons) 'Checksum failure must not create the add-on folder.'
    Assert-Equal $Mismatch.TempBefore $Mismatch.TempAfter 'Checksum failure must preserve the temp root and remove only installer work files.'

    # The happy path uses only a synthetic zip and a stubbed checksum/network boundary.
    $HappyGame = Join-Path $script:RunRoot 'happy-game'
    New-SyntheticGame $HappyGame
    $HappyAddons = Join-Path $script:RunRoot 'happy-addons'
    $HappyGameBefore = Get-TreeSnapshot $HappyGame
    $HappyInvalidDefault = Join-Path $script:RunRoot 'happy-invalid-default'
    New-SyntheticGame $HappyInvalidDefault -Invalid
    $SelectedGameAndYes = $HappyGame + [Environment]::NewLine + 'YES'
    $Happy = Run-InstallerCase 'happy-path' $InstallerPath $HarnessPath $FakePackage $HappyInvalidDefault $HappyAddons $SelectedGameAndYes $PinnedHash
    Assert-Equal '0' ([string]$Happy.ExitCode) "Synthetic AnkiRed install should succeed. $($Happy.Output)"
    Assert-True (@($Happy.Events | Where-Object { $_ -eq ('DOWNLOAD|' + $PinnedUrl) }).Count -eq 1) 'Happy path should request only the pinned package URL.'
    Assert-True (@($Happy.Events | Where-Object { $_ -eq 'EXPAND' }).Count -eq 1) 'Happy path should extract the verified synthetic package once.'
    Assert-True (Test-Path -LiteralPath (Join-Path $HappyAddons 'ankired\__init__.py') -PathType Leaf) 'Happy path should install the synthetic AnkiRed package.'
    Assert-Equal "# offline synthetic add-on`n" ([IO.File]::ReadAllText((Join-Path $HappyAddons 'ankired\__init__.py'))) 'Happy path should install the expected package contents.'
    Assert-Equal $HappyGameBefore (Get-TreeSnapshot $HappyGame) 'Installing AnkiRed must not change the game source folder.'
    Assert-Equal $Happy.TempBefore $Happy.TempAfter 'Happy path should remove its work files and preserve the caller temp root.'

    Write-Output 'PASS: refusal safety, game-folder validation, checksum rejection, and offline synthetic install.'
    $global:LASTEXITCODE = 0
} finally {
    if (Test-Path -LiteralPath $script:RunRoot) {
        $ResolvedRoot = [IO.Path]::GetFullPath($script:RunRoot)
        if (-not $ResolvedRoot.StartsWith($TempBase, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to clean a test directory outside temp: $ResolvedRoot"
        }
        Remove-Item -LiteralPath $ResolvedRoot -Recurse -Force
    }
    if (Test-Path -LiteralPath $HarnessPath) { Remove-Item -LiteralPath $HarnessPath -Force }
}
