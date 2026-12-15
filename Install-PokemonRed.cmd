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

& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    # Fixed AnkiRed release and checksum. The download URL cannot be overridden.
    $AnkiRedUrl = 'https://github.com/MaKans1/pokemon-red-builder/releases/download/v1.3/AnkiRed.ankiaddon'
    $AnkiRedSha256 = 'FF91DF3F669F9658C41D31A0875F94F5AA63488E9C841B9257B3C72AFB1A75A1'

    if ($env:POKEMONRED_NO_ANKIRED) {
        throw 'POKEMONRED_NO_ANKIRED is no longer supported. Remove it; this installer installs only AnkiRed and does not build or change the game.'
    }
    function Update-AnkiRedAddon {
        param(
            [Parameter(Mandatory = $true)][string]$SourceDir,
            [Parameter(Mandatory = $true)][string]$AddonsDir,
            [Parameter(Mandatory = $true)][string]$GameDir,
            [string]$BackupRoot
        )

        $SourceDir = [IO.Path]::GetFullPath($SourceDir)
        $AddonsDir = [IO.Path]::GetFullPath($AddonsDir)
        $GameDir = [IO.Path]::GetFullPath($GameDir)
        if (-not $BackupRoot) {
            $LocalAppData = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
            if (-not $LocalAppData) { throw 'Could not find the local application data folder for the AnkiRed backup.' }
            $BackupRoot = Join-Path $LocalAppData 'AnkiRed\backups'
        }
        $BackupRoot = [IO.Path]::GetFullPath($BackupRoot)

        if (-not (Test-Path -LiteralPath $SourceDir -PathType Container)) { throw "The extracted AnkiRed folder is missing: $SourceDir" }
        if (-not (Test-Path -LiteralPath (Join-Path $SourceDir '__init__.py') -PathType Leaf)) { throw 'The AnkiRed download is not an Anki add-on.' }

        $AddonsPrefix = $AddonsDir.TrimEnd([char[]]@('\', '/')) + '\'
        $BackupPrefix = $BackupRoot.TrimEnd([char[]]@('\', '/')) + '\'
        if ($BackupRoot.Equals($AddonsDir, [StringComparison]::OrdinalIgnoreCase) -or
            $BackupRoot.StartsWith($AddonsPrefix, [StringComparison]::OrdinalIgnoreCase) -or
            $AddonsDir.StartsWith($BackupPrefix, [StringComparison]::OrdinalIgnoreCase)) {
            throw 'The AnkiRed backup folder must be separate from the Anki add-ons folder.'
        }

        $null = [IO.Directory]::CreateDirectory($AddonsDir)
        $RoboCopy = Join-Path $env:SystemRoot 'System32\robocopy.exe'
        if (-not (Test-Path -LiteralPath $RoboCopy -PathType Leaf)) { throw 'Windows robocopy.exe is required to preserve hidden files and links during the AnkiRed update.' }

        $Dest = Join-Path $AddonsDir 'ankired'
        $LockPath = Join-Path $AddonsDir '.ankired-update.lock'
        $LockStream = $null
        while (-not $LockStream) {
            try {
                $LockStream = [IO.File]::Open($LockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
            } catch [IO.IOException] {
                $LockCode = $_.Exception.HResult -band 65535
                if (($LockCode -ne 32) -and ($LockCode -ne 33)) { throw }
                Write-Host 'Another AnkiRed update is running; waiting for it to finish.' -ForegroundColor Yellow
                Start-Sleep -Seconds 2
            }
        }

        $StageRoot = $null
        $BackupPath = $null
        $BackupCreated = $false
        $BackupReady = $false
        $HadOld = $false
        $OldMoved = $false
        $NewMoved = $false
        $UpdateCommitted = $false

        $RemoveTree = {
            param([string]$ItemPath)
            $Entry = Get-Item -LiteralPath $ItemPath -Force -ErrorAction SilentlyContinue
            if (-not $Entry) { return }
            if (($Entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                if ($Entry.PSIsContainer) { [IO.Directory]::Delete($ItemPath, $false) }
                else { [IO.File]::Delete($ItemPath) }
                return
            }
            if ($Entry.PSIsContainer) {
                foreach ($Child in (Get-ChildItem -LiteralPath $ItemPath -Force -ErrorAction Stop)) {
                    & $RemoveTree $Child.FullName
                }
            }
            Remove-Item -LiteralPath $ItemPath -Force -ErrorAction Stop
        }

        try {
            if (Get-Process -Name anki -ErrorAction SilentlyContinue) {
                Write-Host 'Anki is open. Close it to finish installing AnkiRed (this window waits).' -ForegroundColor Cyan
                while (Get-Process -Name anki -ErrorAction SilentlyContinue) { Start-Sleep -Seconds 2 }
            }

            $AddonEntries = @(Get-ChildItem -LiteralPath $AddonsDir -Force -ErrorAction Stop)
            $OldEntry = $null
            foreach ($AddonEntry in $AddonEntries) { if ($AddonEntry.Name -ieq 'ankired') { $OldEntry = $AddonEntry; break } }
            if ($OldEntry) {
                if (($OldEntry.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Refusing to replace $Dest because it is a symbolic link or junction." }
                if (-not $OldEntry.PSIsContainer) { throw "Refusing to replace $Dest because it is not a folder." }
                $HadOld = $true
            }
            $OldEntries = @()
            if ($HadOld) { $OldEntries = @(Get-ChildItem -LiteralPath $Dest -Force -ErrorAction Stop) }

            $StageRoot = Join-Path $AddonsDir ('.ankired-update-' + [guid]::NewGuid().ToString('N'))
            if (Test-Path -LiteralPath $StageRoot) { throw "The AnkiRed staging folder already exists: $StageRoot" }
            $null = [IO.Directory]::CreateDirectory($StageRoot)
            [IO.File]::SetAttributes($StageRoot, ([IO.File]::GetAttributes($StageRoot) -bor [IO.FileAttributes]::Hidden))
            $NewDir = Join-Path $StageRoot 'new'
            $OldSlot = Join-Path $StageRoot 'old'
            $FailedSlot = Join-Path $StageRoot 'failed-new'
            $null = [IO.Directory]::CreateDirectory($NewDir)

            & $RoboCopy $SourceDir $NewDir '/E' '/COPY:DAT' '/DCOPY:DAT' '/R:2' '/W:1' '/SL' '/SJ' | Out-Null
            $CopyCode = $LASTEXITCODE
            if ($CopyCode -ge 8) { throw "Copying the new AnkiRed files into staging failed (robocopy exit code $CopyCode)." }
            $PackageManifest = Join-Path $NewDir 'manifest.json'
            if (Get-Item -LiteralPath $PackageManifest -Force -ErrorAction SilentlyContinue) { & $RemoveTree $PackageManifest }
            if (-not (Test-Path -LiteralPath (Join-Path $NewDir '__init__.py') -PathType Leaf)) { throw 'The staged AnkiRed folder is incomplete.' }
            $PackageUserFiles = Get-Item -LiteralPath (Join-Path $NewDir 'user_files') -Force -ErrorAction SilentlyContinue
            if ($PackageUserFiles -and ((($PackageUserFiles.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) -or -not $PackageUserFiles.PSIsContainer)) {
                throw 'The AnkiRed package has an unsafe user_files entry; stopping before changing the installed add-on.'
            }
            $PackageMeta = Get-Item -LiteralPath (Join-Path $NewDir 'meta.json') -Force -ErrorAction SilentlyContinue
            if ($PackageMeta -and ((($PackageMeta.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) -or $PackageMeta.PSIsContainer)) {
                throw 'The AnkiRed package has an unsafe meta.json entry; stopping before changing the installed add-on.'
            }

            if ($HadOld) {
                foreach ($DataName in @('user_files', 'meta.json')) {
                    $OldData = $null
                    foreach ($OldEntry in $OldEntries) { if ($OldEntry.Name -ieq $DataName) { $OldData = $OldEntry; break } }
                    if ($OldData) {
                        $OldDataPath = Join-Path $Dest $DataName
                        $StagedData = Join-Path $NewDir $DataName
                        if (($OldData.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Refusing to replace AnkiRed because $OldDataPath is a symbolic link or junction." }
                        if (($DataName -eq 'user_files') -and -not $OldData.PSIsContainer) { throw "Refusing to replace AnkiRed because $OldDataPath is not a folder." }
                        if (($DataName -eq 'meta.json') -and $OldData.PSIsContainer) { throw "Refusing to replace AnkiRed because $OldDataPath is not a file." }
                        if (Get-Item -LiteralPath $StagedData -Force -ErrorAction SilentlyContinue) { & $RemoveTree $StagedData }
                        if ($DataName -eq 'user_files') {
                            & $RoboCopy $OldDataPath $StagedData '/E' '/COPY:DAT' '/DCOPY:DAT' '/R:2' '/W:1' '/SL' '/SJ' | Out-Null
                        } else {
                            & $RoboCopy $Dest $NewDir $DataName '/COPY:DAT' '/R:2' '/W:1' '/SL' '/SJ' | Out-Null
                        }
                        $CopyCode = $LASTEXITCODE
                        if ($CopyCode -ge 8) { throw "Preserving AnkiRed $DataName failed (robocopy exit code $CopyCode)." }
                    }
                }
            }

            $MetaPath = Join-Path $NewDir 'meta.json'
            if (-not (Get-Item -LiteralPath $MetaPath -Force -ErrorAction SilentlyContinue)) {
                [IO.File]::WriteAllText($MetaPath, '{"name": "AnkiRed"}', (New-Object Text.UTF8Encoding $false))
            }
            $UserFiles = Join-Path $NewDir 'user_files'
            $Settings = Join-Path $UserFiles 'settings.json'
            if (-not (Get-Item -LiteralPath $Settings -Force -ErrorAction SilentlyContinue)) {
                $UserFilesEntry = Get-Item -LiteralPath $UserFiles -Force -ErrorAction SilentlyContinue
                if ($UserFilesEntry -and -not $UserFilesEntry.PSIsContainer) { throw "Cannot create AnkiRed settings because $UserFiles is not a folder." }
                if ($UserFilesEntry -and (($UserFilesEntry.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)) { throw "Cannot create AnkiRed settings safely because $UserFiles is a symbolic link or junction." }
                if (-not $UserFilesEntry) { $null = [IO.Directory]::CreateDirectory($UserFiles) }
                $Json = @{ game_folder = $GameDir } | ConvertTo-Json
                [IO.File]::WriteAllText($Settings, $Json, (New-Object Text.UTF8Encoding $false))
            }

            if (Get-Process -Name anki -ErrorAction SilentlyContinue) {
                throw 'Anki was reopened during the update. Close it and run the installer again so the latest save data is copied.'
            }
            if ($HadOld) {
                $null = [IO.Directory]::CreateDirectory($BackupRoot)
                $BackupPath = Join-Path $BackupRoot ('ankired-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N'))
                $null = [IO.Directory]::CreateDirectory($BackupPath)
                $BackupCreated = $true
                & $RoboCopy $Dest $BackupPath '/E' '/COPY:DAT' '/DCOPY:DAT' '/R:2' '/W:1' '/SL' '/SJ' | Out-Null
                $CopyCode = $LASTEXITCODE
                if ($CopyCode -ge 8) { throw "Backing up the existing AnkiRed folder failed (robocopy exit code $CopyCode)." }
                $BackupReady = $true
                Write-Host "Previous AnkiRed files backed up to $BackupPath" -ForegroundColor Cyan
            }

            try {
                if (Get-Process -Name anki -ErrorAction SilentlyContinue) {
                    throw 'Anki was reopened during the update. Close it and run the installer again so the latest save data is copied.'
                }
                if ($HadOld) {
                    $null = Move-Item -LiteralPath $Dest -Destination $OldSlot -ErrorAction Stop
                    $OldMoved = $true
                } else {
                    $CurrentEntries = @(Get-ChildItem -LiteralPath $AddonsDir -Force -ErrorAction Stop)
                    foreach ($CurrentEntry in $CurrentEntries) {
                        if ($CurrentEntry.Name -ieq 'ankired') { throw "The AnkiRed folder appeared during the update; stopping to protect it: $Dest" }
                    }
                }
                $null = Move-Item -LiteralPath $NewDir -Destination $Dest -ErrorAction Stop
                $NewMoved = $true
                if (-not (Test-Path -LiteralPath (Join-Path $Dest '__init__.py') -PathType Leaf)) { throw 'The staged AnkiRed folder is incomplete after promotion.' }
                $UpdateCommitted = $true
            } catch {
                $InstallError = $_
                $RollbackError = $null
                try {
                    if ($NewMoved -and (Get-Item -LiteralPath $Dest -Force -ErrorAction SilentlyContinue)) {
                        $null = Move-Item -LiteralPath $Dest -Destination $FailedSlot -ErrorAction Stop
                        $NewMoved = $false
                    }
                    if ($OldMoved -and (Get-Item -LiteralPath $OldSlot -Force -ErrorAction SilentlyContinue)) {
                        $null = Move-Item -LiteralPath $OldSlot -Destination $Dest -ErrorAction Stop
                        $OldMoved = $false
                    }
                } catch {
                    $RollbackError = $_.Exception.Message
                }
                if ($RollbackError) {
                    throw "AnkiRed update failed ($($InstallError.Exception.Message)); rollback also failed ($RollbackError). The previous files are preserved in $BackupPath and $OldSlot."
                }
                throw $InstallError
            }

            [pscustomobject]@{ Destination = $Dest; BackupPath = $BackupPath }
        } finally {
            if ($BackupCreated -and -not $BackupReady -and $BackupPath) {
                try { & $RemoveTree $BackupPath } catch { Write-Warning "Could not remove the incomplete AnkiRed backup at ${BackupPath}: $($_.Exception.Message)" }
            }
            if ($StageRoot -and (Get-Item -LiteralPath $StageRoot -Force -ErrorAction SilentlyContinue)) {
                if ($UpdateCommitted -or -not $OldMoved) {
                    try { & $RemoveTree $StageRoot } catch { Write-Warning "Could not remove AnkiRed staging folder ${StageRoot}: $($_.Exception.Message)" }
                } else {
                    Write-Warning "Rollback was incomplete. Staging files were left at $StageRoot."
                }
            }
            if ($LockStream) { $LockStream.Dispose() }
        }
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

    $Notice = @'
AnkiRed installer notice

Responsibility and permissions

You are responsible for making sure you have permission to use the files you supply and for following applicable law and third-party terms. The installer does not supply game files.

No affiliation or license

This independent project is not affiliated with or endorsed by Nintendo, Creatures, Game Freak, The Pokemon Company, or Anki. This notice grants no rights to games, third-party materials, or trademarks.

Warranty and liability

To the extent permitted by law, the authors and contributors provide this installer "AS IS" without warranties, including merchantability, fitness for a particular purpose, and noninfringement. To that same extent, they disclaim liability for losses arising from use of the installer, including data loss and indirect or consequential damages. Nothing here limits rights or liabilities that cannot legally be waived.

Back up your files before installing or updating. Review the paths below before continuing.
'@
    Write-Host ''
    Write-Host $Notice
    Write-Host ''
    Write-Host "Existing game folder : $GameDir"
    Write-Host "AnkiRed add-on       : $(Join-Path $Addons 'ankired')"
    Write-Host "Backup folder        : $BackupRoot"
    Write-Host 'This installs or updates only the AnkiRed add-on. The game folder will not be changed.'
    Write-Host ''
    $Consent = Read-Host 'Type YES to accept the terms above and install AnkiRed, or press Enter to cancel'
    if (-not [string]::Equals($Consent, 'YES', [StringComparison]::OrdinalIgnoreCase)) {
        Write-Host 'Cancelled. No download or file changes were made.' -ForegroundColor Yellow
        return
    }

    $Work = Join-Path $TempRoot ('ankired-setup-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $Work
    try {
        Say 'Downloading the pinned AnkiRed add-on'
        $Pkg = Join-Path $Work 'AnkiRed.zip'
        Get-Download $AnkiRedUrl $Pkg
        $Hash = (Get-FileHash -LiteralPath $Pkg -Algorithm SHA256).Hash
        if ($Hash -ne $AnkiRedSha256) { throw "The AnkiRed download does not match its expected checksum ($Hash). Stopping." }
        $New = Join-Path $Work 'ankired'
        Expand-Archive -LiteralPath $Pkg -DestinationPath $New
        if (-not (Test-Path -LiteralPath (Join-Path $New '__init__.py') -PathType Leaf)) { throw 'The AnkiRed download is not an Anki add-on.' }

        $Update = Update-AnkiRedAddon -SourceDir $New -AddonsDir $Addons -GameDir $GameDir -BackupRoot $BackupRoot
        Say "AnkiRed installed in $($Update.Destination)"
    } finally {
        if (Test-Path -LiteralPath $Work) { Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue }
    }

    Write-Host ''
    Write-Host 'Done. The game folder was not changed.' -ForegroundColor Green
    Write-Host "AnkiRed: $(Join-Path $Addons 'ankired')"
}
