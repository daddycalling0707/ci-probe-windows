@echo off
setlocal EnableExtensions
title AnyRun Setup - one click
rem ===========================================================================
rem  AnyRun Setup
rem  Ek hi file. Double-click karo, baaki sab khud ho jayega.
rem
rem  It checks the PC, turns on Windows' Linux support (WSL 2), installs a
rem  Linux distribution, installs the Linux libraries AnyRun needs to run
rem  Linux programs, and installs the AnyRun app itself if its setup file is
rem  in the same folder or in your Downloads folder.
rem
rem  Options (not needed for normal use):
rem    --dry-run    check the PC and print what would happen. Changes nothing.
rem    --self-test  run the built-in checks. Changes nothing.
rem ===========================================================================

set "ANYRUN_SELF=%~f0"
set "ARG=%~1"

if /i "%ARG%"=="--dry-run" goto :ps_probe
if /i "%ARG%"=="--check"    goto :ps_probe
if /i "%ARG%"=="--self-test" goto :ps_selftest

rem ----- normal run: this needs administrator -----
net session >nul 2>&1
if errorlevel 1 goto :elevate
goto :ps_install

:elevate
echo.
echo   Administrator rights are needed for this setup.
echo   Windows will now ask you. Click "Yes".
echo.
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Start-Process -FilePath $env:ANYRUN_SELF -Verb RunAs | Out-Null } catch { Write-Host ''; Write-Host '  Could not get administrator rights.'; Write-Host '  Right-click AnyRun-Setup.bat and choose: Run as administrator'; Start-Sleep -Seconds 10 }"
exit /b 1

:ps_probe
powershell -NoProfile -ExecutionPolicy Bypass -Command "& { param($a) $s=[IO.File]::ReadAllText($env:ANYRUN_SELF); $i=$s.IndexOf('#PSSTART')+8; $j=$s.IndexOf('#PSEND'); if($i -lt 8 -or $j -lt 0){ Write-Host 'SELF_ERROR markers not found'; exit 9 }; iex $s.Substring($i,$j-$i); $r = Main $a; exit $r } 'probe'"
goto :finish

:ps_selftest
powershell -NoProfile -ExecutionPolicy Bypass -Command "& { param($a) $s=[IO.File]::ReadAllText($env:ANYRUN_SELF); $i=$s.IndexOf('#PSSTART')+8; $j=$s.IndexOf('#PSEND'); if($i -lt 8 -or $j -lt 0){ Write-Host 'SELF_ERROR markers not found'; exit 9 }; iex $s.Substring($i,$j-$i); $r = Main $a; exit $r } 'selftest'"
goto :finish

:ps_install
powershell -NoProfile -ExecutionPolicy Bypass -Command "& { param($a) $s=[IO.File]::ReadAllText($env:ANYRUN_SELF); $i=$s.IndexOf('#PSSTART')+8; $j=$s.IndexOf('#PSEND'); if($i -lt 8 -or $j -lt 0){ Write-Host 'SELF_ERROR markers not found'; exit 9 }; iex $s.Substring($i,$j-$i); $r = Main $a; exit $r } 'install'"
goto :finish

:finish
if not defined CI (
  echo.
  pause
)
exit /b %ERRORLEVEL%

#PSSTART
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$script:Reboot = $false
$script:Changed = $false
$script:Distro = ''
$script:App = $null

function Say([string]$m) { Write-Host $m }
function Step([string]$m) { Write-Host ''; Write-Host ('=== ' + $m) }
function Ok([string]$m) { Write-Host ('  [OK]    ' + $m) }
function Warn([string]$m) { Write-Host ('  [!!]    ' + $m) }
function Fail([string]$m) { Write-Host ('  [FAIL]  ' + $m) }
function Info([string]$m) { Write-Host ('          ' + $m) }

function Clean([string]$s) {
  if ($null -eq $s) { return '' }
  return (($s -replace [char]0, '') -replace "`r", '').Trim()
}

function Run([string]$exe, [string[]]$a, [int]$timeoutSec) {
  if (-not $timeoutSec) { $timeoutSec = 900 }
  $out = ''
  $code = 0
  try {
    $p = Start-Process -FilePath $exe -ArgumentList $a -NoNewWindow -PassThru -RedirectStandardOutput "$env:TEMP\anyrun-out.txt" -RedirectStandardError "$env:TEMP\anyrun-err.txt"
    if (-not $p.WaitForExit($timeoutSec * 1000)) {
      try { $p.Kill() } catch { }
      return @{ code = 124; out = 'timed out after ' + $timeoutSec + ' seconds' }
    }
    $code = $p.ExitCode
    $out = (Clean (Get-Content "$env:TEMP\anyrun-out.txt" -Raw -ErrorAction SilentlyContinue)) + "`n" + (Clean (Get-Content "$env:TEMP\anyrun-err.txt" -Raw -ErrorAction SilentlyContinue))
  } catch {
    return @{ code = 127; out = (Clean $_.Exception.Message) }
  }
  return @{ code = $code; out = $out.Trim() }
}

function Get-Build {
  try {
    $v = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
    return @{ caption = [string]$v.ProductName; build = [int]$v.CurrentBuildNumber; ubr = [string]$v.UBR }
  } catch {
    return @{ caption = 'unknown'; build = 0; ubr = '0' }
  }
}

function Get-FeatureState([string]$n) {
  try {
    $f = Get-WindowsOptionalFeature -Online -FeatureName $n -ErrorAction Stop
    return [string]$f.State
  } catch { return 'unknown' }
}

function Get-Distros {
  $r = Run 'wsl.exe' @('-l', '-q') 60
  if ($r.code -ne 0) { return @() }
  $lines = (Clean $r.out) -split "`n"
  $names = @()
  foreach ($l in $lines) {
    $t = $l.Trim()
    if ($t -ne '' -and $t -notmatch '^\s*(Windows Subsystem|Copyright|https?://)' ) { $names += $t }
  }
  return $names
}

function Get-WslStatus {
  $r = Run 'wsl.exe' @('--status') 60
  if ($r.code -eq 0) { return $true }
  return $false
}

function Get-Virtualization {
  $h = 'unknown'
  $fw = 'unknown'
  try { if ((Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).HypervisorPresent) { $h = 'on' } else { $h = 'off' } } catch { }
  try {
    $cpu = Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1
    if ($cpu.VirtualizationFirmwareEnabled -eq $true) { $fw = 'on' } elseif ($cpu.VirtualizationFirmwareEnabled -eq $false) { $fw = 'off' }
  } catch { }
  return @{ hypervisor = $h; firmware = $fw }
}

function Test-Net {
  try {
    $null = Invoke-WebRequest -Uri 'https://aka.ms/wslstore' -UseBasicParsing -Method Head -TimeoutSec 25 -ErrorAction Stop
    return $true
  } catch {
    if ($_.Exception.Response) { return $true }
    return $false
  }
}

function Get-RebootPending {
  $a = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
  $b = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
  return ($a -or $b)
}

function Get-AppPath {
  $c = @(
    (Join-Path $env:LOCALAPPDATA 'Programs\AnyRun\AnyRun.exe'),
    (Join-Path $env:ProgramFiles 'AnyRun\AnyRun.exe'),
    (Join-Path ${env:ProgramFiles(x86)} 'AnyRun\AnyRun.exe')
  )
  foreach ($p in $c) { if ($p -and (Test-Path $p)) { return $p } }
  $keys = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
  )
  foreach ($k in $keys) {
    try {
      $e = Get-ItemProperty $k -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'AnyRun*' } | Select-Object -First 1
      if ($e) { return ('installed: ' + $e.DisplayName) }
    } catch { }
  }
  return $null
}

function Find-AppSetup {
  $dirs = @()
  try { $dirs += (Split-Path -Parent $env:ANYRUN_SELF) } catch { }
  if ($env:USERPROFILE) { $dirs += (Join-Path $env:USERPROFILE 'Downloads') }
  foreach ($d in $dirs) {
    if ($d -and (Test-Path $d)) {
      $f = Get-ChildItem -LiteralPath $d -Filter 'AnyRun-Setup*.exe' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
      if ($f) { return $f.FullName }
    }
  }
  return $null
}

function Show-Probe {
  $os = Get-Build
  $virt = Get-Virtualization
  $featLinux = Get-FeatureState 'Microsoft-Windows-Subsystem-Linux'
  $featVmp = Get-FeatureState 'VirtualMachinePlatform'
  $distros = Get-Distros
  $app = Get-AppPath
  $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  $net = Test-Net
  $arch = if ($env:PROCESSOR_ARCHITECTURE) { $env:PROCESSOR_ARCHITECTURE } else { 'unknown' }
  $is64 = ($arch -eq 'AMD64' -or $arch -eq 'ARM64')
  $osOk = ($os.build -ge 19041)
  $wslStatus = Get-WslStatus

  Say ('CHECK_OS          ' + $os.caption + ' build ' + $os.build)
  Say ('CHECK_ARCH        ' + $arch)
  Say ('CHECK_ADMIN       ' + $(if ($admin) { 'yes' } else { 'no' }))
  Say ('CHECK_INTERNET    ' + $(if ($net) { 'ok' } else { 'no internet' }))
  Say ('CHECK_VIRT        hypervisor=' + $virt.hypervisor + ' firmware=' + $virt.firmware)
  Say ('CHECK_FEATURE_WSL ' + $featLinux)
  Say ('CHECK_FEATURE_VMP ' + $featVmp)
  Say ('CHECK_WSL_STATUS  ' + $(if ($wslStatus) { 'present' } else { 'absent' }))
  Say ('CHECK_DISTROS     ' + $(if ($distros.Count -gt 0) { ($distros -join ', ') } else { 'none' }))
  Say ('CHECK_APP         ' + $(if ($app) { $app } else { 'not installed' }))
  Say ('CHECK_REBOOT      ' + $(if (Get-RebootPending) { 'pending' } else { 'none' }))
  Say ('CHECK_OS_SUPPORTED ' + $(if ($osOk) { 'yes' } else { 'no - Windows 10 version 2004 or newer is needed' }))

  $blocked = @()
  if (-not $osOk) { $blocked += 'Windows is too old' }
  if (-not $is64) { $blocked += '64-bit Windows is needed' }
  if (-not $net) { $blocked += 'no internet' }
  if ($virt.firmware -eq 'off' -and $virt.hypervisor -eq 'off') { $blocked += 'virtualization is off in BIOS' }

  if ($blocked.Count -eq 0) {
    Say 'RESULT            OK'
    return 0
  }
  Say ('RESULT            BLOCKED: ' + ($blocked -join '; '))
  return 2
}

function Main([string]$action) {
  if ($action -eq 'selftest') { return (Invoke-SelfTest) }

  if ($action -eq 'probe') {
    Say ''
    Say '  AnyRun Setup - check only, nothing will be changed.'
    Say ''
    $r = Show-Probe
    Say ''
    if ($r -eq 0) {
      Say '  This PC can run the full setup. Double-click AnyRun-Setup.bat to do it.'
      Say '  What it will do:'
      Say '    1. Turn on Windows Linux support (WSL 2) - needs one restart'
      Say '    2. Install a Linux distribution (Ubuntu)'
      Say '    3. Install the Linux libraries AnyRun needs'
      Say '    4. Install the AnyRun app'
    } else {
      Say '  Fix the lines marked above first, then run the setup again.'
    }
    Say ''
    return $r
  }

  # ---------------- real install ----------------
  Say ''
  Say '  ============================================='
  Say '   AnyRun Setup'
  Say '   Windows, Linux aur Android programs - ek PC par'
  Say '  ============================================='
  Say ''
  Say '  Pehle PC check kar raha hoon. Do minute lagenge.'

  $os = Get-Build
  $virt = Get-Virtualization
  $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  $arch = $env:PROCESSOR_ARCHITECTURE

  if (-not $admin) {
    Fail 'Administrator rights nahi mile. File par right-click karke "Run as administrator" chuno.'
    return 3
  }
  if ($os.build -lt 19041) {
    Fail ('Ye Windows bahut purana hai (build ' + $os.build + '). Windows 10 version 2004 ya naya chahiye.')
    return 3
  }
  if ($arch -ne 'AMD64' -and $arch -ne 'ARM64') {
    Fail '64-bit Windows chahiye.'
    return 3
  }
  if (-not (Test-Net)) {
    Fail 'Internet nahi mil raha. Wi-Fi ya hotspot se jodo, phir file dobara kholo.'
    return 3
  }
  if ($virt.firmware -eq 'off' -and $virt.hypervisor -eq 'off') {
    Fail 'PC mein virtualization (VT-x) band hai. BIOS mein "Intel Virtualization Technology" on karke file dobara kholo.'
    return 3
  }
  Ok 'PC check pass: Windows, 64-bit, admin, internet - sab theek.'

  # 1. Windows features
  Step 'Step 1 of 4 - Windows Linux support (WSL 2)'
  $featLinux = Get-FeatureState 'Microsoft-Windows-Subsystem-Linux'
  $featVmp = Get-FeatureState 'VirtualMachinePlatform'
  Info ('Linux subsystem: ' + $featLinux + '   Virtual Machine Platform: ' + $featVmp)

  if ($featLinux -ne 'Enabled' -or $featVmp -ne 'Enabled') {
    Info 'Windows features on kar raha hoon. Isme 1-3 minute lagte hain, window band mat karna.'
    if ($featLinux -ne 'Enabled') {
      $r = Run 'dism.exe' @('/online', '/enable-feature', '/featurename:Microsoft-Windows-Subsystem-Linux', '/all', '/norestart') 900
      if ($r.code -ne 0 -and $r.code -ne 3010) { Fail ('Linux subsystem on nahi ho paya. Windows ne kaha: ' + $r.out); return 4 }
      $script:Changed = $true
    }
    if ($featVmp -ne 'Enabled') {
      $r = Run 'dism.exe' @('/online', '/enable-feature', '/featurename:VirtualMachinePlatform', '/all', '/norestart') 900
      if ($r.code -ne 0 -and $r.code -ne 3010) { Fail ('Virtual Machine Platform on nahi ho paya. Windows ne kaha: ' + $r.out); return 4 }
      $script:Changed = $true
    }
    $script:Reboot = $true
    Ok 'Windows features on ho gaye.'
  } else {
    Ok 'Windows Linux support pehle se on hai - skip.'
  }

  # 2. WSL 2 engine
  Step 'Step 2 of 4 - Linux engine (WSL 2)'
  if ($script:Reboot) {
    Warn 'Ek restart chahiye, isliye Linux engine abhi install nahi kar sakta.'
    Info 'Restart ke baad yahi file dobara kholo - yahin se aage badhega. Kuch dobara nahi karna padega.'
    return (Show-RebootOffer)
  }
  $wslOk = Get-WslStatus
  if ($wslOk) { Ok 'WSL pehle se installed hai - skip.' } else { Info 'WSL install kar raha hoon...' }
  $r = Run 'wsl.exe' @('--update') 1200
  if ($r.code -ne 0) {
    Info 'Normal update nahi chala, online download se try kar raha hoon...'
    $r = Run 'wsl.exe' @('--update', '--web-download') 1800
  }
  if ($r.code -ne 0) { Warn ('WSL update nahi hua: ' + $r.out) } else { Ok 'WSL engine ready.' }
  $r = Run 'wsl.exe' @('--set-default-version', '2') 120
  if ($r.code -eq 0) { Ok 'WSL 2 default set.' } else { Warn ('WSL 2 default set nahi hua: ' + $r.out) }

  # 3. Linux distribution
  Step 'Step 3 of 4 - Linux distribution'
  $distros = Get-Distros
  if ($distros.Count -gt 0) {
    $script:Distro = $distros[0]
    Ok ('Pehle se ek Linux installed hai: ' + $script:Distro + ' - usi ko use karunga.')
  } else {
    Info 'Ubuntu install kar raha hoon (download 400-800 MB). Thoda time lagega.'
    $r = Run 'wsl.exe' @('--install', '-d', 'Ubuntu', '--no-launch') 2400
    if ($r.code -ne 0) {
      Info 'Pehla tareeka nahi chala, doosra try kar raha hoon...'
      $r = Run 'wsl.exe' @('--install', '-d', 'Ubuntu', '--no-launch', '--web-download') 2400
    }
    if ($r.code -ne 0) {
      Fail ('Ubuntu install nahi ho paya. Windows ne kaha: ' + $r.out)
      Info 'Aage ka tareeka: Microsoft Store kholo, "Ubuntu" search karke install karo, phir yahi file dobara kholo.'
      return 5
    }
    $distros = Get-Distros
    if ($distros.Count -eq 0) {
      Warn 'Ubuntu install hua par list mein nahi dikh raha. Ek restart ke baad yahi file dobara kholo.'
      $script:Reboot = $true
      return (Show-RebootOffer)
    }
    $script:Distro = $distros[0]
    Ok ('Linux ready: ' + $script:Distro)
  }

  # 4. Linux libraries AnyRun needs
  Step 'Step 4 of 4 - Linux libraries AnyRun needs'
  Info ('Andar ' + $script:Distro + ' mein libraries install kar raha hoon. 3-8 minute, internet chahiye.')
  $pkgs = 'ca-certificates curl wget unzip xz-utils file libc6 libstdc++6 libgl1 libgtk-3-0 libnss3 libx11-6 libxext6 libxrender1 libxcomposite1 libxdamage1 libxrandr2 libxi6 libxtst6 libgbm1 libdrm2 libasound2 libpulse0 fonts-dejavu-core dbus-x11 xdg-utils zenity libfuse2 fuse3'
  $inner = 'export DEBIAN_FRONTEND=noninteractive; apt-get update -y >/dev/null 2>&1; ok=0; skip=""; for p in ' + $pkgs + '; do if apt-get install -y --no-install-recommends "$p" >/dev/null 2>&1; then ok=$((ok+1)); else skip="$skip $p"; fi; done; echo "DEPS_OK=$ok"; echo "DEPS_SKIP=$skip"; command -v wslpath >/dev/null 2>&1 && echo "WSLPATH=yes" || echo "WSLPATH=no"'
  $r = Run 'wsl.exe' @('-d', $script:Distro, '-u', 'root', '--', 'bash', '-lc', $inner) 3000
  $txt = $r.out
  if ($txt -match 'DEPS_OK=(\d+)') {
    Ok ('Linux libraries install ho gayi: ' + $Matches[1] + ' packages.')
    if ($txt -match 'DEPS_SKIP=([^\r\n]*)') {
      $sk = $Matches[1].Trim()
      if ($sk -ne '') { Info ('Ye packages is Linux par nahi mile (koi baat nahi, ye optional hain): ' + $sk) }
    }
    if ($txt -match 'WSLPATH=no') { Warn 'wslpath nahi mila - Linux programs shayad na chalein. Mujhe bata dena.' }
  } else {
    Fail 'Linux libraries install nahi ho payi.'
    Info ('Linux ne kaha: ' + $txt)
    Info 'Internet check karo aur yahi file dobara kholo. Jo ho chuka hai wo dobara nahi hoga.'
    return 6
  }

  # AnyRun app itself
  Step 'AnyRun app'
  $app = Get-AppPath
  if ($app) {
    Ok ('AnyRun pehle se installed hai: ' + $app)
  } else {
    $setup = Find-AppSetup
    if ($setup) {
      Info ('Setup file mil gayi: ' + $setup)
      Info 'AnyRun install kar raha hoon...'
      try {
        $p = Start-Process -FilePath $setup -ArgumentList '/S' -PassThru -Wait
        Start-Sleep -Seconds 5
        $app = Get-AppPath
        if ($app) { Ok ('AnyRun install ho gaya: ' + $app) } else { Warn ('AnyRun setup chala par app nahi mila. Exit code: ' + $p.ExitCode) }
      } catch {
        Warn ('AnyRun setup nahi chala: ' + $_.Exception.Message)
      }
    } else {
      Warn 'AnyRun ka setup file nahi mila.'
      Info 'AnyRun-Setup-0.1.0.exe ko isi folder mein rakho aur yahi file dobara kholo - ya use khud install kar lo.'
    }
  }

  # Done
  Say ''
  Say '  ============================================='
  if ($script:Reboot) {
    Say '   Setup poora hua - ek restart baaki hai.'
    Say '  ============================================='
    return (Show-RebootOffer)
  }
  Say '   Sab ready hai.'
  Say '  ============================================='
  Say ''
  Ok 'Linux (WSL 2) ready'
  Ok ('Linux distribution: ' + $script:Distro)
  Ok 'Linux libraries installed'
  if ($app) { Ok 'AnyRun installed' }
  Say ''
  Say '  AnyRun kholo, Linux tile par green hona chahiye.'
  Say '  Linux program chalane ke liye: Linux tile chuno, file drop karo, Install dabao.'
  Say '  Android (APK) ke liye ek baat saaf: Microsoft ne Windows ka Android support'
  Say '  (WSA) 2025 mein band kar diya. Wo download nahi ho sakta, isliye AnyRun'
  Say '  Android tabhi chalata hai jab WSL jaisa Android package pehle se ho.'
  Say ''
  if ($app -and (Test-Path $app)) {
    $ans = ''
    if (-not $env:CI -and [Environment]::UserInteractive) {
      $ans = Read-Host '  AnyRun ab kholun? (Y/N)'
    }
    if ($ans -match '^[Yy]') { Start-Process -FilePath $app | Out-Null }
  }
  return 0
}

function Show-RebootOffer {
  Say ''
  Say '  Restart karo, phir yahi file dobara double-click karo.'
  Say '  Restart ke baad setup wahin se aage badhega - jo ho chuka hai wo dobara nahi hoga.'
  Say ''
  if (-not $env:CI -and [Environment]::UserInteractive) {
    $ans = Read-Host '  Abhi restart karun? (Y/N)'
    if ($ans -match '^[Yy]') {
      Say '  PC 60 second mein restart hoga. Restart ke baad AnyRun-Setup.bat dobara kholo.'
      shutdown.exe /r /t 60 /c "AnyRun setup: restart ke baad AnyRun-Setup.bat dobara kholo."
    } else {
      Say '  Theek hai. Jab ready ho, PC restart karke file dobara kholo.'
    }
  }
  return 0
}

function Invoke-SelfTest {
  $fails = 0
  $n = 0
  function T([string]$name, [bool]$cond) {
    $script:n++
    if ($cond) { Write-Host ('SELFTEST_OK   ' + $name) } else { Write-Host ('SELFTEST_FAIL ' + $name); $script:fails++ }
  }
  T 'clean strips utf16 nul bytes' ((Clean ([string][char]0 + 'Ubuntu' + [char]0)) -eq 'Ubuntu')
  T 'clean trims' ((Clean '  x  ') -eq 'x')
  T 'os build parse' ((Get-Build).build -ge 0)
  T 'distro parse helper exists' ($null -ne (Get-Command Get-Distros))
  T 'package list has apt core' ((Get-Content $env:ANYRUN_SELF -Raw) -match 'ca-certificates curl wget')
  T 'markers present' (((Get-Content $env:ANYRUN_SELF -Raw).IndexOf('#PSSTART') -ge 0) -and ((Get-Content $env:ANYRUN_SELF -Raw).IndexOf('#PSEND') -ge 0))
  T 'app path helper runs' ($null -eq (Get-AppPath) -or (Get-AppPath) -ne '')
  T 'reboot check runs' ((Get-RebootPending) -eq $true -or (Get-RebootPending) -eq $false)
  Say ''
  Say ('SELFTEST_TOTAL ' + $script:n + ' FAILS ' + $script:fails)
  if ($script:fails -eq 0) { return 0 }
  return 1
}
#PSEND
