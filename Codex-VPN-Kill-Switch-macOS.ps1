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

if (-not $IsMacOS) { throw 'This script requires macOS.' }

$littleSnitch = Get-Command littlesnitch -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $littleSnitch) { throw 'The Little Snitch command-line utility was not found.' }

$ruleGroup = 'Codex VPN Kill Switch'
$setBlocked = {
    param([bool]$Enabled)

    $option = if ($Enabled) { '--enable' } else { '--disable' }
    $null = & $littleSnitch.Source rulegroup $option $ruleGroup
    if ($LASTEXITCODE -ne 0) {
        throw "Little Snitch rulegroup $option failed for '$ruleGroup' (exit code $LASTEXITCODE)."
    }
}

& $setBlocked $true
& (Join-Path $PSScriptRoot 'Invoke-VpnCheckLoop.ps1') @PSBoundParameters -SetBlocked $setBlocked
