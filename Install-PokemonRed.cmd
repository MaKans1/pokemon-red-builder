<# : batch launcher (cmd runs these lines; PowerShell reads them as a comment)
@echo off
setlocal
set "POKEMONRED_SELF=%~f0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create([IO.File]::ReadAllText($env:POKEMONRED_SELF)))"
set "RC=%ERRORLEVEL%"
echo.
pause
exit /b %RC%
: end of batch launcher #>

# Install-PokemonRed
# Install or update AnkiRed for an existing Pokemon Red game folder.
# The game folder is checked locally and is left unchanged.
#
# Double-click this file or run it from PowerShell.
# Optional settings: POKEMONRED_DIR and POKEMONRED_ANKI_ADDONS.


& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    # Fixed AnkiRed release and checksum.
    $AnkiRedUrl = 'https://github.com/MaKans1/pokemon-red-builder/releases/download/v1.3/AnkiRed.ankiaddon'
    $AnkiRedSha256 = 'FF91DF3F669F9658C41D31A0875F94F5AA63488E9C841B9257B3C72AFB1A75A1'

    if ($env:POKEMONRED_NO_ANKIRED) {
        throw 'POKEMONRED_NO_ANKIRED is no longer supported. Remove it; this installer installs only AnkiRed and does not build or change the game.'
    }
    function Say([string]$Message) { Write-Host "==> $Message" -ForegroundColor Cyan }
    function Get-Download([string]$Url, [string]$Path) { Invoke-WebRequest -Uri $Url -OutFile $Path -UseBasicParsing }


    function Get-FullPathOrNull([string]$Path) {
        if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
        $CleanPath = $Path.Trim()
        if ($CleanPath.Length -ge 2 -and $CleanPath[0] -eq '"' -and $CleanPath[$CleanPath.Length - 1] -eq '"') {
            $CleanPath = $CleanPath.Substring(1, $CleanPath.Length - 2)
        }
        try { return [IO.Path]::GetFullPath($CleanPath) } catch { return $null }
    }

    function Test-GameFolder([string]$Path) {
        if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
        foreach ($FileName in @('pokered.gbc', 'pokered.sym', 'charmap.asm')) {
            $FilePath = Join-Path $Path $FileName
            $FileItem = Get-Item -LiteralPath $FilePath -Force -ErrorAction SilentlyContinue
            if (-not $FileItem -or $FileItem.PSIsContainer -or $FileItem.Length -le 0) { return $false }
        }
        foreach ($DirectoryName in @('data\maps', 'maps', 'scripts', 'constants', 'engine', 'gfx\blocksets')) {
            if (-not (Test-Path -LiteralPath (Join-Path $Path $DirectoryName) -PathType Container)) { return $false }
        }
        return $true
    }

    function Test-PathWithin([string]$Path, [string]$Parent) {
        $PathFull = [IO.Path]::GetFullPath($Path)
        $ParentFull = [IO.Path]::GetFullPath($Parent)
        if ([string]::Equals($PathFull, $ParentFull, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        if (-not ($ParentFull.EndsWith('\') -or $ParentFull.EndsWith('/'))) { $ParentFull += [IO.Path]::DirectorySeparatorChar }
        return $PathFull.StartsWith($ParentFull, [StringComparison]::OrdinalIgnoreCase)
    }

    function Test-PathsOverlap([string]$PathA, [string]$PathB) {
        return (Test-PathWithin -Path $PathA -Parent $PathB) -or (Test-PathWithin -Path $PathB -Parent $PathA)
    }

    function Assert-NoReparsePointInPath([string]$Path) {
        $FullPath = [IO.Path]::GetFullPath($Path)
        $Root = [IO.Path]::GetPathRoot($FullPath)
        $Current = $Root
        $Relative = $FullPath.Substring($Root.Length)
        foreach ($Part in ($Relative -split '[\\/]' | Where-Object { $_ })) {
            $Current = Join-Path $Current $Part
            $Entry = Get-Item -LiteralPath $Current -Force -ErrorAction SilentlyContinue
            if ($Entry -and (($Entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)) {
                throw "Refusing a path that contains a symbolic link or junction: $Current"
            }
        }
    }

    $ConfiguredGameDir = if ($env:POKEMONRED_DIR) { $env:POKEMONRED_DIR } else { Join-Path $env:USERPROFILE 'PokemonRed' }
    $GameDir = Get-FullPathOrNull $ConfiguredGameDir
    if (-not $GameDir -or -not (Test-GameFolder $GameDir)) {
        Write-Host "The configured folder is missing required local game files: $ConfiguredGameDir" -ForegroundColor Yellow
        $EnteredGameDir = Read-Host 'Enter the path to your existing game folder'
        $GameDir = Get-FullPathOrNull $EnteredGameDir
        if (-not $GameDir -or -not (Test-GameFolder $GameDir)) {
            throw 'The selected folder is not a valid existing game folder. No download or install was started.'
        }
    }

    if ($env:POKEMONRED_ANKI_ADDONS) {
        $Addons = Get-FullPathOrNull $env:POKEMONRED_ANKI_ADDONS
    } else {
        $AppData = $env:APPDATA
        if ([string]::IsNullOrWhiteSpace($AppData)) { $AppData = [Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData) }
        $Addons = Get-FullPathOrNull (Join-Path $AppData 'Anki2\addons21')
    }
    if (-not $Addons) { throw 'Could not determine a valid Anki add-ons folder. Set POKEMONRED_ANKI_ADDONS and run again.' }

    $LocalAppData = $env:LOCALAPPDATA
    if ([string]::IsNullOrWhiteSpace($LocalAppData)) {
        $LocalAppData = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
    }
    if ([string]::IsNullOrWhiteSpace($LocalAppData)) { throw 'Could not determine the local application data folder for the AnkiRed backup.' }
    $BackupRoot = [IO.Path]::GetFullPath((Join-Path $LocalAppData 'AnkiRed\backups'))
    $TempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())

    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $WantAnkiRed = $true
    $InstallDir = $GameDir
    $AnkiThere = Test-Path -LiteralPath (Split-Path $Addons)
    Assert-NoReparsePointInPath $GameDir
    foreach ($WritePath in @($Addons, $BackupRoot, $TempRoot)) {
        Assert-NoReparsePointInPath $WritePath
        if (Test-PathsOverlap -PathA $WritePath -PathB $GameDir) {
            throw "The selected game folder overlaps a location this installer may write to: $WritePath. Choose separate folders and run again."
        }
    }
    if (Test-PathsOverlap -PathA $Addons -PathB $BackupRoot) {
        throw 'The Anki add-ons folder and AnkiRed backup folder overlap. Choose a different POKEMONRED_ANKI_ADDONS path.'
    }

    # ---- 8. AnkiRed, the Anki add-on (it finds this game folder by itself) ----
    if ($WantAnkiRed) {
        $Work = Join-Path ([IO.Path]::GetTempPath()) ('ankired-setup-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $Work | Out-Null
        try {
            Say 'Downloading AnkiRed'
            $Pkg = Join-Path $Work 'AnkiRed.zip'
            Get-Download $AnkiRedUrl $Pkg
            $Hash = (Get-FileHash -LiteralPath $Pkg -Algorithm SHA256).Hash
            if ($Hash -ne $AnkiRedSha256) { throw "The AnkiRed download does not match its expected checksum ($Hash). Stopping." }
            $New = Join-Path $Work 'ankired'
            Expand-Archive -LiteralPath $Pkg -DestinationPath $New
            if (-not (Test-Path -LiteralPath (Join-Path $New '__init__.py'))) { throw 'The AnkiRed download is not an Anki add-on.' }

            if (Get-Process -Name anki -ErrorAction SilentlyContinue) {
                Say 'Anki is open. Close it to finish installing AnkiRed (this window waits)'
                while (Get-Process -Name anki -ErrorAction SilentlyContinue) { Start-Sleep -Seconds 2 }
            }
            $Dest = Join-Path $Addons 'ankired'
            if (Test-Path -LiteralPath $Dest) {
                # an update: the old add-on code goes to a backup zip; saves and settings (user_files) stay
                $BackupDir = Join-Path $env:LOCALAPPDATA 'AnkiRed\backups'
                New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
                $Old = @(Get-ChildItem -LiteralPath $Dest -Force | Where-Object { $_.Name -notin @('user_files', 'meta.json') })
                if ($Old.Count) {
                    $Zip = Join-Path $BackupDir ('ankired-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.zip')
                    Compress-Archive -LiteralPath $Old.FullName -DestinationPath $Zip
                    $Old | Remove-Item -Recurse -Force
                    Say "Updating AnkiRed (the previous version is in $Zip)"
                }
            } else {
                New-Item -ItemType Directory -Force -Path $Dest | Out-Null
            }
            Get-ChildItem -LiteralPath $New -Force | Where-Object { $_.Name -ne 'manifest.json' } | Copy-Item -Destination $Dest -Recurse -Force
            $Meta = Join-Path $Dest 'meta.json'
            if (-not (Test-Path -LiteralPath $Meta)) { [IO.File]::WriteAllText($Meta, '{"name": "AnkiRed"}', (New-Object Text.UTF8Encoding $false)) }
            # where the game is: AnkiRed looks in %USERPROFILE%\PokemonRed and POKEMONRED_DIR on its own, but a
            # folder chosen just for this run wouldn't be found later, so a new install is told
            $UserFiles = Join-Path $Dest 'user_files'
            $Settings = Join-Path $UserFiles 'settings.json'
            if (-not (Test-Path -LiteralPath $Settings)) {
                New-Item -ItemType Directory -Force -Path $UserFiles | Out-Null
                $Json = @{ game_folder = $InstallDir } | ConvertTo-Json
                [IO.File]::WriteAllText($Settings, $Json, (New-Object Text.UTF8Encoding $false))
            }
            Say "AnkiRed installed in $Dest"
        } finally {
            if (Test-Path -LiteralPath $Work) { Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    Write-Host ''
    Write-Host 'Done.' -ForegroundColor Green
    Write-Host "  Game   : $InstallDir (unchanged)"
    Write-Host "  AnkiRed: $(Join-Path $Addons 'ankired')"
    if (-not $AnkiThere) { Write-Host '  Anki is not installed yet: get it from https://apps.ankiweb.net (AnkiRed is ready for it).' }
    Write-Host '  Start Anki and review: AnkiRed opens with your reviews (or Tools > AnkiRed).'
}
