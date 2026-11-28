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

# ---- 3. silent install ----
$installDir = $null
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

# ---- 6. start server ----
$rom = Get-ChildItem -Path $installDir -Recurse -Filter 'ROMServer.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
if ($rom) {
    try { Start-Process -FilePath $rom.FullName -ArgumentList '/start' -WindowStyle Hidden | Out-Null }
    catch { Write-Log "ROMServer start: $($_.Exception.Message)" 'WARN' }
}
$svc = Get-Service -Name 'ROMServer*' -ErrorAction SilentlyContinue | Select-Object -First 1
if ($svc) { try { if ($svc.Status -ne 'Running') { Start-Service $svc.Name } } catch {} }

# ---- 7. retrieve ID: registry -> ini -> file written by GUI ----
function Get-LiteManagerId {
    $keys = @(
        'HKLM:\SOFTWARE\WOW6432Node\LiteManager\Server',
        'HKLM:\SOFTWARE\LiteManager\Server',
        'HKLM:\SOFTWARE\WOW6432Node\LiteManager',
        'HKLM:\SOFTWARE\LiteManager'
    )
    foreach ($k in $keys) {
        if (Test-Path $k) {
            $p = Get-ItemProperty $k -ErrorAction SilentlyContinue
            foreach ($name in 'ID', 'NodeID', 'ServerID', 'ServerId', 'Id') {
                if ($p.PSObject.Properties.Name -contains $name -and $p.$name) {
                    $v = "$($p.$name)".Trim()
                    if ($v -match '^\d{6,}$') { return $v }
                }
            }
        }
    }
    $ini = Get-ChildItem -Path $installDir -Recurse -Include '*.ini', '*.cfg' -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match 'server|rom' } | Select-Object -First 1
    if ($ini) {
        foreach ($line in Get-Content $ini.FullName) {
            if ($line -match '^\s*(id|nodeid|serverid)\s*=\s*(\d{6,})\s*$') { return $Matches[2] }
        }
    }
    $guiId = Join-Path $WorkDir 'lm_id.txt'
    if (Test-Path $guiId) {
        $v = (Get-Content $guiId -Raw).Trim()
        if ($v -match '\d{6,}') { return ([regex]::Match($v, '\d{6,}').Value) }
    }
    return $null
}

$id = $null
for ($i = 0; $i -lt 20; $i++) {
    $id = Get-LiteManagerId
    if ($id) { break }
    Start-Sleep -Seconds 3
}
if (-not $id) { throw 'Could not resolve LiteManager ID from registry/ini/GUI' }
Write-Log "LiteManager ID: $id" 'OK'
return $id
