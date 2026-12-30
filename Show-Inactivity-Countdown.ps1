#Requires -Version 5.1
<#
Shows the inactivity countdown written by Monitor-Inactivity.ps1.
#>

[CmdletBinding()]
param(
    [switch]$Watch
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$MonitorScript = Join-Path -Path $PSScriptRoot -ChildPath 'Monitor-Inactivity.ps1'
$StateDirectory = Join-Path -Path $PSScriptRoot -ChildPath 'state'
$PidFile = Join-Path -Path $StateDirectory -ChildPath 'InactivityMonitor.pid'
$StatusFile = Join-Path -Path $StateDirectory -ChildPath 'InactivityMonitor.status.json'

function Get-MonitorPid {
    if (-not (Test-Path -LiteralPath $PidFile -PathType Leaf)) {
        return $null
    }

    $pidContent = Get-Content -LiteralPath $PidFile -Raw -ErrorAction SilentlyContinue
    $pidText = if ($null -eq $pidContent) { '' } else { $pidContent.Trim() }
    if (-not $pidText) {
        return $null
    }

    $monitorPid = 0
    if ([int]::TryParse($pidText, [ref]$monitorPid)) {
        return $monitorPid
    }

    return $null
}

function Test-MonitorProcess {
    param(
        [Parameter(Mandatory)][int]$MonitorPid,
        $Status
    )

    $basicProcess = Get-Process -Id $MonitorPid -ErrorAction SilentlyContinue
    if ($null -eq $basicProcess -or $basicProcess.ProcessName -notin @('pwsh', 'powershell')) {
        return $false
    }

    try {
        $process = Get-CimInstance Win32_Process -Filter "ProcessId = $MonitorPid" -ErrorAction Stop
        $commandLine = [string]$process.CommandLine
        $expectedPath = [System.IO.Path]::GetFullPath($MonitorScript)

        if ($commandLine -like "*$expectedPath*") {
            return $true
        }
    }
    catch {
    }

    if ($null -eq $Status -or $Status.Pid -ne $MonitorPid) {
        return $false
    }

    try {
        $statusAgeSeconds = ((Get-Date) - ([datetime]$Status.Timestamp)).TotalSeconds
        return $statusAgeSeconds -le 10
    }
    catch {
        return $false
    }
}

function Get-CountdownStatus {
    if (-not (Test-Path -LiteralPath $StatusFile -PathType Leaf)) {
        return $null
    }

    try {
        return Get-Content -LiteralPath $StatusFile -Raw | ConvertFrom-Json
    }
    catch {
        return $null
    }
}

function Write-Countdown {
    $monitorPid = Get-MonitorPid
    if ($null -eq $monitorPid) {
        Write-Host 'Inactivity monitor stopped.'
        return $false
    }

    $status = Get-CountdownStatus

    if (-not (Test-MonitorProcess -MonitorPid $monitorPid -Status $status)) {
        Write-Host "Inactivity monitor stopped. Stale PID file: $monitorPid"
        return $false
    }

    if ($null -eq $status) {
        Write-Host "Inactivity monitor running. PID: $monitorPid"
        Write-Host 'Countdown status not available yet.'
        return $true
    }

    Write-Host "Inactivity monitor running. PID: $monitorPid"

    if ($status.State -eq 'display-off-command-sent') {
        Write-Host "Display-off already requested for this idle period. Idle: $($status.IdleSeconds) second(s)."
        Write-Host 'Move mouse, click, or press a key to reset countdown.'
        return $true
    }

    if ($status.State -eq 'turning-display-off') {
        Write-Host 'Turning display off now.'
        return $true
    }

    if ($status.State -eq 'display-off-command-failed') {
        Write-Host 'Display-off command failed. Will retry if still idle and display is not known to be off.'
        Write-Host 'Check logs\InactivityMonitor.log.'
        return $true
    }

    Write-Host "Display turns off in $($status.RemainingSeconds) second(s). Idle: $($status.IdleSeconds) / $($status.IdleTimeoutSeconds) second(s)."
    return $true
}

if ($Watch) {
    $attemptsWithoutMonitor = 0

    while ($true) {
        Clear-Host
        $isRunning = Write-Countdown
        Write-Host ''

        if (-not $isRunning) {
            $attemptsWithoutMonitor++
            if ($attemptsWithoutMonitor -ge 5) {
                Write-Host 'Monitor did not start. Check logs\InactivityMonitor.log.'
                exit 1
            }
        }
        else {
            $attemptsWithoutMonitor = 0
            Write-Host 'Press Ctrl+C to stop watching. Monitor keeps running.'
        }

        Start-Sleep -Seconds 1
    }
}
else {
    [void](Write-Countdown)
}
