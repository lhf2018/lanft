# Build LanFT for Windows
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
if (-not $root) { $root = "G:\code\lan-file-transfer" }
# scripts/ is under root — parent of scripts is root
$root = Resolve-Path (Join-Path $PSScriptRoot "..")
Set-Location $root

New-Item -ItemType Directory -Force -Path "agent\internal\agentapp\webdist" | Out-Null
Copy-Item -Force -Recurse "web\dist\*" "agent\internal\agentapp\webdist\"

$go = $null
foreach ($c in @(
  "go",
  "$env:ProgramFiles\Go\bin\go.exe",
  "$env:LOCALAPPDATA\Programs\Go\bin\go.exe"
)) {
  if ($c -eq "go") {
    $cmd = Get-Command go -ErrorAction SilentlyContinue
    if ($cmd) { $go = $cmd.Source; break }
  } elseif (Test-Path $c) { $go = $c; break }
}
if (-not $go) { throw "Go not found. Install from https://go.dev/dl/" }

Set-Location "agent"
& $go mod tidy
& $go build -o lanft.exe .
Write-Host "Built: $(Join-Path (Get-Location) 'lanft.exe')"
Write-Host "Run: .\agent\lanft.exe"
