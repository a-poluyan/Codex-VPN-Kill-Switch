#Requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ipaddress]$ExpectedIp,

    [ValidateScript({ $_.IsAbsoluteUri -and $_.Scheme -eq 'https' })]
    [uri]$CheckUrl,

    [ValidateRange(0.001, 2147483.0)]
    [double]$IntervalSeconds = 5
)

if (-not $IsWindows) { throw 'Codex VPN Kill Switch requires Windows.' }

$package = Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction Stop
if (-not $package.InstallLocation) { throw 'The Codex desktop package was not found.' }

$programs = [ordered]@{
    ChatGPT = Join-Path $package.InstallLocation 'app\ChatGPT.exe'
    Codex   = Join-Path $package.InstallLocation 'app\resources\codex.exe'
}
foreach ($path in $programs.Values) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Codex executable was not found: $path"
    }
}

$profiles = @(Get-NetFirewallProfile -PolicyStore ActiveStore -ErrorAction Stop)
if (-not $profiles -or ($profiles | Where-Object { $_.Enabled -ne 'True' -or $_.AllowLocalFirewallRules -eq 'False' })) {
    throw 'Enable Windows Firewall and local firewall rules for all network profiles.'
}

$ruleGroup = 'Codex-VPN-Kill-Switch'
$ruleNames = @(
    foreach ($program in $programs.GetEnumerator()) {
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
        $rule.Name
    }
)

if (-not $CheckUrl) {
    $CheckUrl = if ($ExpectedIp.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetworkV6) {
        'https://api6.ipify.org'
    } else {
        'https://api.ipify.org'
    }
}
$probe = @{
    Uri                       = $CheckUrl
    NoProxy                   = $true
    Headers                   = @{ 'Cache-Control' = 'no-cache' }
    DisableKeepAlive          = $true
    ConnectionTimeoutSeconds  = 2
    OperationTimeoutSeconds   = 2
    MaximumRedirection        = 0
    ErrorAction               = 'Stop'
}
$ruleSelection = @{ Name = $ruleNames; PolicyStore = 'PersistentStore'; ErrorAction = 'Stop' }
$blocked = $true
$lastStatus = ''
Write-Host 'Codex VPN Kill Switch started. Outbound connections blocked until the VPN IP is confirmed.'

try {
    while ($true) {
        $verified = $false
        $currentIp = $null
        try {
            $response = Invoke-WebRequest @probe
            $body = ([string]$response.Content).Trim()
            if (-not [ipaddress]::TryParse($body, [ref]$currentIp) -or
                ($currentIp.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork -and $body -ne $currentIp.ToString())) {
                $status = 'IP check returned an invalid response.'
            } elseif ($ExpectedIp.Equals($currentIp)) {
                $verified = $true
                $status = 'Expected VPN IP confirmed.'
            } else {
                $status = 'IP differs from the expected VPN IP.'
            }
        } catch {
            $status = "IP check failed: $($_.Exception.Message)"
        }

        $shouldBlock = -not $verified
        if ($shouldBlock -ne $blocked) {
            Set-NetFirewallRule @ruleSelection -Enabled ([string]$shouldBlock)
            $blocked = $shouldBlock
        }
        if ($status -ne $lastStatus) {
            Write-Host "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $status Outbound block enabled: $blocked."
            $lastStatus = $status
        }
        Start-Sleep -Seconds $IntervalSeconds
    }
} finally {
    Set-NetFirewallRule @ruleSelection -Enabled True
}
