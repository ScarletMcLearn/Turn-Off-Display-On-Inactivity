# AI Agent Runbook

## Purpose

Windows-only utility. Turns connected displays off after real keyboard/mouse inactivity without locking, sleeping, signing out, or stopping applications.

## Requirements

- Windows 10/11 interactive desktop session.
- Windows PowerShell 5.1 or PowerShell 7 (`pwsh`). No modules, package restore, Node.js, or administrator permission required for normal use.
- Run from a writable checkout. Runtime files are created under `logs\\` and `state\\` and are ignored by Git.

## First-Time Setup

From repository root in PowerShell:

```powershell
pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\Install-Inactivity-Screen-Command.ps1
```

This adds repository directory to current user's `PATH`, not machine `PATH`. Open a new terminal after installation. Then wrapper works from any directory:

```powershell
turn-off-inactive-screen on
turn-off-inactive-screen status
turn-off-inactive-screen off
turn-off-inactive-screen now
```

If global command is not installed, run wrapper from repository root:

```powershell
.\turn-off-inactive-screen.cmd on
```

PowerShell requires `./` or `\\` prefix for executables in current directory. Bare command only works after folder is on `PATH`.

## Configure

Edit only this setting in `Monitor-Inactivity.ps1` for normal timeout changes:

```powershell
$IdleTimeoutSeconds = 60
```

Use positive whole seconds. Example: `300` = five minutes. Do not change Windows sleep, lock, screen-saver, presence-sensing, or sign-in settings unless user explicitly asks.

## Operate

- `on`: starts hidden monitor, then shows live countdown. `Ctrl+C` stops countdown display only; monitor remains running.
- `status`: reports running state/countdown. State file: `state\\InactivityMonitor.status.json`.
- `off`: stops only monitor belonging to this repository. It validates process command line before terminating.
- `now`: sends immediate display-off request.
- Logs: `logs\\InactivityMonitor.log`.

Optional sign-in startup for current user:

```powershell
pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\Install-Inactivity-Monitor-Startup.ps1
```

Remove it with `Uninstall-Inactivity-Monitor-Startup.ps1`.

## Verify

1. Run `turn-off-inactive-screen on`.
2. Run `turn-off-inactive-screen status` in another terminal; expect running state and remaining seconds.
3. Leave keyboard/mouse untouched past configured timeout. Displays should power off.
4. Wake displays with real input. Confirm open apps/processes continue.
5. Run `turn-off-inactive-screen off`; expect monitor stopped.

Targeted syntax check after edits:

```powershell
$files = 'Monitor-Inactivity.ps1','Turn-Off-Display.ps1','Stop-Inactivity-Monitor.ps1','Show-Inactivity-Countdown.ps1','Clear-Stale-Inactivity-State.ps1','Install-Inactivity-Screen-Command.ps1'
foreach ($file in $files) {
  $errors = $null
  [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PWD $file), [ref]$null, [ref]$errors)
  if ($errors.Count) { $errors | ForEach-Object Message; exit 1 }
}
```

## Troubleshoot

- Bare command not found: open a new terminal after PATH install, or run `Get-Command turn-off-inactive-screen`. From repo, use `.\turn-off-inactive-screen.cmd`.
- Stale PID/status: `on` runs `Clear-Stale-Inactivity-State.ps1` before launch. Do not delete an active monitor's state manually.
- `off` refuses process or access denied: do not kill arbitrary PowerShell. Check `state\\InactivityMonitor.pid`, `state\\InactivityMonitor.status.json`, and `logs\\InactivityMonitor.log`. If a verified monitor is owned by elevated session, user must stop it elevated or reboot.
- Display does not turn off: inspect log first. If process reaches display-off command but Windows stays awake, user can run elevated `powercfg /requests`; do not change power settings without approval.
- Display wakes to lock screen: this repo did not lock it. Inspect existing Windows sign-in, Dynamic Lock, screen saver, presence-sensing, and sleep settings.

## Change Guardrails

- Keep `SendMessageTimeout` in `Turn-Off-Display.ps1`; blocking broadcast can hang monitor forever.
- Preserve named mutex, stale-state cleanup, and PID/command-line validation; they prevent duplicate monitors and unrelated process termination.
- Make smallest Windows/PowerShell-only change. No package/dependency setup needed.
- Never run broad process termination, change user power/security settings, or install startup task unless user asks.
