# Common.ps1 — shared helpers. Dot-source from other scripts.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:LogFile = $null
$script:RepoRoot = Split-Path -Parent $PSScriptRoot

function Initialize-Log {
    param([string]$Path)
    $full = if ([IO.Path]::IsPathRooted($Path)) { $Path } else { Join-Path $script:RepoRoot $Path }
    $dir = Split-Path -Parent $full
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $script:LogFile = $full
    "===== START $(Get-Date -Format o) =====" | Out-File -FilePath $script:LogFile -Append -Encoding utf8
}

function Write-Log {
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR', 'OK')][string]$Level = 'INFO'
    )
    $line = '[{0}] [{1}] {2}' -f (Get-Date -Format 'HH:mm:ss'), $Level, $Message
    Write-Host $line
    if ($script:LogFile) { $line | Out-File -FilePath $script:LogFile -Append -Encoding utf8 }
    if ($env:GITHUB_STEP_SUMMARY -and $Level -eq 'ERROR') {
        "**ERROR:** $Message" | Out-File -FilePath $env:GITHUB_STEP_SUMMARY -Append -Encoding utf8
    }
}

function Read-Config {
    $path = Join-Path $script:RepoRoot 'config.json'
    if (-not (Test-Path $path)) { throw "config.json missing at $path" }
    return Get-Content $path -Raw | ConvertFrom-Json
}

function Assert-Path {
    param([Parameter(Mandatory)][string]$Path, [string]$What = 'path')
    if (-not (Test-Path -LiteralPath $Path)) { throw "Missing $What`: $Path" }
    return (Resolve-Path -LiteralPath $Path).Path
}

function Invoke-WithRetry {
    param(
        [Parameter(Mandatory)][scriptblock]$Action,
        [int]$Attempts = 3,
        [int]$DelaySeconds = 5,
        [string]$What = 'operation'
    )
    for ($i = 1; $i -le $Attempts; $i++) {
        try {
            return (& $Action)
        }
        catch {
            Write-Log "$What failed (attempt $i/$Attempts): $($_.Exception.Message)" 'WARN'
            if ($i -eq $Attempts) { throw }
            Start-Sleep -Seconds $DelaySeconds
        }
    }
}

function Get-RandomPassword {
    # Upper + lower + digit + symbol, length 19 — clears Server 2025 complexity.
    $raw = [guid]::NewGuid().ToString('N').Substring(0, 14)
    return "Rd-$raw!9aA"
}

function Save-Credentials {
    param(
        [Parameter(Mandatory)][hashtable]$Data,
        [string]$Path = 'credentials.json'
    )
    $full = if ([IO.Path]::IsPathRooted($Path)) { $Path } else { Join-Path $script:RepoRoot $Path }
    $Data | ConvertTo-Json -Depth 6 | Out-File -FilePath $full -Encoding utf8 -Force
    Write-Log "Credentials written to $full" 'OK'
}

function Invoke-Native {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$Arguments = @(),
        [int[]]$OkExit = @(0),
        [string]$What = 'command'
    )
    $p = Start-Process -FilePath $FilePath -ArgumentList $Arguments -Wait -PassThru -NoNewWindow
    if ($OkExit -notcontains $p.ExitCode) {
        throw "$What exited $($p.ExitCode) (expected one of $($OkExit -join ','))"
    }
    return $p.ExitCode
}

function Test-Installed {
    param([Parameter(Mandatory)][string]$Pattern)
    return [bool](Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall' -ErrorAction SilentlyContinue |
        ForEach-Object { Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue } |
        Where-Object { $_.DisplayName -like $Pattern } | Select-Object -First 1)
}
