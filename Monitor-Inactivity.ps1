#Requires -Version 5.1
<#
Monitors real Windows keyboard/mouse inactivity and turns off displays after the
configured timeout. This script keeps running until stopped.

It never locks Windows, starts the screen saver, sleeps, hibernates, signs out,
shuts down, or simulates user input. Display power-off is delegated to
Turn-Off-Display.ps1 in this same directory.
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Change this value to adjust the inactivity threshold.
$IdleTimeoutSeconds = 60

# Polling every 1-2 seconds is responsive without busy looping.
$PollIntervalSeconds = 1

$ProjectName = 'WindowsDisplayOffInactivityMonitor'
$DisplayOffScript = Join-Path -Path $PSScriptRoot -ChildPath 'Turn-Off-Display.ps1'
$StateDirectory = Join-Path -Path $PSScriptRoot -ChildPath 'state'
$LogDirectory = Join-Path -Path $PSScriptRoot -ChildPath 'logs'
$PidFile = Join-Path -Path $StateDirectory -ChildPath 'InactivityMonitor.pid'
$StatusFile = Join-Path -Path $StateDirectory -ChildPath 'InactivityMonitor.status.json'
$LogFile = Join-Path -Path $LogDirectory -ChildPath 'InactivityMonitor.log'
$MaxLogBytes = 1MB
$DisplayOffState = $null
$mutex = $null
$ownsMutex = $false
$CurrentProcessId = [System.Diagnostics.Process]::GetCurrentProcess().Id

function Get-StableNameHash {
    param([Parameter(Mandatory)][string]$Text)

    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text.ToUpperInvariant())
    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hashBytes = $sha256.ComputeHash($bytes)
        $hex = ($hashBytes | ForEach-Object { $_.ToString('x2') }) -join ''
        return $hex.Substring(0, 16)
    }
    finally {
        $sha256.Dispose()
    }
}

function Initialize-Directories {
    New-Item -ItemType Directory -Force -Path $StateDirectory | Out-Null
    New-Item -ItemType Directory -Force -Path $LogDirectory | Out-Null
}

function Write-MonitorLog {
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level = 'INFO'
    )

    try {
        if (Test-Path -LiteralPath $LogFile) {
            $length = (Get-Item -LiteralPath $LogFile).Length
            if ($length -gt $MaxLogBytes) {
                $oldLog = "$LogFile.old"
                Remove-Item -LiteralPath $oldLog -Force -ErrorAction SilentlyContinue
                Move-Item -LiteralPath $LogFile -Destination $oldLog -Force
            }
        }

        $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff zzz'
        Add-Content -LiteralPath $LogFile -Value "$timestamp [$Level] $Message" -Encoding utf8
    }
    catch {
        # Logging must never keep the monitor from doing its main job.
    }
}

function Add-IdleNativeType {
    if ('DisplayOffIdle.NativeMethods' -as [type]) {
        return
    }

    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace DisplayOffIdle
{
    public static class NativeMethods
    {
        public const uint ES_DISPLAY_REQUIRED = 0x00000002;

        [StructLayout(LayoutKind.Sequential)]
        private struct LASTINPUTINFO
        {
            public uint cbSize;
            public uint dwTime;
        }

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);

        [DllImport("kernel32.dll")]
        private static extern uint GetTickCount();

        [DllImport("kernel32.dll")]
        public static extern uint SetThreadExecutionState(uint esFlags);

        public static uint GetIdleMilliseconds()
        {
            LASTINPUTINFO lastInput = new LASTINPUTINFO();
            lastInput.cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO));

            if (!GetLastInputInfo(ref lastInput))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(), "GetLastInputInfo failed.");
            }

            uint now = GetTickCount();
            return unchecked(now - lastInput.dwTime);
        }
    }
}
'@
}

function Start-InputListener {
    $references = @('System.Windows.Forms.dll')
    if ($PSVersionTable.PSEdition -eq 'Core') {
        $references += 'System.Threading.dll', 'System.Threading.Thread.dll',
            'System.ComponentModel.Primitives.dll', 'Microsoft.Win32.Primitives.dll'
        if (Test-Path (Join-Path $PSHOME 'System.Windows.Forms.Primitives.dll')) {
            $references += 'System.Windows.Forms.Primitives.dll'
        }
    }
    Add-Type -Path (Join-Path $PSScriptRoot 'InputWindow.cs') -ReferencedAssemblies $references
    $listener = [DisplayOffIdle.InputWindow]::new()
    $listener.Start()
    return $listener
}

function Get-IdleTimeSeconds {
    if ($null -ne $script:listener) {
        try { return $script:listener.GetIdleSeconds() }
        catch {
            Write-MonitorLog "Input listener stopped. Using session idle time. $_" 'WARN'
            $script:listener = $null
        }
    }
    $idleMilliseconds = [DisplayOffIdle.NativeMethods]::GetIdleMilliseconds()
    return [double]$idleMilliseconds / 1000.0
}

function Request-DisplayWake {
    try {
        # Reset the display idle timer once, after the user returns.
        $previousState = [DisplayOffIdle.NativeMethods]::SetThreadExecutionState(
            [DisplayOffIdle.NativeMethods]::ES_DISPLAY_REQUIRED
        )
        if ($previousState -eq 0) {
            throw 'SetThreadExecutionState returned zero.'
        }

        Write-MonitorLog 'User activity detected after display-off attempt. Display wake requested.'
    }
    catch {
        Write-MonitorLog "Display wake request failed after user activity: $($_.Exception.Message)" 'WARN'
    }
}

function Set-MonitorStatus {
    param(
        [Parameter(Mandatory)][double]$IdleSeconds,
        [Parameter(Mandatory)][string]$State
    )

    $remainingSeconds = [math]::Max(0, [int][math]::Ceiling($IdleTimeoutSeconds - $IdleSeconds))

    $status = [ordered]@{
        Timestamp = (Get-Date).ToString('o')
        Pid = $CurrentProcessId
        State = $State
        IdleSeconds = [int][math]::Floor($IdleSeconds)
        IdleTimeoutSeconds = $IdleTimeoutSeconds
        RemainingSeconds = $remainingSeconds
        DisplayTurnedOffForCurrentIdlePeriod = ($DisplayOffState -eq 'display-off-command-sent')
    }

    $tempFile = "$StatusFile.tmp"

    try {
        $status | ConvertTo-Json -Compress | Set-Content -LiteralPath $tempFile -Encoding utf8
        Move-Item -LiteralPath $tempFile -Destination $StatusFile -Force
    }
    catch {
        Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
        Write-MonitorLog "Failed to update countdown status: $($_.Exception.Message)" 'WARN'
    }
}

function Start-DisplayOffScript {
    Write-MonitorLog "Idle threshold reached ($IdleTimeoutSeconds seconds)."
    Write-MonitorLog "Calling display-off script: $DisplayOffScript"

    try {
        & $DisplayOffScript
        $exitCode = if ($null -eq $LASTEXITCODE) { 0 } else { $LASTEXITCODE }

        if ($exitCode -ne 0) {
            Write-MonitorLog "Display-off script exited with code $exitCode." 'ERROR'
            return $false
        }

        Write-MonitorLog "Display-off script exited with code 0."
        return $true
    }
    catch {
        Write-MonitorLog "Display-off script failed: $($_.Exception.Message)" 'ERROR'
        return $false
    }
}

try {
    Initialize-Directories

    if (-not (Test-Path -LiteralPath $DisplayOffScript -PathType Leaf)) {
        Initialize-Directories
        Write-MonitorLog "Missing required script: $DisplayOffScript" 'ERROR'
        throw "Missing required script: $DisplayOffScript"
    }

    $hash = Get-StableNameHash -Text $PSScriptRoot
    $mutexName = "Local\$ProjectName-$hash"
    $mutex = [System.Threading.Mutex]::new($true, $mutexName, [ref]$ownsMutex)

    if (-not $ownsMutex) {
        Write-MonitorLog "Duplicate instance prevented."
        exit 0
    }

    Set-Content -LiteralPath $PidFile -Value $CurrentProcessId -Encoding ascii
    Write-MonitorLog "Monitor started. PID=$CurrentProcessId, idle timeout=$IdleTimeoutSeconds seconds, poll interval=$PollIntervalSeconds seconds."
    Set-MonitorStatus -IdleSeconds 0 -State 'counting'

    Add-IdleNativeType
    $listener = $null
    try {
        $listener = Start-InputListener
        Write-MonitorLog 'Monitoring raw keyboard/mouse activity and session display state.'
    }
    catch {
        Write-MonitorLog "Using session idle time. Input listener unavailable: $_" 'WARN'
    }
    $sinceAttempt = [Diagnostics.Stopwatch]::new()
    $awakeSince = [Diagnostics.Stopwatch]::new()
    while ($true) {
        $idleSeconds = Get-IdleTimeSeconds

        if ($null -ne $listener -and $listener.DisplayState -gt 0) {
            $awakeSince.Start()
        }
        else {
            $awakeSince.Reset()
        }

        if ($idleSeconds -ge $IdleTimeoutSeconds) {
            # Allow input to arrive after a wake. Never rebroadcast while known off.
            $retry = $sinceAttempt.Elapsed.TotalSeconds -ge 10 -and (
                $awakeSince.Elapsed.TotalSeconds -ge 3 -or
                ($DisplayOffState -eq 'display-off-command-failed' -and
                    ($null -eq $listener -or $listener.DisplayState -lt 0))
            )
            if ($null -eq $DisplayOffState -or $retry) {
                if ($null -ne $DisplayOffState) {
                    Write-MonitorLog 'Still idle without confirmed display-off. Retrying.'
                }
                Set-MonitorStatus -IdleSeconds $idleSeconds -State 'turning-display-off'
                if ((Get-IdleTimeSeconds) -lt $IdleTimeoutSeconds) { continue }
                $DisplayOffState = if (Start-DisplayOffScript) {
                    'display-off-command-sent'
                }
                else {
                    'display-off-command-failed'
                }
                $sinceAttempt.Restart()
                $awakeSince.Reset()
            }
            Set-MonitorStatus -IdleSeconds $idleSeconds -State $DisplayOffState
        }
        else {
            if ($null -ne $DisplayOffState) {
                if ($null -ne $listener) { Request-DisplayWake }
                $DisplayOffState = $null
            }

            Set-MonitorStatus -IdleSeconds $idleSeconds -State 'counting'
        }

        Start-Sleep -Seconds $PollIntervalSeconds
    }
}
catch {
    Write-MonitorLog "Error occurred: $($_.Exception.Message)" 'ERROR'
    throw
}
finally {
    Write-MonitorLog "Monitor stopped."

    if (Test-Path -LiteralPath $PidFile) {
        $pidText = Get-Content -LiteralPath $PidFile -Raw -ErrorAction SilentlyContinue
        if ($pidText -and ($pidText.Trim() -eq [string]$CurrentProcessId)) {
            Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
        }
    }

    if (Test-Path -LiteralPath $StatusFile) {
        Remove-Item -LiteralPath $StatusFile -Force -ErrorAction SilentlyContinue
    }

    if ($ownsMutex -and $null -ne $mutex) {
        $mutex.ReleaseMutex()
    }

    if ($null -ne $mutex) {
        $mutex.Dispose()
    }
}
