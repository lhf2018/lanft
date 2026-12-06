<#
.SYNOPSIS
  Build the LanFT Windows desktop application (LanFT.exe).

.DESCRIPTION
  The desktop app is a native Win32 window that hosts the same Go transfer
  service and the same Web UI as every other LanFT platform, rendered through
  Microsoft Edge WebView2 (no separate browser process or server to manage).

  The script:
    1. copies web\dist into the Go embed folder (agent/internal/agentapp/webdist),
    2. renders the application icon and embeds icon + manifest into the exe,
    3. builds a windowed release executable into desktop\dist\windows.

.PARAMETER OutputDir  Where LanFT.exe is written. Default: desktop\dist\windows
.PARAMETER Arch       Target architecture. Only amd64 is currently produced.
.PARAMETER NoIcon     Skip icon/manifest resource generation (exe has no icon).
.PARAMETER NoWebCopy  Skip syncing web\dist (use the already embedded UI).

.EXAMPLE
  .\scripts\build-windows-app.ps1
.EXAMPLE
  .\scripts\build-windows-app.ps1 -OutputDir "G:\software\lanf"
#>
[CmdletBinding()]
param(
  [string]$OutputDir,
  [ValidateSet('amd64')][string]$Arch = 'amd64',
  [switch]$NoIcon,
  [switch]$NoWebCopy
)

$ErrorActionPreference = 'Stop'

$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$agentDir = Join-Path $root 'agent'
$webDist = Join-Path $root 'web\dist'
$assetDir = Join-Path $root 'desktop\windows'
$iconPath = Join-Path $assetDir 'lanft.ico'
$manifestPath = Join-Path $assetDir 'LanFT.exe.manifest'

if (-not $OutputDir) {
  $OutputDir = Join-Path $root 'desktop\dist\windows'
}
$OutputDir = [System.IO.Path]::GetFullPath($OutputDir)

function Resolve-Go {
  $cmd = Get-Command go -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  foreach ($candidate in @(
    (Join-Path $env:ProgramFiles 'Go\bin\go.exe'),
    (Join-Path $env:LOCALAPPDATA 'Programs\Go\bin\go.exe')
  )) {
    if (Test-Path $candidate) { return $candidate }
  }
  throw 'Go 1.22+ is required. Install it from https://go.dev/dl/ and run this script again.'
}

$go = Resolve-Go
Write-Host ("Go         : {0}" -f $go) -ForegroundColor DarkGray
Write-Host ("Output     : {0}" -f $OutputDir) -ForegroundColor DarkGray

# ------------------------------------------------------------------ web assets
if (-not $NoWebCopy) {
  if (-not (Test-Path $webDist)) {
    throw "web\dist is missing. The Web UI must exist before the desktop app can embed it."
  }
  $embedDir = Join-Path $agentDir 'internal\agentapp\webdist'
  New-Item -ItemType Directory -Force -Path $embedDir | Out-Null
  Copy-Item -Path (Join-Path $webDist '*') -Destination $embedDir -Recurse -Force
  Write-Host 'Synced web\dist -> agent\internal\agentapp\webdist'
}

Push-Location $agentDir
try {
  # ---------------------------------------------------------------- icon + syso
  if (-not $NoIcon) {
    New-Item -ItemType Directory -Force -Path $assetDir | Out-Null
    Write-Host 'Rendering application icon ...'
    & $go run ./cmd/lanfticon -out $iconPath -png (Join-Path $assetDir 'lanft-icon-256.png')
    if ($LASTEXITCODE -ne 0) { throw 'icon generation failed' }

    $syso = Join-Path $agentDir ("cmd\lanftdesktop\rsrc_windows_{0}.syso" -f $Arch)
    Write-Host 'Embedding icon and manifest ...'
    & $go run github.com/akavel/rsrc -ico $iconPath -manifest $manifestPath -o $syso
    if ($LASTEXITCODE -ne 0) { throw 'resource embedding failed (is the module proxy reachable?)' }
  }

  # --------------------------------------------------------------------- build
  $env:GOOS = 'windows'
  $env:GOARCH = $Arch
  $env:CGO_ENABLED = '0'
  New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
  $exe = Join-Path $OutputDir 'LanFT.exe'

  Write-Host 'Building LanFT.exe ...'
  & $go build -trimpath -ldflags '-H windowsgui -s -w' -o $exe ./cmd/lanftdesktop
  if ($LASTEXITCODE -ne 0) { throw 'go build failed' }

  $size = [math]::Round((Get-Item $exe).Length / 1MB, 1)
  Write-Host ''
  Write-Host ("LanFT.exe ready ({0} MB): {1}" -f $size, $exe) -ForegroundColor Green
  Write-Host 'Install it with:  .\scripts\install-windows-app.ps1'
}
finally {
  Pop-Location
  Remove-Item Env:GOOS, Env:GOARCH, Env:CGO_ENABLED -ErrorAction SilentlyContinue
}
