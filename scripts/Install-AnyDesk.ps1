# Install-AnyDesk.ps1 — install via choco, get ID, set full-access password. No GUI clicks.
param(
    [Parameter(Mandatory)][string]$Password,
    [Parameter(Mandatory)][string]$WorkDir
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/Common.ps1"

if (-not (Test-Path $WorkDir)) { New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null }

function Find-AnyDesk {
    $c = @(
        'C:\ProgramData\chocolatey\lib\anydesk.portable\tools\AnyDesk.exe',
        'C:\Program Files (x86)\AnyDesk\AnyDesk.exe',
        'C:\Program Files\AnyDesk\AnyDesk.exe'
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
    return $c
}

$exe = Find-AnyDesk
if (-not $exe) {
    Invoke-WithRetry -What 'choco anydesk' -Attempts 2 -Action {
        choco install anydesk -y --no-progress --ignore-checksums
    }
    $exe = Find-AnyDesk
}
if (-not $exe) { throw 'AnyDesk.exe not found after install' }
Write-Log "AnyDesk: $exe" 'OK'

# ---- wait for a real ID (bounded) ----
$id = $null
for ($i = 0; $i -lt 30; $i++) {
    try {
        $out = & $exe --get-id 2>$null
        $match = [regex]::Match("$out", '\d{7,10}')
        if ($match.Success -and $match.Value -ne '0') { $id = $match.Value; break }
    }
    catch { }
    Start-Sleep -Seconds 2
}
if (-not $id) { throw 'AnyDesk did not return a valid ID' }

# ---- set full-access password via stdin (the supported path) ----
try {
    $Password | & $exe --set-password _full_access 2>$null | Out-Null
    Write-Log 'AnyDesk password set' 'OK'
}
catch { Write-Log "AnyDesk set-password: $($_.Exception.Message)" 'WARN' }

Write-Log "AnyDesk ID: $id" 'OK'
return $id
