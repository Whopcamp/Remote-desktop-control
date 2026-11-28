# Keep-Alive.ps1 — stop the desktop sleeping/locking, keep services up, self-terminate before the cap.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'   # keep-alive must never die on a single failed probe
. "$PSScriptRoot/Common.ps1"

$cfg = Read-Config
Initialize-Log $cfg.logPath

$poll = [int]$cfg.keepAlive.pollSeconds
$maxMin = [int]$cfg.keepAlive.maxRuntimeMinutes
if ($env:RD_MAX_MINUTES) { $maxMin = [int]$env:RD_MAX_MINUTES }
if ($maxMin -lt 1) { $maxMin = 1 }
if ($maxMin -gt 330) { $maxMin = 330 }
$cpuTh = [double]$cfg.keepAlive.cpuLogThreshold
$killList = @($cfg.keepAlive.killProcesses)
$start = Get-Date
$cpuLog = Join-Path $script:RepoRoot 'logs/cpu.log'

function Stop-Sleep {
    powercfg /change standby-timeout-ac 0 2>$null
    powercfg /change monitor-timeout-ac 0 2>$null
    powercfg /change hibernate-timeout-ac 0 2>$null
    powercfg /change disk-timeout-ac 0 2>$null
    powercfg /setacvalueindex SCHEME_CURRENT SUB_SLEEP STANDBYIDLE 0 2>$null
    Set-ItemProperty 'HKCU:\Control Panel\Desktop' ScreenSaveActive '0' -ErrorAction SilentlyContinue
    Write-Log 'Sleep/lock timers disabled' 'OK'
}

function Ensure-Services {
    foreach ($name in 'ROMServer*') {
        $svc = Get-Service -Name $name -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($svc -and $svc.Status -ne 'Running') {
            try { Start-Service $svc.Name; Write-Log "Restarted service $($svc.Name)" 'OK' } catch {}
        }
    }
    $ad = Get-Process -Name 'AnyDesk' -ErrorAction SilentlyContinue
    if (-not $ad) {
        $exe = @(
            'C:\ProgramData\chocolatey\lib\anydesk.portable\tools\AnyDesk.exe',
            'C:\Program Files (x86)\AnyDesk\AnyDesk.exe'
        ) | Where-Object { Test-Path $_ } | Select-Object -First 1
        if ($exe) { try { Start-Process $exe | Out-Null; Write-Log 'Restarted AnyDesk' 'OK' } catch {} }
    }
}

function Invoke-CpuSweep {
    $samples = Get-Process -ErrorAction SilentlyContinue |
        Where-Object { $_.CPU -gt 0 } |
        ForEach-Object {
            $name = $_.Name
            $cpu = $_.CPU
            [pscustomobject]@{ Name = $name; Cpu = $cpu }
        }
    foreach ($s in $samples) {
        if ($s.Cpu -gt $cpuTh) {
            "$(Get-Date -Format o) $($s.Name) $($s.Cpu)" | Out-File -FilePath $cpuLog -Append -Encoding utf8
        }
    }
    foreach ($kp in $killList) {
        if ($kp -and (Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($kp)) -ErrorAction SilentlyContinue)) {
            try { taskkill /F /IM $kp 2>$null | Out-Null; Write-Log "Killed $kp" 'WARN' } catch {}
        }
    }
}

Stop-Sleep
Write-Log "Keep-alive up. max ${maxMin}m, poll ${poll}s" 'OK'
$hb = Join-Path $script:RepoRoot 'logs/heartbeat.log'

while ($true) {
    $elapsed = ((Get-Date) - $start).TotalMinutes
    if ($elapsed -ge $maxMin) {
        Write-Log "Reached max runtime (${maxMin}m). Exiting cleanly." 'OK'
        "stopped at $(Get-Date -Format o)" | Out-File $hb -Append -Encoding utf8
        exit 0
    }
    try { Ensure-Services } catch { Write-Log "Ensure-Services: $($_.Exception.Message)" 'WARN' }
    try { Invoke-CpuSweep } catch { }
    "$(Get-Date -Format o) alive elapsed=$([math]::Round($elapsed,1))m" | Out-File $hb -Append -Encoding utf8
    Start-Sleep -Seconds $poll
}
