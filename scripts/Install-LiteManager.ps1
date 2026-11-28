# Install-LiteManager.ps1 — download, extract (tar-safe), install, configure, return ID.
param(
    [Parameter(Mandatory)][string]$Password,
    [Parameter(Mandatory)][string]$WorkDir
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/Common.ps1"

$cfg = Read-Config
$url = $cfg.liteManagerUrl
if (-not (Test-Path $WorkDir)) { New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null }

$zip = Join-Path $WorkDir 'litemanager.zip'
$dest = Join-Path $WorkDir 'litemanager'

# ---- 1. download ----
if (-not (Test-Path $zip)) {
    Invoke-WithRetry -What 'download LiteManager' -Action {
        Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
    }
}
Assert-Path $zip | Out-Null
if ((Get-Item $zip).Length -lt 100KB) { throw "LiteManager zip too small ($((Get-Item $zip).Length)b)" }

# ---- 2. extract (the fix: tar, then ZipFile fallback) ----
if (-not (Test-Path $dest)) { New-Item -ItemType Directory -Path $dest -Force | Out-Null }
$ok = $false
try {
    tar -xf $zip -C $dest
    if ($LASTEXITCODE -eq 0) { $ok = $true }
}
catch { Write-Log "tar extract failed: $($_.Exception.Message)" 'WARN' }
if (-not $ok) {
    Write-Log 'tar failed, falling back to .NET ZipFile' 'WARN'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($zip, $dest)
}
$msi = Get-ChildItem -Path $dest -Recurse -Filter '*.msi' | Sort-Object Name | Select-Object -First 1
if (-not $msi) { throw "No MSI found after extracting $zip" }
Write-Log "Extracted MSI: $($msi.FullName)" 'OK'

# ---- 3. install ----
$installDir = $null
$installMode = 'silent'
if ($cfg.PSObject.Properties.Name -contains 'liteManagerInstallMode') { $installMode = $cfg.liteManagerInstallMode }
if ($installMode -eq 'gui') {
    Write-Log 'Installing LiteManager via GUI wizard (sets password)' 'INFO'
    python "$PSScriptRoot/lm_install_gui.py" --msi "$($msi.FullName)" --password $Password --shots (Join-Path $WorkDir 'screenshots')
    Write-Log "lm_install_gui exit $LASTEXITCODE" 'INFO'
    Start-Sleep -Seconds 3
}
else {
    $silentOk = $false
    try {
        $p = Start-Process msiexec -ArgumentList @('/i', "`"$($msi.FullName)`"", '/qn', '/norestart') -Wait -PassThru
        if ($p.ExitCode -in 0, 3010) { $silentOk = $true; Write-Log 'MSI silent install succeeded' 'OK' }
        else { Write-Log "MSI silent install exit $($p.ExitCode)" 'WARN' }
    }
    catch { Write-Log "MSI silent install threw: $($_.Exception.Message)" 'WARN' }

    # ---- 4. GUI fallback (bounded, window-aware, screenshots on failure) ----
    if (-not $silentOk) {
        Write-Log 'Falling back to GUI installer automation' 'WARN'
        $args = @("$PSScriptRoot/gui_setup.py", 'litemanager',
            '--msi', $msi.FullName,
            '--password', $Password,
            '--out', (Join-Path $WorkDir 'lm_id.txt'),
            '--shots', (Join-Path $WorkDir 'screenshots'))
        python @args
        if ($LASTEXITCODE -ne 0) { Write-Log "gui_setup exited $LASTEXITCODE" 'WARN' }
    }
}

# ---- 5. resolve install dir ----
$candidates = @(
    'C:\Program Files (x86)\LiteManager Pro - Server',
    'C:\Program Files\LiteManager Pro - Server',
    'C:\Program Files (x86)\LiteManager',
    'C:\Program Files\LiteManager'
)
$installDir = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $installDir) {
    $reg = Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -like '*LiteManager*' } | Select-Object -First 1
    if ($reg -and $reg.InstallLocation) { $installDir = $reg.InstallLocation.TrimEnd('\') }
}
if (-not $installDir) { throw 'LiteManager install directory not found' }
Write-Log "Install dir: $installDir" 'OK'

# ---- 6. start server (exe + service by fuzzy name) ----
$rom = Get-ChildItem -Path $installDir -Recurse -Filter 'ROMServer.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
if ($rom) {
    try { Start-Process -FilePath $rom.FullName -WindowStyle Hidden | Out-Null }
    catch { Write-Log "ROMServer start: $($_.Exception.Message)" 'WARN' }
}
try {
    Get-Service -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like '*ROMServer*' -or $_.Name -like '*LiteManager*' -or $_.DisplayName -like '*LiteManager*' } |
        ForEach-Object { if ($_.Status -ne 'Running') { try { Start-Service $_.Name } catch {} } }
}
catch {}

# ---- 7. discover ID: registry (recursive) -> files -> GUI ----
function Find-IdInRegistry {
    $roots = @('HKLM:\SOFTWARE\WOW6432Node\LiteManager', 'HKLM:\SOFTWARE\LiteManager', 'HKCU:\Software\LiteManager')
    foreach ($root in $roots) {
        if (-not (Test-Path $root)) { continue }
        $keys = @(Get-Item $root) + @(Get-ChildItem $root -Recurse -ErrorAction SilentlyContinue)
        foreach ($k in $keys) {
            $p = Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue
            if (-not $p) { continue }
            foreach ($prop in $p.PSObject.Properties) {
                if ($prop.Name -like 'PS*') { continue }
                if ("$($prop.Value)" -match '^\d{6,10}$') { return $Matches[0] }
            }
        }
    }
    return $null
}

function Find-IdInFiles {
    $dirs = @($installDir, "$env:ProgramData\LiteManager", "$env:LOCALAPPDATA\LiteManager")
    foreach ($d in $dirs) {
        if (-not (Test-Path $d)) { continue }
        $files = Get-ChildItem $d -Recurse -File -Include '*.ini', '*.cfg', '*.xml', '*.dat', '*.txt', '*.json' -ErrorAction SilentlyContinue
        foreach ($f in $files) {
            try {
                $c = Get-Content $f.FullName -Raw -ErrorAction Stop
                $m = [regex]::Match($c, '(?<![0-9])\d{6,10}(?![0-9])')
                if ($m.Success) { return $m.Value }
            }
            catch {}
        }
    }
    return $null
}

$id = $null
for ($i = 0; $i -lt 20 -and -not $id; $i++) {
    $id = Find-IdInRegistry
    if (-not $id) { $id = Find-IdInFiles }
    if (-not $id) { Start-Sleep -Seconds 3 }
}

if (-not $id) {
    Write-Log 'No ID via registry/files, running GUI copy fallback' 'WARN'
    $args = @("$PSScriptRoot/gui_setup.py", 'litemanager', '--password', $Password,
        '--out', (Join-Path $WorkDir 'lm_id.txt'), '--shots', (Join-Path $WorkDir 'screenshots'))
    python @args
    $guiFile = Join-Path $WorkDir 'lm_id.txt'
    if (Test-Path $guiFile) {
        $m = [regex]::Match((Get-Content $guiFile -Raw), '\d{6,10}')
        if ($m.Success) { $id = $m.Value }
    }
}

if (-not $id) { throw 'Could not resolve LiteManager ID from registry/files/GUI' }
Write-Log "LiteManager ID: $id" 'OK'
Set-Content -Path (Join-Path $WorkDir 'litemanager.id') -Value $id -NoNewline

# ---- 8. dump settings + best-effort password set via settings UI ----
try { reg export 'HKLM\SOFTWARE\WOW6432Node\LiteManager' (Join-Path $WorkDir 'lm_registry.txt') /y 2>$null | Out-Null } catch {}
try { reg export 'HKLM\SOFTWARE\LiteManager' (Join-Path $WorkDir 'lm_registry64.txt') /y 2>$null | Out-Null } catch {}
$cfgExe = Get-ChildItem -Path $installDir -Recurse -Filter 'ROMServer.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
if ($cfgExe) {
    python "$PSScriptRoot/lm_setpass.py" --exe "$($cfgExe.FullName)" --password $Password --out (Join-Path $WorkDir 'lm_uia.txt') --shots $WorkDir
    Write-Log "lm_setpass exit $LASTEXITCODE" 'INFO'
}
else { Write-Log 'ROMServer.exe not found, skipping password set' 'WARN' }

return $id
