#Requires -Version 5.1
<#
Stops only the inactivity monitor started from this project directory.

Uses the monitor PID file, then verifies the target process command line includes
this project's Monitor-Inactivity.ps1 path before stopping it. This avoids
terminating unrelated PowerShell processes.
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$MonitorScript = Join-Path -Path $PSScriptRoot -ChildPath 'Monitor-Inactivity.ps1'
$StateDirectory = Join-Path -Path $PSScriptRoot -ChildPath 'state'
$LogDirectory = Join-Path -Path $PSScriptRoot -ChildPath 'logs'
$PidFile = Join-Path -Path $StateDirectory -ChildPath 'InactivityMonitor.pid'
$StatusFile = Join-Path -Path $StateDirectory -ChildPath 'InactivityMonitor.status.json'
$LogFile = Join-Path -Path $LogDirectory -ChildPath 'InactivityMonitor.log'

function Write-StopLog {
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level = 'INFO'
    )

    try {
        New-Item -ItemType Directory -Force -Path $LogDirectory | Out-Null
        $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff zzz'
        Add-Content -LiteralPath $LogFile -Value "$timestamp [$Level] $Message" -Encoding utf8
    }
    catch {
    }
}

function Test-ExpectedMonitorProcess {
    param([Parameter(Mandatory)][int]$MonitorPid)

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

    if (-not (Test-Path -LiteralPath $StatusFile -PathType Leaf)) {
        return $false
    }

    try {
        $status = Get-Content -LiteralPath $StatusFile -Raw | ConvertFrom-Json
        $statusAgeSeconds = ((Get-Date) - ([datetime]$status.Timestamp)).TotalSeconds

        if ($status.Pid -eq $MonitorPid -and $statusAgeSeconds -le 10) {
            return $true
        }

        if ($status.Pid -eq $MonitorPid -and $status.State -in @('turning-display-off', 'display-off-command-sent')) {
            return $true
        }

        return $false
    }
    catch {
        return $false
    }
}

try {
    if (-not (Test-Path -LiteralPath $PidFile -PathType Leaf)) {
        Write-Output 'Inactivity monitor is not running. PID file not found.'
        exit 0
    }

    $pidText = (Get-Content -LiteralPath $PidFile -Raw).Trim()
    $parsedPid = 0
    if (-not [int]::TryParse($pidText, [ref]$parsedPid)) {
        Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
        throw "Invalid PID file content: $PidFile"
    }

    $monitorPid = $parsedPid
    if ($null -eq (Get-Process -Id $monitorPid -ErrorAction SilentlyContinue)) {
        Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
        Write-Output 'Inactivity monitor is not running. Removed stale PID file.'
        exit 0
    }

    if (-not (Test-ExpectedMonitorProcess -MonitorPid $monitorPid)) {
        Write-StopLog "Refused to stop PID $monitorPid because it did not match this project's monitor state." 'WARN'
        throw "Refused to stop PID $monitorPid. It does not appear to be this project's inactivity monitor."
    }

    Stop-Process -Id $monitorPid -ErrorAction Stop
    Wait-Process -Id $monitorPid -Timeout 5 -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $StatusFile -Force -ErrorAction SilentlyContinue
    Write-StopLog "Stop requested for monitor PID $monitorPid."
    Write-Output "Stopped inactivity monitor PID $monitorPid."
}
catch {
    Write-StopLog "Error occurred while stopping monitor: $($_.Exception.Message)" 'ERROR'
    throw
}
