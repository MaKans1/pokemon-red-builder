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
# Builds Pokemon Red (UE) on this PC from the pokered disassembly and leaves a clean
# source folder (no git or GitHub files) that you can play, modify and rebuild.
# Then installs AnkiRed, the Anki add-on that plays this game with your reviews.
# Run it again any time: a finished game folder is kept, and AnkiRed is updated
# (your AnkiRed saves and settings are kept).
#
# Run it by double-clicking this file, or paste this line into PowerShell:
#   irm <raw URL of this file> | iex
#
# Optional settings (set them before running):
#   POKEMONRED_DIR     folder to create      (default: %USERPROFILE%\PokemonRed)
#   POKEMONRED_CYGWIN  Cygwin to use/install (default: C:\cygwin64)
#   POKEMONRED_NO_ANKIRED=1   build the game only, skip AnkiRed
#   POKEMONRED_ANKI_ADDONS    Anki's add-on folder (default: %APPDATA%\Anki2\addons21)

& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    # ---- Pinned inputs: every download is checked before it is used ----
    $Commit      = '1b9540cc49f76626445d2cb5744be1e81c709ca8'
    $SourceUrl   = "https://codeload.github.com/pret/pokered/tar.gz/$Commit"
    $RgbdsUrl    = 'https://github.com/gbdev/rgbds/releases/download/v0.6.1/rgbds-0.6.1-win64.zip'
    $RgbdsSha256 = '3CAE18202A0672152063E49B935DDB9D754F7C2146447BAB8AEC875BE7B866CF'
    $CygSetupUrl = 'https://cygwin.com/setup-x86_64.exe'
    $CygMirror   = 'https://mirrors.kernel.org/sourceware/cygwin/'
    $RomSha1     = 'EA9BCAE617FDF159B045185467AE58B2E4A48B9A'
    $StripNames  = @('.github', '.gitattributes', '.gitignore', 'README.md', 'INSTALL.md')
    $AnkiRedUrl    = if ($env:POKEMONRED_ANKIRED_URL) { $env:POKEMONRED_ANKIRED_URL } else { 'https://github.com/MaKans1/pokemon-red-builder/releases/download/v1.3/AnkiRed.ankiaddon' }
    $AnkiRedSha256 = 'FF91DF3F669F9658C41D31A0875F94F5AA63488E9C841B9257B3C72AFB1A75A1'

    $InstallDir = if ($env:POKEMONRED_DIR) { $env:POKEMONRED_DIR } else { Join-Path $env:USERPROFILE 'PokemonRed' }
    $CygRoot    = if ($env:POKEMONRED_CYGWIN) { $env:POKEMONRED_CYGWIN } else { 'C:\cygwin64' }
    $InstallDir = [IO.Path]::GetFullPath($InstallDir)
    $CygRoot    = [IO.Path]::GetFullPath($CygRoot)
    $WantAnkiRed = -not $env:POKEMONRED_NO_ANKIRED
    $Addons     = if ($env:POKEMONRED_ANKI_ADDONS) { $env:POKEMONRED_ANKI_ADDONS } else { Join-Path $env:APPDATA 'Anki2\addons21' }
    $Addons     = [IO.Path]::GetFullPath($Addons)
    $AnkiThere  = Test-Path -LiteralPath (Split-Path $Addons)

    function Say([string]$Message) { Write-Host "==> $Message" -ForegroundColor Cyan }
    function Get-Download([string]$Url, [string]$Path) { Invoke-WebRequest -Uri $Url -OutFile $Path -UseBasicParsing }

    if (-not [Environment]::Is64BitOperatingSystem) { throw 'This installer needs 64-bit Windows.' }
    # A game folder this installer already finished (retail ROM + symbols + notes) is kept as it is.
    $Rom = Join-Path $InstallDir 'pokered.gbc'
    $AlreadyBuilt = (Test-Path -LiteralPath $Rom) -and (Test-Path -LiteralPath (Join-Path $InstallDir 'pokered.sym')) -and
        (Test-Path -LiteralPath (Join-Path $InstallDir 'BUILD.txt')) -and ((Get-FileHash -LiteralPath $Rom -Algorithm SHA1).Hash -eq $RomSha1)
    if (-not $AlreadyBuilt -and (Test-Path -LiteralPath $InstallDir) -and (Get-ChildItem -LiteralPath $InstallDir -Force | Select-Object -First 1)) {
        throw "$InstallDir already exists and is not empty. Rename or delete it (or set POKEMONRED_DIR to another folder), then run this again."
    }
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    Write-Host ''
    Write-Host 'Pokemon Red builder' -ForegroundColor Green
    Write-Host "  Game folder : $InstallDir"
    Write-Host "  Cygwin      : $CygRoot (make + gcc, installed if missing)"
    Write-Host '  rgbds 0.6.1 : added to Cygwin if missing'
    if ($WantAnkiRed) { Write-Host "  AnkiRed     : the Anki add-on, into $Addons\ankired" }
    Write-Host '  Downloads go to a temporary folder that is deleted at the end.'
    Write-Host ''

  if ($AlreadyBuilt) {
    Say "Pokemon Red is already built in $InstallDir (ROM checked); keeping it"
  } else {
    $CreatedDir = -not (Test-Path -LiteralPath $InstallDir)
    $Succeeded = $false
    $Work = Join-Path ([IO.Path]::GetTempPath()) ('pokemonred-setup-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $Work | Out-Null

    try {
        # ---- 1. Cygwin with make and gcc ----
        $Make = Join-Path $CygRoot 'bin\make.exe'
        $Gcc  = Join-Path $CygRoot 'bin\gcc.exe'
        if ((Test-Path -LiteralPath $Make) -and (Test-Path -LiteralPath $Gcc)) {
            Say "Cygwin with make and gcc found in $CygRoot"
        } else {
            Say 'Downloading the Cygwin installer'
            $Setup = Join-Path $Work 'setup-x86_64.exe'
            Get-Download $CygSetupUrl $Setup
            $Sig = Get-AuthenticodeSignature -LiteralPath $Setup
            if ($Sig.Status -ne 'Valid') { throw "The Cygwin installer's digital signature is not valid ($($Sig.Status)). Stopping." }

            Say "Installing Cygwin (make, gcc-core) into $CygRoot. This takes a few minutes."
            $Log = Join-Path $Work 'cygwin-setup.log'
            $SetupArgs = @(
                '--quiet-mode', '--no-admin', '--no-desktop',
                '--root', "`"$CygRoot`"",
                '--site', $CygMirror,
                '--local-package-dir', "`"$(Join-Path $Work 'cygwin-packages')`"",
                '--packages', 'make,gcc-core'
            )
            $Proc = Start-Process -FilePath $Setup -ArgumentList $SetupArgs -NoNewWindow -PassThru `
                -RedirectStandardOutput $Log -RedirectStandardError "$Log.err"
            $null = $Proc.Handle
            $Proc.WaitForExit()
            if (-not ((Test-Path -LiteralPath $Make) -and (Test-Path -LiteralPath $Gcc))) {
                Get-Content -LiteralPath $Log -Tail 30 | ForEach-Object { Write-Host $_ }
                throw "Cygwin setup did not install make and gcc (exit code $($Proc.ExitCode))."
            }
            if ($Proc.ExitCode -ne 0) { Write-Warning "Cygwin setup exited with code $($Proc.ExitCode), but make and gcc are installed." }
        }

        # ---- 2. rgbds 0.6.1 in Cygwin's /usr/local/bin ----
        $LocalBin = Join-Path $CygRoot 'usr\local\bin'
        $Rgbasm = Join-Path $LocalBin 'rgbasm.exe'
        if (Test-Path -LiteralPath $Rgbasm) {
            $Ver = (& $Rgbasm -V | Out-String).Trim()
            if ($Ver -notmatch 'v0\.6\.1\b') {
                throw "Found '$Ver' in $LocalBin. This source needs rgbds 0.6.1; move the other version out of $LocalBin and run this again."
            }
            Say "rgbds 0.6.1 found in $LocalBin"
        } else {
            Say 'Downloading rgbds 0.6.1'
            $Zip = Join-Path $Work 'rgbds-0.6.1-win64.zip'
            Get-Download $RgbdsUrl $Zip
            $Hash = (Get-FileHash -LiteralPath $Zip -Algorithm SHA256).Hash
            if ($Hash -ne $RgbdsSha256) { throw "The rgbds download does not match its expected checksum ($Hash). Stopping." }
            $RgbdsDir = Join-Path $Work 'rgbds'
            Expand-Archive -LiteralPath $Zip -DestinationPath $RgbdsDir
            New-Item -ItemType Directory -Force -Path $LocalBin | Out-Null
            Get-ChildItem -LiteralPath $RgbdsDir -File | Copy-Item -Destination $LocalBin
            Say "rgbds 0.6.1 added to $LocalBin"
        }

        # ---- 3. Source code at the pinned commit (an archive, so no .git folder) ----
        Say "Downloading the pokered source (commit $($Commit.Substring(0, 7)))"
        $Tarball = Join-Path $Work 'pokered.tar.gz'
        Get-Download $SourceUrl $Tarball
        New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
        & "$env:SystemRoot\System32\tar.exe" -xzf $Tarball -C $InstallDir --strip-components=1
        if ($LASTEXITCODE -ne 0) { throw "Unpacking the source failed (tar exit code $LASTEXITCODE)." }

        # ---- 4. Strip git and GitHub files ----
        Say 'Removing git and GitHub files from the folder'
        foreach ($Name in $StripNames) {
            $Target = Join-Path $InstallDir $Name
            if (Test-Path -LiteralPath $Target) { Remove-Item -LiteralPath $Target -Recurse -Force }
        }

        # ---- 5. Local build notes ----
        $CygDir = (& (Join-Path $CygRoot 'bin\cygpath.exe') -u $InstallDir | Out-String).Trim()
        $Notes = @"
Pokemon Red - local build notes
================================

Toolchain on this PC (all inside Cygwin, $CygRoot):
  make, gcc                    - $CygRoot\bin
  rgbds 0.6.1 (rgbasm, rgblink, rgbfix, rgbgfx) - $CygRoot\usr\local\bin
  Keep rgbds at 0.6.1; newer versions may not assemble this source.

Build
-----
1. Open "Cygwin64 Terminal" from the Start menu.
2. cd "$CygDir"
3. make red          -> pokered.gbc   (Red)
   make blue         -> pokeblue.gbc  (Blue)
   make              -> Red, Blue and the Blue debug build

Other targets
-------------
make tidy     delete built ROMs and object files (keeps converted graphics)
make clean    tidy + delete converted graphics (full rebuild next time)
make compare  build everything and check it against roms.sha1

Unmodified Red matches roms.sha1 ($($RomSha1.ToLower())).
Once you change the source, that hash stops matching; that is expected.

Files
-----
pokered.gbc   the playable ROM (open it in any Game Boy emulator)
pokered.sym   symbol names for emulator debuggers (SameBoy, BGB)
pokered.map   memory layout of the build
pokered.sav   your save; an emulator creates it next to the ROM.
              make tidy/clean never delete it, but back it up before big changes.
"@
        [IO.File]::WriteAllText((Join-Path $InstallDir 'BUILD.txt'), $Notes, (New-Object Text.UTF8Encoding $false))

        # ---- 6. Build Red ----
        Say 'Building Pokemon Red (make red)'
        # Plain (non-login) bash: Cygwin's login script can change folders on first use.
        $OldPath = $env:PATH
        Push-Location -LiteralPath $InstallDir
        try {
            $env:PATH = "$LocalBin;$(Join-Path $CygRoot 'bin');$OldPath"
            & (Join-Path $CygRoot 'bin\bash.exe') --noprofile --norc -c 'make -j4 red'
            $MakeExit = $LASTEXITCODE
        } finally {
            $env:PATH = $OldPath
            Pop-Location
        }
        if ($MakeExit -ne 0) { throw "The build failed (make exit code $MakeExit)." }

        # ---- 7. Verify ----
        $Rom = Join-Path $InstallDir 'pokered.gbc'
        if (-not (Test-Path -LiteralPath $Rom)) { throw 'The build finished but pokered.gbc is missing.' }
        $RomHash = (Get-FileHash -LiteralPath $Rom -Algorithm SHA1).Hash
        if ($RomHash -ne $RomSha1) { throw "pokered.gbc was built, but its SHA-1 ($RomHash) is not the expected $RomSha1." }
        $Succeeded = $true
    } finally {
        if (Test-Path -LiteralPath $Work) { Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue }
        if (-not $Succeeded -and $CreatedDir -and (Test-Path -LiteralPath $InstallDir)) {
            Remove-Item -LiteralPath $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
            Write-Host "Removed the unfinished folder $InstallDir so you can run this again." -ForegroundColor Yellow
        }
    }
  }

    # ---- 8. AnkiRed, the Anki add-on (it finds this game folder by itself) ----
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
            $LocalAppData = $env:LOCALAPPDATA
            if ([string]::IsNullOrWhiteSpace($LocalAppData)) {
                $LocalAppData = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
            }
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

            $Update = Update-AnkiRedAddon -SourceDir $New -AddonsDir $Addons -GameDir $InstallDir
            Say "AnkiRed installed in $($Update.Destination)"
        } finally {
            if (Test-Path -LiteralPath $Work) { Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    Write-Host ''
    Write-Host 'Done.' -ForegroundColor Green
    Write-Host "  ROM    : $Rom (matches Pokemon Red (UE))"
    Write-Host "  Notes  : $(Join-Path $InstallDir 'BUILD.txt')"
    if ($WantAnkiRed) {
        Write-Host "  AnkiRed: $(Join-Path $Addons 'ankired')"
        if (-not $AnkiThere) { Write-Host '  Anki is not installed yet: get it from https://apps.ankiweb.net (AnkiRed is ready for it).' }
        Write-Host '  Start Anki and review: AnkiRed opens with your reviews (or Tools > AnkiRed).'
    } else {
        Write-Host '  Play it in any Game Boy emulator. To change the game, edit the source and'
        Write-Host '  run "make red" in the Cygwin terminal (see BUILD.txt).'
    }
}
