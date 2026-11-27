#Requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ipaddress]$ExpectedIp,

    [ValidateScript({ $_.IsAbsoluteUri -and $_.Scheme -eq 'https' })]
    [uri]$CheckUrl,

    [ValidateRange(0.001, 2147483.0)]
    [double]$IntervalSeconds
)

if (-not $IsWindows) { throw 'Codex VPN Kill Switch requires Windows.' }

$profiles = @(Get-NetFirewallProfile -PolicyStore ActiveStore -ErrorAction Stop)
if (-not $profiles -or ($profiles | Where-Object { $_.Enabled -ne 'True' -or $_.AllowLocalFirewallRules -eq 'False' })) {
    throw 'Enable Windows Firewall and local firewall rules for all network profiles.'
}

$ruleGroup = 'Codex-VPN-Kill-Switch'
$programs = [ordered]@{
    ChatGPT = 'app\ChatGPT.exe'
    Codex   = 'app\resources\codex.exe'
}
$ruleNames = @($programs.Keys | ForEach-Object { "$ruleGroup-$_" })
$ruleSelection = @{ Name = $ruleNames; PolicyStore = 'PersistentStore'; ErrorAction = 'Stop' }
$firewall = @{ InstallLocation = $null }

$refreshRules = {
    $package = Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction SilentlyContinue
    if (-not $package) { return $false }
    $installLocation = $package.InstallLocation
    if (-not $installLocation -or $installLocation -eq $firewall.InstallLocation) { return $false }

    $programPaths = [ordered]@{}
    foreach ($program in $programs.GetEnumerator()) {
        $path = Join-Path $installLocation $program.Value
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
        $programPaths[$program.Key] = $path
    }

    foreach ($program in $programPaths.GetEnumerator()) {
        $rule = @{
            Name        = "$ruleGroup-$($program.Key)"
            Program     = $program.Value
            PolicyStore = 'PersistentStore'
            Direction   = 'Outbound'
            Action      = 'Block'
            Profile     = 'Any'
            Enabled     = 'True'
            ErrorAction = 'Stop'
        }
        $existing = Get-NetFirewallRule -Name $rule.Name -PolicyStore $rule.PolicyStore -ErrorAction SilentlyContinue
        if ($existing) {
            if ($existing.Group -ne $ruleGroup) { throw "Unexpected owner of firewall rule $($rule.Name)." }
            Set-NetFirewallRule @rule
        } else {
            $null = New-NetFirewallRule @rule -DisplayName "Codex VPN Kill Switch ($($program.Key))" -Group $ruleGroup
        }
    }
    if ($firewall.InstallLocation) { Write-Host 'Updated the Codex executable paths in the firewall rules.' }
    $firewall.InstallLocation = $installLocation
    return $true
}

if (-not (& $refreshRules)) { throw 'The Codex desktop package or its executables were not found.' }

$setBlocked = {
    param([bool]$Enabled)

    Set-NetFirewallRule @ruleSelection -Enabled ([string]$Enabled)
}

& (Join-Path $PSScriptRoot 'Invoke-VpnCheckLoop.ps1') @PSBoundParameters -SetBlocked $setBlocked -RefreshFirewallRules $refreshRules
