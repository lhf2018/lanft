<#
.SYNOPSIS
  Install the LanFT desktop app for the current user.

.DESCRIPTION
  Builds LanFT.exe (unless -NoBuild is given), copies it to the install folder,
  and creates Start Menu and desktop shortcuts. Nothing is written to the user
  profile except the shortcuts, and nothing is installed on a different drive
  unless -InstallDir points there.

  The default install folder is G:\software\lanf so the program, its WebView2
  data and the default receive folder all stay off the system drive.

.PARAMETER InstallDir   Target folder. Default: G:\software\lanf
.PARAMETER NoBuild      Install the existing desktop\dist\windows\LanFT.exe.
.PARAMETER NoShortcuts  Copy files only; do not create shortcuts.
.PARAMETER Launch       Start the app after installing.
.PARAMETER Uninstall    Stop the app and remove the shortcuts (files are kept).

.EXAMPLE
  .\scripts\install-windows-app.ps1
.EXAMPLE
  .\scripts\install-windows-app.ps1 -InstallDir "D:\Apps\LanFT" -Launch
.EXAMPLE
  .\scripts\install-windows-app.ps1 -Uninstall
#>
[CmdletBinding()]
param(
  [string]$InstallDir = 'G:\software\lanf',
  [switch]$NoBuild,
  [switch]$NoShortcuts,
  [switch]$Launch,
  [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'

$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$InstallDir = [System.IO.Path]::GetFullPath($InstallDir)
$exe = Join-Path $InstallDir 'LanFT.exe'

function Get-ShortcutPaths {
  $desktop = [Environment]::GetFolderPath('Desktop')
  $programs = [Environment]::GetFolderPath('Programs')
  @(
    (Join-Path $desktop 'LanFT.lnk'),
    (Join-Path $programs 'LanFT.lnk'),
    (Join-Path $programs 'LanFT 防火墙修复.lnk')
  )
}

function Remove-LanFTShortcuts {
  foreach ($path in Get-ShortcutPaths) {
    if (Test-Path $path) {
      Remove-Item $path -Force
      Write-Host ("removed shortcut: {0}" -f $path)
    }
  }
}

function Stop-LanFTApp {
  $procs = @(Get-Process -Name 'LanFT' -ErrorAction SilentlyContinue)
  foreach ($p in $procs) {
    try {
      $path = $p.Path
    } catch {
      $path = ''
    }
    if (-not $path -or $path.ToLowerInvariant() -eq $exe.ToLowerInvariant()) {
      Write-Host ("stopping running LanFT.exe (PID {0})" -f $p.Id)
      $p.CloseMainWindow() | Out-Null
      Start-Sleep -Milliseconds 700
      if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
    }
  }
}

function New-LanFTShortcut {
  param([string]$Path, [string]$Target, [string]$WorkingDirectory, [string]$Description, [string]$IconLocation)

  $shell = New-Object -ComObject WScript.Shell
  $shortcut = $shell.CreateShortcut($Path)
  $shortcut.TargetPath = $Target
  $shortcut.WorkingDirectory = $WorkingDirectory
  $shortcut.Description = $Description
  if ($IconLocation) { $shortcut.IconLocation = $IconLocation }
  $shortcut.Save()
  Write-Host ("created shortcut: {0}" -f $Path)
}

# -------------------------------------------------------------------- uninstall
if ($Uninstall) {
  Stop-LanFTApp
  Remove-LanFTShortcuts
  Write-Host ''
  Write-Host ("Shortcuts removed. Application files were kept in {0}" -f $InstallDir)
  Write-Host 'Delete that folder manually if you no longer need the app.'
  return
}

# ------------------------------------------------------------------------ build
if (-not $NoBuild) {
  & (Join-Path $PSScriptRoot 'build-windows-app.ps1')
}

$built = Join-Path $root 'desktop\dist\windows\LanFT.exe'
if (-not (Test-Path $built)) {
  throw "LanFT.exe was not found at $built. Run .\scripts\build-windows-app.ps1 first."
}

# ------------------------------------------------------------------ WebView2 check
$webview2Keys = @(
  'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
  'HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
  'HKCU:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
)
$webview2 = $null
foreach ($key in $webview2Keys) {
  $item = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
  if ($item -and $item.pv) { $webview2 = $item.pv; break }
}
if ($webview2) {
  Write-Host ("WebView2 Runtime: {0}" -f $webview2)
} else {
  Write-Host 'WARNING: Microsoft Edge WebView2 Runtime was not detected.' -ForegroundColor Yellow
  Write-Host 'Download it from https://developer.microsoft.com/microsoft-edge/webview2/' -ForegroundColor Yellow
}

# ----------------------------------------------------------------------- install
Stop-LanFTApp
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
Copy-Item -Path $built -Destination $exe -Force
Copy-Item -Path (Join-Path $root 'scripts\fix-firewall.ps1') -Destination (Join-Path $InstallDir 'fix-firewall.ps1') -Force

$readme = @'
LanFT - 局域网文件互传
=====================

启动：双击 LanFT.exe（或桌面 / 开始菜单中的 LanFT 快捷方式）。

第一次使用时，Windows 防火墙可能会询问是否允许 LanFT 访问网络，
请选择“允许”。如果其他设备看不到这台电脑，右键 fix-firewall.ps1
选择“以管理员身份运行”，或双击“LanFT 防火墙修复”快捷方式。

数据位置（全部位于本目录，不写入系统盘）：
  Received\   接收到的文件（可在设置中更改）
  data\       WebView2 缓存
  peers.json   手动添加的设备（重启后保留）
  lanft.log    运行日志

端口：
  TCP 53317  局域网传输
  TCP 53318  本机界面（仅 127.0.0.1）
  UDP 53319  设备发现

命令行参数（可选）：
  LanFT.exe -name "办公室电脑" -save-dir "G:\lanf-files"
  LanFT.exe -debug          打开开发者工具
'@
Set-Content -Path (Join-Path $InstallDir 'README.txt') -Value $readme -Encoding UTF8

# --------------------------------------------------------------------- shortcuts
if (-not $NoShortcuts) {
  New-Item -ItemType Directory -Force -Path ([Environment]::GetFolderPath('Programs')) | Out-Null
  $iconLocation = "$exe,0"
  New-LanFTShortcut -Path (Join-Path ([Environment]::GetFolderPath('Desktop')) 'LanFT.lnk') -Target $exe -WorkingDirectory $InstallDir -Description 'LanFT 局域网文件互传' -IconLocation $iconLocation
  New-LanFTShortcut -Path (Join-Path ([Environment]::GetFolderPath('Programs')) 'LanFT.lnk') -Target $exe -WorkingDirectory $InstallDir -Description 'LanFT 局域网文件互传' -IconLocation $iconLocation

  # Firewall helper: a PowerShell shortcut that starts elevated. WScript.Shell
  # cannot set the "run as administrator" flag, so set the RunAsUser bit
  # (0x4000, second byte of the LinkFlags DWORD) directly afterwards.
  $firewallShortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'LanFT 防火墙修复.lnk'
  New-LanFTShortcut -Path $firewallShortcut -Target 'powershell.exe' -WorkingDirectory $InstallDir -Description '以管理员身份放行 LanFT 的防火墙端口' -IconLocation $iconLocation
  $shell = New-Object -ComObject WScript.Shell
  $shortcut = $shell.CreateShortcut($firewallShortcut)
  $shortcut.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $InstallDir 'fix-firewall.ps1') + '"'
  $shortcut.Save()
  $bytes = [System.IO.File]::ReadAllBytes($firewallShortcut)
  if ($bytes.Length -gt 21) {
    $bytes[21] = $bytes[21] -bor 0x40
    [System.IO.File]::WriteAllBytes($firewallShortcut, $bytes)
  }
}

Write-Host ''
Write-Host ("LanFT installed: {0}" -f $exe) -ForegroundColor Green
if (-not $NoShortcuts) {
  Write-Host 'Shortcuts: desktop "LanFT", Start Menu "LanFT"'
}
if ($Launch) {
  Start-Process -FilePath $exe -WorkingDirectory $InstallDir
}