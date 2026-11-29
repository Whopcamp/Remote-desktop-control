# rdp.ps1 — enable RDP, create a dedicated user, connect via Tailscale (private)
# or bore (public fallback), and keep the runner alive.
#
# Modes:
#   TS_AUTHKEY set   -> Tailscale (WireGuard, private 100.x IP, lowest latency)
#   TS_AUTHKEY unset -> bore.pub TCP tunnel (public, higher latency)
#
# Env:
#   RDP_PASS     password for the rdpuser account (default below)
#   TS_AUTHKEY   Tailscale auth key
#   TS_HOSTNAME  Tailscale machine name
$ErrorActionPreference = 'Stop'

$User   = 'rdpuser'
$Pass   = if ($env:RDP_PASS)   { $env:RDP_PASS }   else { 'Rd-Whop!2026' }
$TsKey  = $env:TS_AUTHKEY
$TsHost = if ($env:TS_HOSTNAME) { $env:TS_HOSTNAME } else { "rdp-$([guid]::NewGuid().ToString('N').Substring(0,8))" }

function Info([string]$line) {
    Write-Host $line
    if ($env:GITHUB_STEP_SUMMARY) { $line | Out-File $env:GITHUB_STEP_SUMMARY -Append }
}

Write-Host '[rdp] enabling Remote Desktop'
Set-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections -Value 0
Set-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -Name UserAuthentication -Value 0
Set-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -Name PortNumber -Value 3389 -ErrorAction SilentlyContinue
Enable-NetFirewallRule -DisplayGroup 'Remote Desktop' -ErrorAction SilentlyContinue

# fDenyTSConnections=0 isn't enough on a fresh runner — bring the listener up and verify.
Set-Service -Name TermService -StartupType Automatic -ErrorAction SilentlyContinue
Start-Service -Name TermService -ErrorAction SilentlyContinue
try { Restart-Service -Name TermService -Force -ErrorAction SilentlyContinue } catch {}
Start-Service -Name UmRdpService -ErrorAction SilentlyContinue
Start-Sleep -Seconds 2
$listening = $false
for ($i = 0; $i -lt 15 -and -not $listening; $i++) {
    if (Get-NetTCPConnection -LocalPort 3389 -State Listen -ErrorAction SilentlyContinue) { $listening = $true }
    else { Start-Sleep -Seconds 1 }
}
Info "RDP listener on 3389: $listening"
if (-not $listening) { throw 'RDP is not listening on 3389' }

Write-Host "[rdp] creating user $User"
net user $User $Pass /add 2>$null | Out-Null
net localgroup Administrators $User /add 2>$null | Out-Null
net localgroup 'Remote Desktop Users' $User /add 2>$null | Out-Null

# Performance: high-performance power plan, no sleep.
powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c 2>$null
powercfg /change standby-timeout-ac 0 2>$null
powercfg /change monitor-timeout-ac 0 2>$null
powercfg /change disk-timeout-ac 0 2>$null

if ($TsKey) {
    Write-Host '[rdp] Tailscale mode'
    $tsExe = 'C:\Program Files\Tailscale\tailscale.exe'
    if (-not (Test-Path $tsExe)) {
        try { choco install tailscale -y --no-progress 2>&1 | Out-Null } catch {}
    }
    if (-not (Test-Path $tsExe)) {
        $inst = Join-Path $env:TEMP 'tailscale-setup.exe'
        Invoke-WebRequest 'https://pkgs.tailscale.com/stable/tailscale-setup-latest.exe' -OutFile $inst
        Start-Process $inst -ArgumentList '/quiet' -Wait
    }
    if (-not (Test-Path $tsExe)) { throw 'Tailscale install failed' }

    & $tsExe up --authkey $TsKey --hostname $TsHost --accept-routes 2>&1 | Out-Null
    $ip = $null
    for ($i = 0; $i -lt 30 -and -not $ip; $i++) {
        $ip = (& $tsExe ip -4 2>$null).Trim()
        if (-not $ip) { Start-Sleep -Seconds 2 }
    }
    if (-not $ip) { throw 'Tailscale did not assign an IP' }

    Info "RDP ready | mode=tailscale | host=$ip`:3389 | user=$User | pass=$Pass"
    Info "Connect: mstsc -> $ip`:`3389 (tailscale must be up on your PC, same tailnet)"
    while ($true) { Start-Sleep -Seconds 60 }
}

Write-Host '[rdp] bore mode (set TS_AUTHKEY for private Tailscale instead)'
$zip = Join-Path $env:TEMP 'bore.zip'
Invoke-WebRequest 'https://github.com/ekzhang/bore/releases/download/v0.5.3/bore-v0.5.3-x86_64-pc-windows-msvc.zip' -OutFile $zip
Expand-Archive $zip -DestinationPath (Join-Path $env:TEMP 'bore') -Force
$exe = (Get-ChildItem (Join-Path $env:TEMP 'bore') -Recurse -Filter bore.exe | Select-Object -First 1).FullName

$Ports = @(48621, 48622, 48623, 48624, 48625)
$proc = $null
$chosen = $null
foreach ($port in $Ports) {
    $out = Join-Path $env:TEMP "bore_$port.out"
    $err = Join-Path $env:TEMP "bore_$port.err"
    Remove-Item $out, $err -ErrorAction SilentlyContinue
    $p = Start-Process -FilePath $exe -ArgumentList @('local', '3389', '--to', 'bore.pub', '--port', "$port") -RedirectStandardOutput $out -RedirectStandardError $err -PassThru
    Start-Sleep -Seconds 6
    if (-not $p.HasExited) { $proc = $p; $chosen = $port; break }
    Write-Host "[rdp] port $port busy, next"
}
if (-not $proc) { throw 'bore failed on all ports' }

$ip = $null
try {
    $ip = [System.Net.Dns]::GetHostAddresses('bore.pub') |
        Where-Object { $_.AddressFamily -eq 'InterNetwork' } |
        Select-Object -First 1 -ExpandProperty IPAddressToString
} catch {}

$hostLine = if ($ip) { "bore.pub:$chosen  (IP $ip`:$chosen)" } else { "bore.pub:$chosen" }
Info "RDP ready | mode=bore | host=$hostLine | user=$User | pass=$Pass"
Info 'If bore.pub times out, use the IP:PORT above (some ISPs hijack the name).'

while ($true) {
    if ($proc.HasExited) { throw "bore died: $(Get-Content (Join-Path $env:TEMP "bore_$chosen.err") -Raw)" }
    Start-Sleep -Seconds 60
}
