# Remote Desktop Control

Spin up a Windows environment on a GitHub Actions runner and connect with LiteManager / AnyDesk.

Self-contained. No raw.githubusercontent fetches at runtime. Fail-loud. Hardened GUI fallback.

## How it works

```
runner boots
  └─ scripts/Bootstrap.ps1
       ├─ pip install (pinned)
       ├─ choco vcredist-all
       ├─ Install-LiteManager.ps1   → download → tar-extract → silent MSI → ID
       ├─ Install-AnyDesk.ps1       → choco → --get-id → --set-password
       └─ writes credentials.json
  └─ show.bat                       → prints IDs + password
  └─ scripts/Keep-Alive.ps1         → no sleep/lock, restart services, self-stop
  └─ artifact upload                → logs + artifacts
```

## Run

1. Push this repo (or your fork).
2. Actions → **Remote Desktop** → Run workflow.
3. Read the job summary / `show.bat` step output for IDs and the password.
4. Connect with LiteManager or AnyDesk.

## Configuration

`config.json`:

| key | meaning |
| --- | --- |
| `tools.liteManager` | install LiteManager |
| `tools.anyDesk` | install AnyDesk |
| `password` | static password; empty = generated per run |
| `liteManagerUrl` | installer source |
| `keepAlive.maxRuntimeMinutes` | stop cleanly before the 6h cap |
| `keepAlive.killProcesses` | processes to kill on sight |

Password precedence: `RD_PASSWORD` secret → `config.json` → generated.

## What changed vs. the original

- **Extraction fixed.** `Expand-Archive` breaks on Server 2025 / pwsh 7. Now uses `tar` with a `.NET ZipFile` fallback. This was the original failure.
- **Password policy.** Generated/compliant passwords (upper+lower+digit+symbol, 19 chars) — Server 2025 rejects lowercase-only.
- **No blind clicks.** GUI fallback waits for real windows, clicks by control name, keyboard fallback, bounded loops, screenshots on failure.
- **No runtime GitHub fetch.** Everything ships in the repo.
- **Single password source.** No more mismatch between installer and log.
- **Fail loud.** Missing MSI / no ID / no tool → non-zero exit and artifact logs.
- **Real keep-alive.** Disables sleep/lock, restarts services, logs CPU outliers, exits before the hard cap.
- **Hygiene.** `credentials.json`, logs, artifacts gitignored. Pinned deps. Concurrency guard.

## Requirements

- Windows runner with an interactive desktop (GitHub `windows-latest`, Azure public project, AppVeyor).
- Python 3, Chocolatey (both present on hosted runners).

## Notes

- Ephemeral: destroyed when the job ends. Save work before the cap.
- Free-tier job max is 6h; keep-alive defaults to 330 min.
