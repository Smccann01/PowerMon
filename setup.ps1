# Windows PowerShell 5.1+. Run from the extracted setup package.
[CmdletBinding()]
param([switch]$CheckOnly)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$sourceDir = $PSScriptRoot
function Invoke-Native([string]$Command, [string[]]$Arguments) {
  & $Command @Arguments
  if ($LASTEXITCODE -ne 0) { throw "$Command failed (exit $LASTEXITCODE)." }
}
# SHA-256 detects damaged/mixed package files; this is not a publisher signature.
foreach ($line in Get-Content (Join-Path $sourceDir 'SHA256SUMS')) {
  if ($line -notmatch '^([a-f0-9]{64})  ([A-Za-z0-9_./-]+)$') { throw 'Invalid package manifest.' }
  $expected = $Matches[1]; $relative = $Matches[2]
  if ($relative.Contains('..') -or $relative.StartsWith('/')) { throw 'Unsafe manifest path.' }
  $file = Join-Path $sourceDir $relative
  if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant() -ne $expected) { throw "Package checksum mismatch: $relative" }
}
$architecture = $env:PROCESSOR_ARCHITECTURE
if ($env:PROCESSOR_ARCHITEW6432) { $architecture = $env:PROCESSOR_ARCHITEW6432 }
$platform = (Get-Content (Join-Path $sourceDir 'PLATFORM') -Raw).Trim()
if (($platform -eq 'windows-amd64' -and $architecture -ne 'AMD64') -or ($platform -eq 'windows-arm64' -and $architecture -ne 'ARM64')) { throw "Use the setup package for this machine's CPU architecture ($architecture)." }
if ($CheckOnly) { Write-Host 'Package verified. No installation changes made.'; exit 0 }
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  $child = Start-Process powershell.exe -Verb RunAs -Wait -PassThru -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'))
  exit $child.ExitCode
}
$program = Join-Path $env:ProgramFiles 'PowerMon'
$state = Join-Path $env:ProgramData 'PowerMon'
$data = Join-Path $state 'data'
$config = Join-Path $state 'powermon.yaml'
$marker = Join-Path $program '.powermon-install'
$service = Get-Service -Name PowerMon -ErrorAction SilentlyContinue
if (-not (Test-Path -LiteralPath $marker)) {
  if ($service -or (Test-Path -LiteralPath $program) -or (Test-Path -LiteralPath $state)) { throw 'Existing unmanaged installation found. Read SETUP.md before migration.' }
  if (Get-NetTCPConnection -LocalPort 8090 -State Listen -ErrorAction SilentlyContinue) { throw 'Port 8090 is already in use. Stop or migrate the existing instance first; see SETUP.md.' }
}
if ($service) { Stop-Service PowerMon; (Get-Service PowerMon).WaitForStatus('Stopped',[TimeSpan]::FromSeconds(45)) }
New-Item -ItemType Directory -Force -Path $program,$state,$data | Out-Null
# Program files are writable only by Administrators and SYSTEM.
Invoke-Native 'icacls.exe' @($program, '/inheritance:r', '/grant:r', '*S-1-5-18:(OI)(CI)F', '*S-1-5-32-544:(OI)(CI)F', '*S-1-5-32-545:(OI)(CI)RX')
# Protect state before copying configuration or creating credential-bearing files.
Invoke-Native 'icacls.exe' @($state, '/inheritance:r', '/grant:r', '*S-1-5-18:(OI)(CI)F', '*S-1-5-32-544:(OI)(CI)F')
foreach ($name in @('powermon.exe','restic.exe')) {
  $target = Join-Path $program $name
  if (Test-Path -LiteralPath $target) { Copy-Item -LiteralPath $target -Destination ($target + '.previous') -Force }
  Copy-Item -LiteralPath (Join-Path $sourceDir $name) -Destination $target -Force
}
foreach ($name in @('restic-LICENSE','PowerMon-User-Manual.pdf','SETUP.md')) { Copy-Item -LiteralPath (Join-Path $sourceDir $name) -Destination $program -Force }
if (-not (Test-Path -LiteralPath $config)) { Copy-Item -LiteralPath (Join-Path $sourceDir 'configs\powermon.yaml') -Destination $config }
$command = '"' + (Join-Path $program 'powermon.exe') + '" start --config "' + $config + '" --data "' + $data + '"'
if (-not $service) {
  # Create disabled first; configure the virtual account before any start.
  New-Service -Name PowerMon -DisplayName 'PowerMon power monitoring' -BinaryPathName $command -StartupType Disabled | Out-Null
  Invoke-Native 'sc.exe' @('config','PowerMon','obj=','NT SERVICE\PowerMon','start=','auto')
}
# Existing managed service identity/command is preserved on upgrades.
Invoke-Native 'icacls.exe' @($state, '/grant:r', 'NT SERVICE\PowerMon:(OI)(CI)M')
Invoke-Native 'sc.exe' @('failure','PowerMon','reset=','86400','actions=','restart/5000/restart/15000/restart/60000')
Set-Content -LiteralPath $marker -Value $platform -Encoding ASCII
$menu = Join-Path ([Environment]::GetFolderPath('CommonPrograms')) 'PowerMon'
New-Item -ItemType Directory -Force -Path $menu | Out-Null
Set-Content -LiteralPath (Join-Path $menu 'Open PowerMon.url') -Value "[InternetShortcut]`r`nURL=http://127.0.0.1:8090" -Encoding ASCII
$shell = New-Object -ComObject WScript.Shell
$link = $shell.CreateShortcut((Join-Path $menu 'PowerMon Manual.lnk'))
$link.TargetPath = Join-Path $program 'PowerMon-User-Manual.pdf'; $link.Save()
Start-Service PowerMon
(Get-Service PowerMon).WaitForStatus('Running',[TimeSpan]::FromSeconds(30))
Start-Sleep -Seconds 2
if ((Get-Service PowerMon).Status -ne 'Running') { throw 'PowerMon stopped after launch. Check configuration, port availability, and service permissions. Existing data was retained.' }
Write-Host 'PowerMon installed. Open http://127.0.0.1:8090 and create the first Administrator.'
Write-Host 'On upgrades, use your existing URL and credentials. Open PowerMon and the manual from the Start menu.'
