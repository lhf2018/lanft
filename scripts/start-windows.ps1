<#
.SYNOPSIS
  Start, restart or stop LanFT on Windows with one command.

.DESCRIPTION
  Launches agent\lanft.exe detached (hidden console, log written to agent\lanft.log)
  so it keeps running after the terminal is closed, waits until the local UI answers,
  then reports the device name, save folder and ports.

  If an instance is already listening on -LocalPort it is reused instead of starting
  a second copy (use -Restart to force a fresh one).

.PARAMETER Name          Display name (default: machine host name)
.PARAMETER SaveDir       Download folder (default: %USERPROFILE%\Downloads\LanFT)
.PARAMETER TransferPort  Peer transfer port (default 53317)
.PARAMETER LocalPort     Local UI port (default 53318)
.PARAMETER DiscoveryPort UDP discovery port (default 53319)
.PARAMETER NoOpen        Do not open the browser
.PARAMETER Restart       Stop the instance on -LocalPort, then start it again
.PARAMETER Stop          Only stop the instance on -LocalPort, do not start
.PARAMETER Build         Rebuild lanft.exe (copies web\dist, runs go build) before starting
.PARAMETER WaitSeconds   How long to wait for the UI to come up (default 15)

.EXAMPLE
  .\scripts\start-windows.ps1
.EXAMPLE
  .\scripts\start-windows.ps1 -Restart
.EXAMPLE
  .\scripts\start-windows.ps1 -Name Beta -NoOpen -TransferPort 53417 -LocalPort 53418 -DiscoveryPort 53419
#>
[CmdletBinding()]
param(
  [string]$Name,
  [string]$SaveDir,
  [int]$TransferPort = 53317,
  [int]$LocalPort = 53318,
  [int]$DiscoveryPort = 53319,
  [switch]$NoOpen,
  [switch]$Restart,
  [switch]$Stop,
  [switch]$Build,
  [int]$WaitSeconds = 15
)

$ErrorActionPreference = 'Stop'

$root = Resolve-Path (Join-Path $PSScriptRoot '..')
$exe = Join-Path $root 'agent\lanft.exe'
# Keep one log per UI port so two test instances do not overwrite each other.
# lanft writes through Go's log package -> stderr, so the stderr file is the real log.
$logBase = if ($LocalPort -eq 53318) { 'lanft' } else { "lanft-$LocalPort" }
$logErr = Join-Path $root "agent\$logBase.log"
$logOut = Join-Path $root "agent\$logBase.out.log"
$uiUrl = "http://127.0.0.1:$LocalPort/"

function Get-LanftInstance {
  # Only look at processes whose -local-port matches this invocation, so a second
  # test instance on other ports is left alone.
  $found = @()
  try {
    $procs = @(Get-CimInstance Win32_Process -Filter "Name = 'lanft.exe'" -ErrorAction SilentlyContinue)
  } catch {
    $procs = @()
  }
  foreach ($p in $procs) {
    $port = 53318
    if ($p.CommandLine -and $p.CommandLine -match '-local-port\s+"?(\d+)') {
      $port = [int]($Matches[1])
    }
    if ($port -eq $LocalPort) {
      $found += [pscustomobject]@{ Id = [int]$p.ProcessId; CommandLine = $p.CommandLine }
    }
  }
  return $found
}

function Wait-LanftUi {
  param([int]$Seconds)
  $deadline = (Get-Date).AddSeconds($Seconds)
  while ((Get-Date) -lt $deadline) {
    try {
      $r = Invoke-WebRequest -Uri $uiUrl -UseBasicParsing -TimeoutSec 2
      if ($r.StatusCode -eq 200) { return $true }
    } catch { }
    Start-Sleep -Milliseconds 250
  }
  return $false
}

function Show-LanftState {
  param([int]$ProcessId)
  Write-Host ("LanFT is running  (PID {0})" -f $ProcessId) -ForegroundColor Green
  Write-Host ("  UI          : {0}" -f $uiUrl)
  Write-Host ("  Name        : {0}" -f $Name)
  Write-Host ("  Save folder : {0}" -f $SaveDir)
  Write-Host ("  Ports       : transfer {0} / local {1} / discovery {2}" -f $TransferPort, $LocalPort, $DiscoveryPort)
  Write-Host ("  Log         : {0}" -f $logErr)
}

function Read-LanftInfo {
  try {
    $state = Invoke-RestMethod -Uri "$uiUrl/api/state" -TimeoutSec 3
    if ($state.me.name) { $script:Name = $state.me.name }
    if ($state.settings.saveDir) { $script:SaveDir = $state.settings.saveDir }
  } catch { }
}

function Stop-LanftInstance {
  $running = @(Get-LanftInstance)
  foreach ($p in $running) {
    Write-Host ("Stopping lanft.exe (PID {0}) ..." -f $p.Id)
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
  }
  if ($running.Count -gt 0) { Start-Sleep -Milliseconds 600 }
  return $running.Count
}

# ---------------------------------------------------------------- stop / restart
if ($Stop -or $Restart) {
  $stopped = Stop-LanftInstance
  if ($stopped -eq 0) { Write-Host "No running instance on this port." }
  if ($Stop) { return }
}

# ---------------------------------------------------------------- build
if ($Build) {
  # go build cannot overwrite a running lanft.exe, so stop it first.
  $null = Stop-LanftInstance
  Write-Host "Building lanft.exe ..."
  & (Join-Path $PSScriptRoot 'build-windows.ps1')
}

if (-not (Test-Path $exe)) {
  Write-Host "lanft.exe not found, building it first ..." -ForegroundColor Yellow
  & (Join-Path $PSScriptRoot 'build-windows.ps1')
}
if (-not (Test-Path $exe)) {
  throw "lanft.exe is still missing. Install Go 1.22+ and run .\scripts\build-windows.ps1"
}

# Warn (do not rebuild silently) when the source is newer than the binary.
$exeTime = (Get-Item $exe).LastWriteTime
$newest = @(Get-ChildItem -Path (Join-Path $root 'agent') -Recurse -File -Include *.go | Sort-Object LastWriteTime -Descending | Select-Object -First 1)
$newestWeb = @(Get-ChildItem -Path (Join-Path $root 'web\dist') -Recurse -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1)
$stale = @($newest + $newestWeb) | Where-Object { $_ -and $_.LastWriteTime -gt $exeTime } | Select-Object -First 1
if ($stale) {
  Write-Host ("Warning: {0} is newer than lanft.exe. Run with -Build to rebuild." -f $stale.FullName) -ForegroundColor Yellow
}

# ---------------------------------------------------------------- already running?
$existing = @(Get-LanftInstance)
if ($existing.Count -gt 0) {
  Read-LanftInfo
  Show-LanftState -ProcessId $existing[0].Id
  if (-not $NoOpen) { Start-Process $uiUrl }
  return
}

# Something else may already own the UI port (a crashed copy or another app).
$portBusy = $false
try { $null = Invoke-WebRequest -Uri $uiUrl -UseBasicParsing -TimeoutSec 1; $portBusy = $true } catch { }
if ($portBusy) {
  throw ("Port {0} is already in use by another program. Start with -LocalPort <other> (plus matching -TransferPort / -DiscoveryPort)." -f $LocalPort)
}

# ---------------------------------------------------------------- start
$argList = @()
if ($Name) { $argList += @('-name', $Name) }
if ($SaveDir) { $argList += @('-save-dir', $SaveDir) }
$argList += @('-transfer-port', "$TransferPort", '-local-port', "$LocalPort", '-discovery-port', "$DiscoveryPort")
if ($NoOpen) { $argList += '-no-open' }
$argString = ($argList | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '

$startArgs = @{
  FilePath = $exe
  ArgumentList = $argString
  WorkingDirectory = $root
  WindowStyle = 'Hidden'
  RedirectStandardOutput = $logOut
  RedirectStandardError = $logErr
  PassThru = $true
}
try {
  $proc = Start-Process @startArgs
} catch {
  throw ("Failed to start lanft.exe: {0}" -f $_.Exception.Message)
}

if (-not (Wait-LanftUi -Seconds $WaitSeconds)) {
  $proc.Refresh()
  if ($proc.HasExited) {
    Write-Host ("lanft.exe exited during startup (exit code {0})." -f $proc.ExitCode) -ForegroundColor Red
  } else {
    Write-Host ("LanFT did not answer on {0} within {1} s." -f $uiUrl, $WaitSeconds) -ForegroundColor Red
  }
  if (Test-Path $logErr) { Get-Content $logErr -Tail 20 | ForEach-Object { Write-Host "  $_" } }
  Write-Host "Try different ports, e.g. -TransferPort 53417 -LocalPort 53418 -DiscoveryPort 53419"
  exit 1
}

try {
  $owner = (Get-NetTCPConnection -LocalPort $LocalPort -State Listen -ErrorAction Stop | Select-Object -First 1).OwningProcess
  if ($owner -and $owner -ne $proc.Id) {
    Write-Host ("Warning: port {0} is served by PID {1}, not by the instance just started (PID {2})." -f $LocalPort, $owner, $proc.Id) -ForegroundColor Yellow
  }
} catch { }

Read-LanftInfo
Show-LanftState -ProcessId $proc.Id