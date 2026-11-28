# Bootstrap.ps1 — one-shot orchestrator for the Windows runner.
# Fixed: self-contained, fail-loud, no raw.githubusercontent at runtime.
param(
    [string]$Password = $env:RD_PASSWORD
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/Common.ps1"

$cfg = Read-Config
Initialize-Log $cfg.logPath

function Main {
    Write-Log "Bootstrap starting on $([Environment]::OSVersion.VersionString)" 'INFO'

    $artifactsDir = Join-Path $script:RepoRoot $cfg.artifactsDir
    if (-not (Test-Path $artifactsDir)) { New-Item -ItemType Directory -Path $artifactsDir -Force | Out-Null }

    # 1. Password: secret > config > generated. Single source of truth.
    if (-not $Password) { $Password = $cfg.password }
    if (-not $Password) { $Password = Get-RandomPassword }
    Write-Log "Using password source: $(if ($env:RD_PASSWORD) {'env'} elseif ($cfg.password) {'config'} else {'generated'})"

    # 2. Python deps (pinned). Non-fatal: silent MSI / AnyDesk still work without them.
    $req = Join-Path $script:RepoRoot 'requirements.txt'
    if (Test-Path $req) {
        try {
            Invoke-WithRetry -What 'pip install' -Action {
                python -m pip install --quiet --disable-pip-version-check -r $req
            }
        }
        catch { Write-Log "pip install failed (GUI fallback may be limited): $($_.Exception.Message)" 'WARN' }
    }

    # 3. Runtime deps. Non-fatal.
    try {
        Invoke-WithRetry -What 'vcredist' -Attempts 2 -Action {
            choco install vcredist-all -y --no-progress
        }
    }
    catch { Write-Log "vcredist failed: $($_.Exception.Message)" 'WARN' }

    $result = @{
        password = $Password
        tools    = @{}
        started  = (Get-Date).ToString('o')
        host     = $env:COMPUTERNAME
    }

    # 4. LiteManager
    if ($cfg.tools.liteManager) {
        try {
            & "$PSScriptRoot/Install-LiteManager.ps1" -Password $Password -WorkDir $artifactsDir
            $idFile = Join-Path $artifactsDir 'litemanager.id'
            $id = if (Test-Path $idFile) { (Get-Content $idFile -Raw).Trim() } else { $null }
            $result.tools.liteManager = @{ id = "$id"; ok = [bool]$id }
            if ($id) { Write-Log "LiteManager ID: $id" 'OK' } else { Write-Log 'LiteManager produced no ID' 'ERROR' }
        }
        catch {
            Write-Log "LiteManager failed: $($_.Exception.Message)" 'ERROR'
            $result.tools.liteManager = @{ ok = $false; error = $_.Exception.Message }
        }
    }

    # 5. AnyDesk
    if ($cfg.tools.anyDesk) {
        try {
            & "$PSScriptRoot/Install-AnyDesk.ps1" -Password $Password -WorkDir $artifactsDir
            $idFile = Join-Path $artifactsDir 'anydesk.id'
            $adid = if (Test-Path $idFile) { (Get-Content $idFile -Raw).Trim() } else { $null }
            $result.tools.anyDesk = @{ id = "$adid"; ok = [bool]$adid }
            if ($adid) { Write-Log "AnyDesk ID: $adid" 'OK' } else { Write-Log 'AnyDesk produced no ID' 'ERROR' }
        }
        catch {
            Write-Log "AnyDesk failed: $($_.Exception.Message)" 'ERROR'
            $result.tools.anyDesk = @{ ok = $false; error = $_.Exception.Message }
        }
    }

    $result.finished = (Get-Date).ToString('o')
    Save-Credentials -Data $result -Path 'credentials.json'

    if ($env:GITHUB_STEP_SUMMARY) {
        $lines = @('## Remote Desktop ready', '', '| Tool | ID |', '| --- | --- |')
        if ($result.tools.ContainsKey('liteManager') -and $result.tools.liteManager.ContainsKey('id')) {
            $lines += "| LiteManager | $($result.tools.liteManager.id) |"
        }
        if ($result.tools.ContainsKey('anyDesk') -and $result.tools.anyDesk.ContainsKey('id')) {
            $lines += "| AnyDesk | $($result.tools.anyDesk.id) |"
        }
        $lines += '', "Password: ``$Password``"
        $lines | Out-File -FilePath $env:GITHUB_STEP_SUMMARY -Append -Encoding utf8
    }

    $anyOk = ($result.tools.Values | Where-Object { $_.ContainsKey('ok') -and $_.ok }).Count -gt 0
    if (-not $anyOk) { throw 'No remote tool came up. See logs.' }
    Write-Log 'Bootstrap complete.' 'OK'
}

Main
