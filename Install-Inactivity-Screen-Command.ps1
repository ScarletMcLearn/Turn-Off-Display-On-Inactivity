#Requires -Version 5.1
<#
Adds this project's command-wrapper folder to the current user's PATH. This
makes turn-off-inactive-screen.cmd available by name in newly opened PowerShell
and Command Prompt sessions without changing the machine-wide PATH.
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$commandName = 'turn-off-inactive-screen.cmd'
$commandPath = Join-Path -Path $PSScriptRoot -ChildPath $commandName

if (-not (Test-Path -LiteralPath $commandPath -PathType Leaf)) {
    throw "Missing required command wrapper: $commandPath"
}

$userEnvironmentKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
if ($null -eq $userEnvironmentKey) {
    throw 'Unable to open current-user environment settings for writing.'
}

try {
    $existingPath = [string]$userEnvironmentKey.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    $pathParts = @($existingPath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $alreadyPresent = $pathParts | Where-Object { $_.TrimEnd('\\') -ieq $PSScriptRoot.TrimEnd('\\') }

    if ($alreadyPresent) {
        Write-Output "Current-user PATH already contains: $PSScriptRoot"
        exit 0
    }

    $updatedPath = @($pathParts + $PSScriptRoot) -join ';'
    $userEnvironmentKey.SetValue('Path', $updatedPath, [Microsoft.Win32.RegistryValueKind]::ExpandString)
}
finally {
    $userEnvironmentKey.Dispose()
}

Add-Type -Namespace Native -Name EnvironmentChange -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll", SetLastError = true, CharSet = System.Runtime.InteropServices.CharSet.Auto)]
public static extern System.IntPtr SendMessageTimeout(
    System.IntPtr hWnd, uint Msg, System.UIntPtr wParam, string lParam,
    uint fuFlags, uint uTimeout, out System.UIntPtr lpdwResult);
'@

$result = [System.UIntPtr]::Zero
[void][Native.EnvironmentChange]::SendMessageTimeout(
    [System.IntPtr]0xffff,
    0x001A,
    [System.UIntPtr]::Zero,
    'Environment',
    0x0002,
    5000,
    [ref]$result)

Write-Output "Added to current-user PATH: $PSScriptRoot"
Write-Output 'Open a new terminal, then run: turn-off-inactive-screen on'
