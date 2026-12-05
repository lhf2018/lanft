<#
.SYNOPSIS
  Add inbound Windows Firewall rules for LanFT. Must run as Administrator.

.DESCRIPTION
  Opens inbound TCP 53317 (file transfer) and UDP 53319 (device discovery) on
  every network profile (Domain / Private / Public), so switching the network
  between private and public no longer breaks transfers.

  Idempotent: rules with the same display names are removed and re-created.

.PARAMETER TransferPort    Peer transfer port (default 53317)
.PARAMETER DiscoveryPort   UDP discovery port (default 53319)
.PARAMETER LogPath         Optional file to write a result log to
#>
[CmdletBinding()]
param(
  [int]$TransferPort = 53317,
  [int]$DiscoveryPort = 53319,
  [string]$LogPath
)

$ErrorActionPreference = 'Stop'
$lines = @()

function Note([string]$Message) {
  $script:lines += $Message
  Write-Host $Message
}

function Save-Log {
  if ($LogPath) {
    ($script:lines -join [Environment]::NewLine) | Out-File -FilePath $LogPath -Encoding UTF8
  }
}

try {
  $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
  if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'This script must run as Administrator.'
  }

  $rules = @(
    @{ Name = "LanFT TCP $TransferPort"; Proto = 'TCP'; Port = $TransferPort },
    @{ Name = "LanFT UDP $DiscoveryPort"; Proto = 'UDP'; Port = $DiscoveryPort }
  )

  foreach ($r in $rules) {
    Remove-NetFirewallRule -DisplayName $r.Name -ErrorAction SilentlyContinue
    $newRule = @{
      DisplayName = $r.Name
      Description = 'LanFT LAN file transfer'
      Direction   = 'Inbound'
      Action      = 'Allow'
      Protocol    = $r.Proto
      LocalPort   = $r.Port
      Profile     = 'Any'
      Enabled     = 'True'
    }
    New-NetFirewallRule @newRule | Out-Null
    Note ('added: {0} ({1} port {2}, all profiles)' -f $r.Name, $r.Proto, $r.Port)
  }

  Note 'DONE'
  Save-Log
  exit 0
}
catch {
  Note ('ERROR: ' + $_.Exception.Message)
  Save-Log
  exit 1
}
