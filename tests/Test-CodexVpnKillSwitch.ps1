#Requires -Version 7.4
$ErrorActionPreference = 'Stop'

if (-not ($IsWindows -or $IsMacOS)) { throw 'The test requires Windows or macOS.' }

$initialLocation = Join-Path $PSScriptRoot 'MockCodex'
$initialProgramPaths = @(
    Join-Path $initialLocation 'app\ChatGPT.exe'
    Join-Path $initialLocation 'app\resources\codex.exe'
)
$updatedLocation = Join-Path $PSScriptRoot 'MockCodexUpdated'
$updatedProgramPaths = @(
    Join-Path $updatedLocation 'app\ChatGPT.exe'
    Join-Path $updatedLocation 'app\resources\codex.exe'
)
$answers = @('192.0.2.10', $null, '192.0.2.10', '123', '192.0.2.10', '198.51.100.20', '198.51.100.20', '192.0.2.10')

function Get-AppxPackage {
    $state.PackageQueries++
    $location = if ($state.Check -ge 4) { $updatedLocation } else { $initialLocation }
    [pscustomobject]@{ InstallLocation = $location }
}

function Test-Path {
    param([string]$LiteralPath)

    if ($state.Check -eq 4 -and $LiteralPath -eq $updatedProgramPaths[1]) { return $false }
    $LiteralPath -in $initialProgramPaths -or $LiteralPath -in $updatedProgramPaths
}

function Get-NetFirewallProfile {
    [pscustomobject]@{ Enabled = 'True'; AllowLocalFirewallRules = 'True' }
}

function Get-NetFirewallRule {
    param([string]$Name)

    if ($Name -eq 'Codex-VPN-Kill-Switch-Codex' -or $state.Check -ge 5) {
        [pscustomobject]@{ Group = 'Codex-VPN-Kill-Switch' }
    }
}

function New-NetFirewallRule {
    param([string]$Name, [string]$Program, [string]$Enabled, [string]$Direction, [string]$Action, [string]$Group)

    if ($Name -ne 'Codex-VPN-Kill-Switch-ChatGPT' -or $Program -ne $initialProgramPaths[0] -or
        $Direction -ne 'Outbound' -or $Action -ne 'Block' -or $Group -ne 'Codex-VPN-Kill-Switch') {
        throw 'Unexpected outbound rule.'
    }
    $state.Changes += "$($state.Check)-$Enabled-ChatGPT"
}

function Set-NetFirewallRule {
    param([string[]]$Name, [string]$Program, [string]$Enabled)

    if ($Program) {
        $expectedPath = switch ($Name[0]) {
            'Codex-VPN-Kill-Switch-ChatGPT' { $updatedProgramPaths[0] }
            'Codex-VPN-Kill-Switch-Codex' {
                if ($state.Check -eq 0) { $initialProgramPaths[1] } else { $updatedProgramPaths[1] }
            }
        }
        if ($Name.Count -ne 1 -or $Program -ne $expectedPath) {
            throw 'Unexpected existing rule update.'
        }
        $state.Changes += "$($state.Check)-$Enabled-$($Name[0].Split('-')[-1])"
    } else {
        if (($Name -join ',') -ne 'Codex-VPN-Kill-Switch-ChatGPT,Codex-VPN-Kill-Switch-Codex') {
            throw 'Updates must affect only the two Codex rules.'
        }
        $state.Changes += "$($state.Check)-$Enabled"
    }
}

function Get-Command {
    param([string]$Name)

    if ($Name -ne 'littlesnitch') { throw "Unexpected command lookup: $Name" }
    [pscustomobject]@{ Source = 'Invoke-LittleSnitchMock' }
}

function Invoke-LittleSnitchMock {
    param([string]$Command, [string]$Option, [string]$Group)

    if ($Command -ne 'rulegroup' -or $Group -ne 'Codex VPN Kill Switch' -or $Option -notin '--enable', '--disable') {
        throw 'Unexpected Little Snitch command.'
    }
    $global:LASTEXITCODE = 0
    $state.Changes += "$($state.Check)-$($Option -eq '--enable')"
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

$scriptName, $initialBlock, $blockAfterUpdate = if ($IsWindows) {
    'Codex-VPN-Kill-Switch-Windows.ps1', '0-True-ChatGPT,0-True-Codex', '5-True-ChatGPT,5-True-Codex'
} else {
    'Codex-VPN-Kill-Switch-macOS.ps1', '0-True', '6-True'
}
$projectRoot = Split-Path -Parent $PSScriptRoot
foreach ($options in @(@{}, @{ IntervalSeconds = 0.5 })) {
    $state = @{ Check = 0; PackageQueries = 0; Interval = $options.IntervalSeconds ?? 5; Changes = @() }
    try {
        & (Join-Path $projectRoot $scriptName) -ExpectedIp 192.0.2.10 @options
    } catch [OperationCanceledException] {
        $expected = "$initialBlock,1-False,2-True,3-False,4-True,5-False,$blockAfterUpdate,8-False,8-True"
        if (($state.Changes -join ',') -cne $expected) {
            throw "Unexpected firewall state changes: $($state.Changes -join ',')"
        }
        if ($IsWindows -and $state.PackageQueries -ne $answers.Count) {
            throw "Unexpected number of Codex package lookups: $($state.PackageQueries)"
        }
        "PASS: Codex firewall state changes (interval: $($state.Interval) s)"
    }
}
