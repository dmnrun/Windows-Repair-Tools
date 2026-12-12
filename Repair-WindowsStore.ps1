# Repair Windows Store, App Installer and licensing prerequisites.
# Run in elevated Windows PowerShell 5.1 or PowerShell 7.
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$logDir = Join-Path $env:PUBLIC 'StoreRepair'
New-Item -ItemType Directory -Path $logDir -Force | Out-Null
$log = Join-Path $logDir ('repair-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
try { Start-Transcript -Path $log -Force | Out-Null } catch {}
function Step($s) { Write-Host "`n=== $s ===" -ForegroundColor Cyan }
function RunNative($exe, [string[]]$arguments) {
  & $exe @arguments
  Write-Host "Exit code: $LASTEXITCODE"
  return $LASTEXITCODE
}
try {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  $principal = [Security.Principal.WindowsPrincipal]::new($id)
  if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run PowerShell as Administrator.' }
  Step '1/7 - Repair Windows component store (DISM)'
  $dism = RunNative 'dism.exe' @('/Online','/Cleanup-Image','/RestoreHealth')
  Step '2/7 - Repair system files (SFC)'
  $sfc = RunNative 'sfc.exe' @('/scannow')
  Step '3/7 - Inspect ClipSVC and related services'
  foreach ($name in @('ClipSVC','AppXSvc','InstallService','wuauserv','BITS')) {
    $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
    if ($svc) { Write-Host "$name : $($svc.Status) / $($svc.StartType)" }
    else { Write-Warning "Service $name not found" }
  }
  $clip = Get-Service -Name 'ClipSVC' -ErrorAction SilentlyContinue
  if ($clip -and $clip.StartType -eq 'Disabled') {
    Step '4/7 - Restore ClipSVC manual start (if permitted)'
    & sc.exe config ClipSVC start= demand
    if ($LASTEXITCODE -ne 0) { Write-Warning 'ClipSVC remains protected/disabled. Do not change registry permissions or service ACLs automatically.' }
  } else { Step '4/7 - ClipSVC is not disabled; no change needed' }
  Step '5/7 - Re-register existing Store package'
  $store = Get-AppxPackage -AllUsers -Name Microsoft.WindowsStore -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($store -and $store.InstallLocation) {
    $manifest = Join-Path $store.InstallLocation 'AppxManifest.xml'
    if (Test-Path $manifest) {
      try { Add-AppxPackage -DisableDevelopmentMode -Register $manifest -ErrorAction Stop; Write-Host 'Store registration completed.' }
      catch { Write-Warning "Store registration failed: $($_.Exception.Message)" }
    } else { Write-Warning 'Store package manifest not found.' }
  } else { Write-Warning 'Store package not found; skipping registration.' }
  Step '6/7 - Re-register existing App Installer (winget) package'
  $installer = Get-AppxPackage -AllUsers -Name Microsoft.DesktopAppInstaller -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($installer -and $installer.InstallLocation) {
    $manifest = Join-Path $installer.InstallLocation 'AppxManifest.xml'
    if (Test-Path $manifest) {
      try { Add-AppxPackage -DisableDevelopmentMode -Register $manifest -ErrorAction Stop; Write-Host 'App Installer registration completed.' }
      catch { Write-Warning "App Installer registration failed: $($_.Exception.Message)" }
    }
  } else { Write-Warning 'App Installer package not found; not downloading unverified packages.' }
  Step '7/7 - Final status'
  Get-Service ClipSVC -ErrorAction SilentlyContinue | Format-List Name,Status,StartType
  Get-AppxPackage -Name Microsoft.WindowsStore | Select-Object Name,Version,Status | Format-List
  Get-AppxPackage -Name Microsoft.DesktopAppInstaller | Select-Object Name,Version,Status | Format-List
  $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
  if ($winget) { & $winget.Source --version } else { Write-Warning 'winget not available in current session.' }
  Write-Host "`nLog: $log"
  Write-Host 'Restart Windows, then test Microsoft Store. If ClipSVC remains disabled or Store fails, use the log for targeted repair.' -ForegroundColor Yellow
} catch { Write-Error $_ } finally { try { Stop-Transcript | Out-Null } catch {} }
