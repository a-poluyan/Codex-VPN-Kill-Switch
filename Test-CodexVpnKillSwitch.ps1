#Requires -Version 7.4
$ErrorActionPreference = 'Stop'

if (-not $IsWindows) { throw 'The test requires Windows.' }

$installLocation = Join-Path $PSScriptRoot 'MockCodex'
$programPaths = @(
    Join-Path $installLocation 'app\ChatGPT.exe'
    Join-Path $installLocation 'app\resources\codex.exe'
)
$answers = @('192.0.2.10', $null, '192.0.2.10', '123', '192.0.2.10', '198.51.100.20', '198.51.100.20', '192.0.2.10')

function Get-AppxPackage {
    [pscustomobject]@{ InstallLocation = $installLocation }
}

function Test-Path {
    param([string]$LiteralPath)

    $LiteralPath -in $programPaths
}

function Get-NetFirewallProfile {
    [pscustomobject]@{ Enabled = 'True'; AllowLocalFirewallRules = 'True' }
}

function Get-NetFirewallRule {
    param([string]$Name)

    if ($Name -eq 'Codex-VPN-Kill-Switch-Codex') {
        [pscustomobject]@{ Group = 'Codex-VPN-Kill-Switch' }
    }
}

function New-NetFirewallRule {
    param([string]$Name, [string]$Program, [string]$Enabled, [string]$Direction, [string]$Action, [string]$Group)

    if ($Name -ne 'Codex-VPN-Kill-Switch-ChatGPT' -or $Program -ne $programPaths[0] -or
        $Direction -ne 'Outbound' -or $Action -ne 'Block' -or $Group -ne 'Codex-VPN-Kill-Switch') {
        throw 'Unexpected outbound rule.'
    }
    $state.Changes += "$($state.Check)-$Enabled-ChatGPT"
}

function Set-NetFirewallRule {
    param([string[]]$Name, [string]$Program, [string]$Enabled)

    if ($Program) {
        if ($Name -ne 'Codex-VPN-Kill-Switch-Codex' -or $Program -ne $programPaths[1]) {
            throw 'Unexpected existing rule update.'
        }
        $state.Changes += "$($state.Check)-$Enabled-Codex"
    } else {
        if (($Name -join ',') -ne 'Codex-VPN-Kill-Switch-ChatGPT,Codex-VPN-Kill-Switch-Codex') {
            throw 'Updates must affect only the two Codex rules.'
        }
        $state.Changes += "$($state.Check)-$Enabled"
    }
}

function Invoke-WebRequest {
    param([switch]$NoProxy)

    if (-not $NoProxy) { throw 'Expected a direct IP probe.' }
    $answer = $answers[$state.Check]
    $state.Check++
    if ($null -eq $answer) { throw 'Simulated connection failure.' }
    [pscustomobject]@{ Content = $answer }
}

function Start-Sleep {
    param([double]$Seconds)

    if ($Seconds -ne $state.Interval) { throw "Unexpected check interval: $Seconds" }
    if ($state.Check -eq $answers.Count) { throw [OperationCanceledException]::new('Test completed') }
}

foreach ($options in @(@{}, @{ IntervalSeconds = 0.5 })) {
    $state = @{ Check = 0; Interval = $options.IntervalSeconds ?? 5; Changes = @() }
    try {
        & (Join-Path $PSScriptRoot 'Codex-VPN-Kill-Switch.ps1') -ExpectedIp 192.0.2.10 @options
    } catch [OperationCanceledException] {
        $expected = '0-True-ChatGPT,0-True-Codex,1-False,2-True,3-False,4-True,5-False,6-True,8-False,8-True'
        if (($state.Changes -join ',') -cne $expected) {
            throw "Unexpected firewall state changes: $($state.Changes -join ',')"
        }
        "PASS: Codex firewall state changes (interval: $($state.Interval) s)"
    }
}
