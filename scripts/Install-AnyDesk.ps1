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
        choco install anydesk -y --no-progress --ignore-checksums 2>&1 | Out-Null
    }
    $exe = Find-AnyDesk
}
if (-not $exe) { throw 'AnyDesk.exe not found after install' }
Write-Log "AnyDesk: $exe" 'OK'

# ---- ensure service + a running instance so the ID gets assigned ----
try { & $exe --install 2>&1 | Out-Null } catch { Write-Log "AnyDesk --install: $($_.Exception.Message)" 'WARN' }
try { Start-Process -FilePath $exe -WindowStyle Hidden } catch {}
$svc = Get-Service -Name 'AnyDesk' -ErrorAction SilentlyContinue
if ($svc -and $svc.Status -ne 'Running') { try { Start-Service AnyDesk } catch {} }

# ---- wait for a real ID (bounded, up to ~120s) ----
$id = $null
for ($i = 0; $i -lt 60; $i++) {
    $out = ''
    try { $out = (& $exe --get-id 2>$null | Out-String) } catch {}
    $m = [regex]::Match($out, '(?<!\d)(\d{7,10})(?!\d)')
    if ($m.Success -and $m.Value -ne '0') { $id = $m.Value; break }
    if ($i -eq 25) {
        try { $out = (& $exe --get-id --service 2>$null | Out-String) } catch { $out = '' }
        $m = [regex]::Match($out, '(?<!\d)(\d{7,10})(?!\d)')
        if ($m.Success -and $m.Value -ne '0') { $id = $m.Value; break }
    }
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
Set-Content -Path (Join-Path $WorkDir 'anydesk.id') -Value $id -NoNewline
return $id
