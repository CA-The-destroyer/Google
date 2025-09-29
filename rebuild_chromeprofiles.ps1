# =============================
# Chrome Profile Rescue (Windows)
# 1) Creates desktop shortcuts for each profile
# 2) Rebuilds a minimal Local State mapping from Preferences
# =============================

$ErrorActionPreference = 'Stop'

# --- Settings ---
$user    = $env:USERNAME
$udRoot  = "C:\Users\$user\AppData\Local\Google\Chrome\User Data"
$desk    = [Environment]::GetFolderPath('Desktop')
$stamp   = (Get-Date).ToString('yyyyMMdd_HHmmss')
$backup  = Join-Path $udRoot ("BACKUP_ProfileRescue_$stamp")

# --- Preconditions ---
if (-not (Test-Path $udRoot)) { throw "Chrome User Data path not found: $udRoot" }

Write-Host "Killing Chrome..." -ForegroundColor Yellow
Get-Process chrome -ErrorAction SilentlyContinue | Stop-Process -Force

# --- Backup ---
Write-Host "Backing up Local State and profile list to $backup ..." -ForegroundColor Yellow
New-Item -ItemType Directory -Force -Path $backup | Out-Null
Copy-Item -LiteralPath (Join-Path $udRoot 'Local State') -Destination $backup -ErrorAction SilentlyContinue
(Get-ChildItem -LiteralPath $udRoot -Directory | Where-Object {
    $_.Name -eq 'Default' -or $_.Name -like 'Profile *'
}).FullName | Set-Content -LiteralPath (Join-Path $backup 'profiles_found.txt')

# --- Discover profiles ---
$profiles = Get-ChildItem -LiteralPath $udRoot -Directory |
  Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' } |
  Sort-Object Name

if (-not $profiles) { throw "No Chrome profile folders found." }

# Helper: read a JSON file if it exists
function Read-JsonFile {
  param([string]$Path)
  if (-not (Test-Path $Path)) { return $null }
  $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
  try { return $raw | ConvertFrom-Json } catch { return $null }
}

# --- Build info from each profile/Preferences ---
$infoCache = @{}
foreach ($p in $profiles) {
  $prefsPath = Join-Path $p.FullName 'Preferences'
  $prefs     = Read-JsonFile -Path $prefsPath

  # Try to extract friendly name & email
  $displayName = $null
  $email       = $null
  $gaiaId      = $null

  if ($prefs -and $prefs.profile) {
    $displayName = $prefs.profile.name
    # Newer builds may store account_info; older use profile.gaia_info
    if ($prefs.account_info -and $prefs.account_info.Count -gt 0) {
      $email  = $prefs.account_info[0].email
      $gaiaId = $prefs.account_info[0].gaia
    } elseif ($prefs.profile.gaia_info) {
      $email  = $prefs.profile.gaia_info.user_email
      $gaiaId = $prefs.profile.gaia_info.gaia_id
    }
  }

  if ([string]::IsNullOrWhiteSpace($displayName)) { $displayName = $p.Name }

  # Minimal entry Chrome understands in Local State -> profile.info_cache
  $infoCache[$p.Name] = @{
    name                      = $displayName
    user_name                 = $email
    gaia_id                   = $gaiaId
    is_using_default_name     = $false
    is_using_default_avatar   = $true
  }
}

# --- Rebuild Local State (minimally) ---
$localStatePath = Join-Path $udRoot 'Local State'
$localState     = @{
  profile = @{
    info_cache           = $infoCache
    last_active_profiles = @($profiles | Sort-Object Name | Select-Object -ExpandProperty Name)
  }
}

# Keep a copy of any existing Local State
if (Test-Path $localStatePath) {
  Copy-Item -LiteralPath $localStatePath -Destination (Join-Path $backup 'Local State.before.json') -Force
}

# Write new Local State
($localState | ConvertTo-Json -Depth 10) | Set-Content -LiteralPath $localStatePath -Encoding UTF8
Write-Host "Rebuilt Local State with $($infoCache.Keys.Count) profiles." -ForegroundColor Green

# --- Create desktop shortcuts for each profile (bulletproof access) ---
$chromeExe = "$env:ProgramFiles\Google\Chrome\Application\chrome.exe"
if (-not (Test-Path $chromeExe)) { $chromeExe = "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe" }
if (-not (Test-Path $chromeExe)) { throw "chrome.exe not found. Is Chrome installed?" }

$wsh = New-Object -ComObject WScript.Shell
foreach ($p in $profiles) {
  $name = $infoCache[$p.Name].name
  $lnk  = Join-Path $desk ("Chrome - $name.lnk")
  $s    = $wsh.CreateShortcut($lnk)
  $s.TargetPath  = $chromeExe
  $s.Arguments   = "--profile-directory=""$($p.Name)"""
  $s.WorkingDirectory = Split-Path $chromeExe
  $s.Description = "Launch Chrome with profile '$($p.Name)'"
  $s.Save()
}
Write-Host "Created desktop shortcuts for all profiles." -ForegroundColor Green

Write-Host "`nDone. Start Chrome normally to see the profiles picker. Or double-click a desktop shortcut to jump straight in." -ForegroundColor Cyan
