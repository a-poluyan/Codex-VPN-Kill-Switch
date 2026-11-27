#Requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ipaddress]$ExpectedIp,

    [uri]$CheckUrl,

    [double]$IntervalSeconds = 5,

    [Parameter(Mandatory)]
    [scriptblock]$SetBlocked,

    [scriptblock]$RefreshFirewallRules
)

if (-not $CheckUrl) {
    $CheckUrl = if ($ExpectedIp.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetworkV6) {
        'https://api6.ipify.org'
    } else {
        'https://api.ipify.org'
    }
}
$probe = @{
    Uri                      = $CheckUrl
    NoProxy                  = $true
    Headers                  = @{ 'Cache-Control' = 'no-cache' }
    DisableKeepAlive         = $true
    ConnectionTimeoutSeconds = 2
    OperationTimeoutSeconds  = 2
    MaximumRedirection       = 0
    ErrorAction              = 'Stop'
}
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
            & $SetBlocked $shouldBlock
            $blocked = $shouldBlock
        }
        if ($status -ne $lastStatus) {
            Write-Host "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $status Outbound block enabled: $blocked."
            $lastStatus = $status
        }
        Start-Sleep -Seconds $IntervalSeconds
        if ($RefreshFirewallRules -and (& $RefreshFirewallRules)) {
            $blocked = $true
        }
    }
} finally {
    & $SetBlocked $true
}
