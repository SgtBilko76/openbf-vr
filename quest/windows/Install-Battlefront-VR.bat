<# : Battlefront 1+2 VR - Windows installer (batch part; PowerShell below)
@echo off
setlocal
title Battlefront 1+2 VR - Installer
set "BFVR_SELF=%~f0"
set "BFVR_DIR=%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s = [IO.File]::ReadAllText($env:BFVR_SELF); Invoke-Expression $s"
set "BFVR_RC=%ERRORLEVEL%"
echo.
pause
exit /b %BFVR_RC%
#>

# ---------------------------------------------------------------------------
# Battlefront 1+2 VR for Meta Quest - one-click Windows installer.
#
# Put this file in a folder together with your own copies of BOTH games
# (PS2/Xbox disc images .iso, .zip archives of them, or PC install folders)
# and double-click it. It downloads the tools it needs into its own folder
# (no admin rights, nothing installed system-wide), builds the game data from
# your copies, installs the app on the headset and copies the data to it.
# Run it again at any time: finished steps are skipped.
# ---------------------------------------------------------------------------

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Repo       = 'SgtBilko76/openbf-vr'
$Package    = 'com.bilko.openbfvr'
$PythonVer  = '3.13.17'
$PythonUrl  = "https://api.nuget.org/v3-flatcontainer/python/$PythonVer/python.$PythonVer.nupkg"
$GitUrl     = 'https://github.com/git-for-windows/git/releases/download/v2.56.1.windows.2/PortableGit-2.56.1.2-64-bit.7z.exe'
$FfmpegUrl  = 'https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-gpl-shared.zip'
$AdbUrl     = 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip'

$Here  = $env:BFVR_DIR.TrimEnd('\')
$Work  = Join-Path $Here 'BattlefrontVR'
$Tools = Join-Path $Work 'tools'
$Dl    = Join-Path $Work 'downloads'
$Discs = Join-Path $Work 'discs'
$Kit   = Join-Path $Work 'openbf'
$Log   = Join-Path $Work 'install.log'
New-Item -ItemType Directory -Force -Path $Work, $Tools, $Dl, $Discs | Out-Null

function Say([string]$text, [string]$color = 'Gray') {
    Write-Host $text -ForegroundColor $color
    Add-Content -Path $Log -Value $text -Encoding UTF8
}
function Step([string]$text) { Say ''; Say "=== $text ===" 'Cyan' }
function Fail([string]$text) {
    Say ''
    Say "ERROR: $text" 'Red'
    Say "The full log is in $Log" 'Yellow'
    exit 1
}

# Download with curl.exe (built into Windows 10/11), Invoke-WebRequest as fallback.
function Get-File([string]$url, [string]$out) {
    if (Test-Path $out) { return }
    Say "Downloading $(Split-Path $url -Leaf) ..."
    $tmp = "$out.part"
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (Test-Path $curl) {
        & $curl -L --fail --retry 3 --progress-bar -o $tmp $url
        if ($LASTEXITCODE -ne 0) { Fail "download failed: $url" }
    } else {
        Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing
    }
    Move-Item -Force $tmp $out
}

# Unpack a .zip (or .nupkg) with tar.exe (Windows 10 1803+), Expand-Archive as fallback.
function Expand-Zip([string]$zip, [string]$dest) {
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
    if (Test-Path $tar) {
        & $tar -xf $zip -C $dest
        if ($LASTEXITCODE -ne 0) { Fail "could not unpack $zip" }
    } else {
        $copy = $zip
        if ([IO.Path]::GetExtension($zip) -ne '.zip') { $copy = "$zip.zip"; Copy-Item -Force $zip $copy }
        Expand-Archive -Force -Path $copy -DestinationPath $dest
    }
}

# Windows PowerShell 5.1 turns a native program's stderr into errors when it is redirected, and with
# ErrorActionPreference Stop those end the script: run such calls with Continue.
function Invoke-Quiet([scriptblock]$block) {
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & $block } finally { $ErrorActionPreference = $old }
}

# Run a program, show its output live and keep it in the log; returns the exit code.
function Invoke-Logged([string]$exe, [string[]]$arguments) {
    Add-Content -Path $Log -Value "> $exe $($arguments -join ' ')" -Encoding UTF8
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & $exe @arguments 2>&1 | ForEach-Object {
        $line = "$_"
        Write-Host $line
        Add-Content -Path $Log -Value $line -Encoding UTF8
    }
    $code = $LASTEXITCODE
    $ErrorActionPreference = $old
    return $code
}

Say ''
Say '  Battlefront 1+2 VR for Meta Quest - Installer' 'Green'
Say '  Unofficial fan project. Uses your own copies of the games.' 'DarkGray'
Say "  Working folder: $Work"
Add-Content -Path $Log -Value "--- $(Get-Date -Format s) ---" -Encoding UTF8

# --- 1. Checks -------------------------------------------------------------
Step '1/7  Checking this PC'
if (-not [Environment]::Is64BitOperatingSystem) { Fail 'a 64-bit Windows is needed.' }
if ([Environment]::OSVersion.Version.Major -lt 10) { Fail 'Windows 10 or 11 is needed.' }
if ($Work.Length -gt 90) {
    Say "Warning: the folder path is long ($($Work.Length) characters). If the build fails, move this file to a short folder such as C:\BattlefrontVR." 'Yellow'
}
$drive = New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($Work))
$freeGB = [math]::Floor($drive.AvailableFreeSpace / 1GB)
$baked = Join-Path $Kit 'engine\assets_baked\common_bf2\hud\1playerhud.ron'
$needGB = if (Test-Path $baked) { 2 } else { 30 }
Say "Free space on $($drive.Name): $freeGB GB (needed: about $needGB GB)"
if ($freeGB -lt $needGB) { Fail "not enough free space on $($drive.Name). Put this file on a drive with at least $needGB GB free." }

# --- 2. Game copies --------------------------------------------------------
Step '2/7  Looking for your Battlefront and Battlefront II copies'
function Find-Copies([string]$folder) {
    Get-ChildItem -LiteralPath $folder -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in '.iso', '.zip' -and $_.FullName -notlike "$Work*" }
}
function Add-Copies([string]$folder) {
    $found = 0
    foreach ($f in Find-Copies $folder) {
        if ($f.Extension -eq '.iso') {
            $link = Join-Path $Discs $f.Name
            if (-not (Test-Path $link)) {
                # Same drive: a hard link (no copy, no extra space). Other drive: a folder link to its folder.
                try { New-Item -ItemType HardLink -Path $link -Target $f.FullName | Out-Null }
                catch {
                    $junction = Join-Path $Discs ('folder-' + ($f.DirectoryName -replace '[:\\ ]', '_'))
                    if (-not (Test-Path $junction)) { New-Item -ItemType Junction -Path $junction -Target $f.DirectoryName | Out-Null }
                }
            }
            Say "  disc image: $($f.Name)"
            $found++
        } else {
            $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
            $list = Invoke-Quiet { & $tar -tf $f.FullName 2>$null }
            $isos = @($list | Where-Object { $_ -match '\.iso$' })
            if ($isos.Count -eq 0) { Say "  skipped $($f.Name): no .iso inside" 'DarkGray'; continue }
            $done = $true
            foreach ($i in $isos) { if (-not (Test-Path (Join-Path $Discs (Split-Path $i -Leaf)))) { $done = $false } }
            if (-not $done) {
                Say "  unpacking $($f.Name) (a few minutes) ..."
                & $tar -xf $f.FullName -C $Discs
                if ($LASTEXITCODE -ne 0) { Fail "could not unpack $($f.Name)" }
            }
            Say "  archive: $($f.Name)"
            $found++
        }
    }
    # PC installs: folders with GameData inside
    foreach ($d in Get-ChildItem -LiteralPath $folder -Directory -ErrorAction SilentlyContinue) {
        if ($d.FullName -like "$Work*") { continue }
        if (Get-ChildItem -LiteralPath $d.FullName -Directory -Filter 'GameData' -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 1) {
            $link = Join-Path $Discs $d.Name
            if (-not (Test-Path $link)) { New-Item -ItemType Junction -Path $link -Target $d.FullName | Out-Null }
            Say "  PC install: $($d.Name)"
            $found++
        }
    }
    return $found
}
$count = @(Get-ChildItem -LiteralPath $Discs -ErrorAction SilentlyContinue).Count
$count += Add-Copies $Here
if ($count -eq 0) {
    Say 'No game copies next to this file. Please choose the folder with your discs or PC game folders.' 'Yellow'
    Add-Type -AssemblyName System.Windows.Forms
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = 'Folder with your Battlefront and Battlefront II discs (.iso / .zip) or PC game folders'
    if ($dialog.ShowDialog() -ne 'OK') { Fail 'no folder chosen.' }
    $count += Add-Copies $dialog.SelectedPath
}
if ($count -eq 0) { Fail 'no game copies found. Put your .iso/.zip files or PC game folders next to this file and run it again.' }

# --- 3. Tools ----------------------------------------------------------------
Step '3/7  Getting the tools (only the first time)'
$py = Join-Path $Tools 'python\tools\python.exe'
if (-not (Test-Path $py)) {
    $f = Join-Path $Dl "python.$PythonVer.nupkg"; Get-File $PythonUrl $f
    Expand-Zip $f (Join-Path $Tools 'python')
}
$bash = Join-Path $Tools 'git\bin\bash.exe'
if (-not (Test-Path $bash)) {
    $f = Join-Path $Dl (Split-Path $GitUrl -Leaf); Get-File $GitUrl $f
    Say 'Unpacking Git for Windows (bash) ...'
    $p = Start-Process -FilePath $f -ArgumentList "-o`"$(Join-Path $Tools 'git')`"", '-y' -Wait -PassThru -WindowStyle Hidden
    if (-not (Test-Path $bash)) { Fail "Git for Windows did not unpack (exit $($p.ExitCode))." }
}
$ffmpeg = Get-ChildItem -Path (Join-Path $Tools 'ffmpeg') -Recurse -Filter 'ffmpeg.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $ffmpeg) {
    $f = Join-Path $Dl 'ffmpeg-win64-gpl-shared.zip'; Get-File $FfmpegUrl $f
    Expand-Zip $f (Join-Path $Tools 'ffmpeg')
    $ffmpeg = Get-ChildItem -Path (Join-Path $Tools 'ffmpeg') -Recurse -Filter 'ffmpeg.exe' | Select-Object -First 1
}
$adb = Join-Path $Tools 'platform-tools\adb.exe'
if (-not (Test-Path $adb)) {
    $f = Join-Path $Dl 'platform-tools-latest-windows.zip'; Get-File $AdbUrl $f
    Expand-Zip $f $Tools
}
foreach ($t in @($py, $bash, $ffmpeg.FullName, $adb)) { if (-not (Test-Path $t)) { Fail "tool missing: $t" } }
$env:PATH = "$(Split-Path $py);$(Join-Path $Tools 'git\cmd');$(Split-Path $ffmpeg.FullName);$(Split-Path $adb);$env:PATH"
$env:PYTHONUTF8 = '1'
$env:PYTHONIOENCODING = 'utf-8'
$env:PYTHONUNBUFFERED = '1'
Say 'Python, Git bash, ffmpeg and adb are ready.' 'Green'

# --- 4. openbf kit (source + prebuilt bake tool) and the APK ---------------
Step '4/7  Getting Battlefront 1+2 VR'
$localKit = Get-ChildItem -LiteralPath $Here -File -Filter 'BattlefrontVR-Windows-Kit-*.zip' | Sort-Object Name | Select-Object -Last 1
$localApk = Get-ChildItem -LiteralPath $Here -File -Filter 'Battlefront-1-2-VR-*.apk' | Sort-Object Name | Select-Object -Last 1
$kitZip = $null; $apk = $null
if ($localKit -and $localApk) {
    Say "Using the files next to this installer: $($localKit.Name), $($localApk.Name)"
    $kitZip = $localKit.FullName; $apk = $localApk.FullName
} else {
    $release = Invoke-RestMethod -UseBasicParsing -Uri "https://api.github.com/repos/$Repo/releases/latest" -Headers @{ 'User-Agent' = 'BattlefrontVR-Installer' }
    Say "Latest release: $($release.tag_name)"
    $kitAsset = $release.assets | Where-Object { $_.name -like 'BattlefrontVR-Windows-Kit-*.zip' } | Select-Object -First 1
    $apkAsset = $release.assets | Where-Object { $_.name -like '*.apk' } | Select-Object -First 1
    if (-not $kitAsset -or -not $apkAsset) { Fail "the latest release $($release.tag_name) has no Windows kit or APK." }
    $kitZip = Join-Path $Dl $kitAsset.name; Get-File $kitAsset.browser_download_url $kitZip
    $apk = Join-Path $Dl $apkAsset.name;    Get-File $apkAsset.browser_download_url $apk
}
$kitStamp = Join-Path $Kit 'KIT_NAME.txt'
$kitName = Split-Path $kitZip -Leaf
if (-not (Test-Path $kitStamp) -or (Get-Content $kitStamp -Raw).Trim() -ne $kitName) {
    Say "Unpacking $kitName ..."
    Expand-Zip $kitZip $Kit
    Set-Content -Path $kitStamp -Value $kitName -Encoding ASCII
}
$bakeExe = Join-Path $Kit 'bake\bake.exe'
if (-not (Test-Path (Join-Path $Kit 'scripts\pack.py')) -or -not (Test-Path $bakeExe)) { Fail "the kit $kitName is incomplete." }

# --- 5. Build the game data --------------------------------------------------
Step '5/7  Building the game data from your copies'
$code = Invoke-Logged $py @((Join-Path $Kit 'scripts\input_scan.py'), '--iso-dir', $Discs)
if ($code -ne 0) { Fail 'your game copies were not accepted (see above). Both Battlefront and Battlefront II are needed.' }
Say 'This takes 15 to 30 minutes the first time, a minute when the data is already up to date.' 'Yellow'
$env:OPENBF_BAKE_BIN = $bakeExe
Push-Location $Kit
$code = Invoke-Logged $py @((Join-Path $Kit 'scripts\pack.py'), '--bake-only', '--iso-dir', $Discs)
Pop-Location
if ($code -ne 0 -or -not (Test-Path $baked)) { Fail 'building the game data failed (see above).' }
Say 'Game data is ready.' 'Green'

# --- 6. Headset ---------------------------------------------------------------
Step '6/7  Connecting the Meta Quest'
Invoke-Quiet { & $adb start-server 2>&1 | Out-Null }
while ($true) {
    $lines = @(Invoke-Quiet { & $adb devices 2>$null } | Select-Object -Skip 1 | Where-Object { "$_".Trim() })
    $ready = @($lines | Where-Object { $_ -match "`tdevice$" })
    $auth  = @($lines | Where-Object { $_ -match "`tunauthorized$" })
    if ($ready.Count -eq 1) { break }
    if ($ready.Count -gt 1) { Fail 'more than one Android device is connected: unplug all but the Quest.' }
    if ($auth.Count -gt 0) {
        Say 'Put on the headset and allow USB debugging ("Always allow from this computer"), then press Enter.' 'Yellow'
    } else {
        Say 'Connect the Quest with a USB data cable. Developer mode must be on (Meta Horizon app on your phone:' 'Yellow'
        Say 'Devices > your headset > Headset settings > Developer mode). Then press Enter.' 'Yellow'
    }
    [void](Read-Host)
}
Say 'Quest connected.' 'Green'

# --- 7. Install and copy the data ---------------------------------------------
Step '7/7  Installing the app and copying the game data (about 10 minutes)'
$code = Invoke-Logged $adb @('install', '-r', $apk)
if ($code -ne 0) { Fail 'installing the app failed (see above).' }
$code = Invoke-Logged $py @((Join-Path $Kit 'quest\push_data.py'))
if ($code -ne 0) { Fail 'copying the game data failed (see above). Keep the cable connected and run the installer again.' }

Say ''
Say 'Done! Put on the headset and start "Battlefront 1+2 VR" from Library > Unknown Sources.' 'Green'
Say 'You can delete the "BattlefrontVR\discs" and "BattlefrontVR\downloads" folders to save space;' 'DarkGray'
Say 'keep "BattlefrontVR\openbf\engine\assets_baked" if you want to reinstall without building again.' 'DarkGray'
exit 0
