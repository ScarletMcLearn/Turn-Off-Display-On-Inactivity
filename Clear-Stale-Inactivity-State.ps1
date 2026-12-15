#Requires -Version 5.1
<#
Removes stale monitor state before starting a new monitor.
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$MonitorScript = Join-Path -Path $PSScriptRoot -ChildPath 'Monitor-Inactivity.ps1'
$StateDirectory = Join-Path -Path $PSScriptRoot -ChildPath 'state'
$PidFile = Join-Path -Path $StateDirectory -ChildPath 'InactivityMonitor.pid'
$StatusFile = Join-Path -Path $StateDirectory -ChildPath 'InactivityMonitor.status.json'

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

        return $status.Pid -eq $MonitorPid -and $statusAgeSeconds -le 10
    }
    catch {
        return $false
    }
}

if (-not (Test-Path -LiteralPath $PidFile -PathType Leaf)) {
    Remove-Item -LiteralPath $StatusFile -Force -ErrorAction SilentlyContinue
    exit 0
}

$pidContent = Get-Content -LiteralPath $PidFile -Raw -ErrorAction SilentlyContinue
$pidText = if ($null -eq $pidContent) { '' } else { $pidContent.Trim() }
$monitorPid = 0

if ((-not $pidText) -or (-not [int]::TryParse($pidText, [ref]$monitorPid)) -or (-not (Test-ExpectedMonitorProcess -MonitorPid $monitorPid))) {
    Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $StatusFile -Force -ErrorAction SilentlyContinue
}
