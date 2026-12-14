# Boot the most recent AIO ISO in QEMU, from Windows.
#
# No WSL, no Linux, no administrator rights. QEMU is the only requirement:
#   winget install --id SoftwareFreedomConservancy.QEMU -e
#
# Usage:
#   .\scripts\vm-test.ps1                     boot the newest ISO, 4 GB RAM
#   .\scripts\vm-test.ps1 -RamMB 2048         the low-memory test
#   .\scripts\vm-test.ps1 -Iso out\aio.iso    a specific image
#   .\scripts\vm-test.ps1 -Fresh              discard the previous disk
#   .\scripts\vm-test.ps1 -NoAccel            force software emulation
#   .\scripts\vm-test.ps1 -Gpu virtio         ive 3D acceleration (for the desktop)
#
# Acceleration notes, learned the hard way:
#   WHPX requires -cpu host. -cpu max asks for CPU features the WHPX virtual
#   processor rejects, and QEMU dies with "Unexpected VP exit code" before the
#   guest ever starts. So the script pairs them correctly, and if WHPX still
#   fails it retries in software rather than leaving a dead window.
#
# The disk lives in out\disk.qcow2 and persists, so AIO is installed once and
# then reused.

[CmdletBinding()]
param(
  [string]$Iso = "",
  [int]$RamMB = 4096,
  [int]$Cpus = 4,
  [switch]$Fresh,
  [switch]$Install,
  [switch]$NoAccel,
  [switch]$DryRun,
  [ValidateSet("std", "virtio")]
  [string]$Gpu = "std",
  [string]$Cpu = ""
)

$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
$OutDir = Join-Path $Root "out"
$Disk = Join-Path $OutDir "disk.qcow2"

function Say($Message)  { Write-Host "==> $Message" -ForegroundColor Cyan }
function Warn($Message) { Write-Host "warning: $Message" -ForegroundColor Yellow }
function Info($Message) { Write-Host $Message -ForegroundColor DarkGray }
function Die($Message)  { Write-Host "error: $Message" -ForegroundColor Red; exit 1 }

# --- locate qemu ------------------------------------------------------------
function Find-Qemu {
  foreach ($n in @("qemu-system-x86_64.exe", "qemu-system-x86_64")) {
    $cmd = Get-Command $n -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
  }

  foreach ($c in @(
    "C:\Program Files\qemu\qemu-system-x86_64.exe",
    "C:\Program Files (x86)\qemu\qemu-system-x86_64.exe",
    "$env:LOCALAPPDATA\Programs\qemu\qemu-system-x86_64.exe"
  )) { if (Test-Path $c) { return $c } }

  $winget = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Packages"
  if (Test-Path $winget) {
    $found = Get-ChildItem $winget -Recurse -Filter "qemu-system-x86_64.exe" -ErrorAction SilentlyContinue |
             Select-Object -First 1
    if ($found) { return $found.FullName }
  }
  return $null
}

$Qemu = Find-Qemu
if (-not $Qemu) {
  Warn "QEMU was not found."
  Write-Host ""
  Info "Install it with:"
  Info "  winget install --id SoftwareFreedomConservancy.QEMU -e"
  Info "Then reopen this terminal so PATH is refreshed."
  exit 1
}
$QemuDir = Split-Path -Parent $Qemu
$QemuImg = Join-Path $QemuDir "qemu-img.exe"
Say "qemu: $Qemu"

# --- locate the ISO ---------------------------------------------------------
if (-not $Iso) {
  if (-not (Test-Path $OutDir)) {
    Die "no out\ directory. Download the aio-iso artifact from the Actions tab and extract it into out\."
  }
  $Iso = Get-ChildItem $OutDir -Filter "aio-*.iso" -ErrorAction SilentlyContinue |
         Sort-Object LastWriteTime -Descending |
         Select-Object -First 1 -ExpandProperty FullName
}
if (-not $Iso -or -not (Test-Path $Iso)) {
  Die "no ISO found in $OutDir. Build one, or download the artifact from GitHub Actions."
}
$IsoSize = [math]::Round((Get-Item $Iso).Length / 1MB)
Say "image: $Iso ($IsoSize MB)"

# --- disk -------------------------------------------------------------------
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
if ($Fresh -and (Test-Path $Disk)) {
  Say "discarding the existing disk"
  Remove-Item $Disk -Force
}
if (-not (Test-Path $Disk)) {
  if (-not (Test-Path $QemuImg)) { Die "qemu-img.exe not found next to qemu" }
  Say "creating a 40 GB disk (it only uses what it needs)"
  & $QemuImg create -f qcow2 $Disk 40G | Out-Null
}

# --- acceleration -----------------------------------------------------------
# WHPX pairs with -cpu host. Anything else risks the VP-register failure.
function Get-Accelerators {
  if ($NoAccel) { return @(@{ Accel = "tcg"; Cpu = "max"; Label = "software (TCG)" }) }

  $list = @()
  if ($Cpu) {
    $list += @{ Accel = "whpx"; Cpu = $Cpu; Label = "WHPX, cpu $Cpu" }
  } else {
    $list += @{ Accel = "whpx"; Cpu = "host"; Label = "WHPX (hardware accelerated)" }
  }
  # Software emulation is slow but reliable. Keep it as the last resort so a
  # WHPX failure still produces a bootable VM instead of a dead window.
  $list += @{ Accel = "tcg"; Cpu = "max"; Label = "software (TCG, slow)" }
  return $list
}

# Querying Windows features needs elevation. Not being able to check is not a
# reason to stop: the VM is started anyway and the fallback handles a failure.
function Test-WindowsFeature {
  param([string]$Name)
  try {
    return (Get-WindowsOptionalFeature -Online -FeatureName $Name -ErrorAction Stop).State -eq "Enabled"
  } catch {
    return $null
  }
}

$HyperV = Test-WindowsFeature "Microsoft-Hyper-V-All"
$VmPlatform = Test-WindowsFeature "VirtualMachinePlatform"

if ($HyperV -eq $false -and $VmPlatform -eq $false) {
  Warn "neither Hyper-V nor Virtual Machine Platform is enabled."
  Warn "Hardware acceleration is unavailable, so this will be slow."
  Warn "Enable 'Virtual Machine Platform' in Windows Features, then reboot."
  Info ""
}

# --- build the command line -------------------------------------------------
function Build-Args {
  param([hashtable]$Target)

  $a = @(
    "-m", "$RamMB"
    "-smp", "$Cpus"
    "-machine", "q35"
    "-accel", $Target.Accel
    "-cpu", $Target.Cpu
  )

  if ($Gpu -eq "virtio") {
    $a += @("-device", "virtio-vga")
  } else {
    # Standard VGA. SeaBIOS and the kernel both drive this in text mode with no
    # driver, which is what matters for the first boot.
    $a += @("-device", "VGA")
  }

  $a += @(
    "-display", "sdl"
    "-device", "qemu-xhci"
    "-device", "usb-tablet"
    "-nic", "user,model=virtio-net-pci"
    # Paths are quoted because Start-Process joins the array into one command
    # line without quoting, so a space in a path would split an argument.
    "-drive", "`"file=$Disk,if=virtio,format=qcow2`""
    # Keep the guest clock roughly right; Linux guests on a Windows host drift.
    "-rtc", "base=utc,clock=host"
  )

  if (-not $Install) {
    $a += @("-cdrom", "`"$Iso`"", "-boot", "order=d")
  }

  return $a
}

if ($DryRun) {
  Say "dry run: no VM will be started"
  $i = 0
  foreach ($t in Get-Accelerators) {
    $i++
    Write-Host ""
    Write-Host "attempt $i ($($t.Label)):" -ForegroundColor Yellow
    $cmdline = ($Qemu + " " + ((Build-Args -Target $t) -join " "))
    Write-Host "  $cmdline"
  }
  Write-Host ""
  Info "Copy the line above to run it yourself, or drop -DryRun to start the VM."
  exit 0
}

# --- run, with a fallback ---------------------------------------------------
function Start-Vm {
  param([hashtable]$Target)

  $args = Build-Args -Target $Target
  $errLog = Join-Path $OutDir "qemu-stderr.txt"
  if (Test-Path $errLog) { Remove-Item $errLog -Force }

  Say "starting: $RamMB MB RAM, $Cpus CPUs, $($Target.Label)"

  $proc = Start-Process -FilePath $Qemu -ArgumentList $args -PassThru `
            -RedirectStandardError $errLog

  # Give it long enough to reach the guest or to fail on the accelerator.
  Start-Sleep -Seconds 10

  if ($proc.HasExited) {
    $err = ""
    if (Test-Path $errLog) { $err = Get-Content $errLog -Raw -ErrorAction SilentlyContinue }
    return @{ Exited = $true; Code = $proc.ExitCode; Error = $err }
  }

  Info ""
  Info "In the guest:"
  Info "  - the live session auto-logs in as 'aio'"
  Info "  - 'aio doctor' reports whether the engines are healthy"
  Info "  - close the window to stop the VM; the disk is kept"
  Info ""
  $proc.WaitForExit()
  return @{ Exited = $true; Code = $proc.ExitCode; Error = "" }
}

$targets = Get-Accelerators
$attempt = 0

foreach ($t in $targets) {
  $attempt++
  $result = Start-Vm -Target $t

  if (-not $result.Exited) { break }

  # A clean exit means the user closed the window; stop.
  if ($result.Code -eq 0 -and $result.Error -notmatch "WHPX|Unexpected VP exit") { break }

  $failedAccel = $result.Error -match "WHPX|Unexpected VP exit|Failed to initialize"
  if ($failedAccel -and $attempt -lt $targets.Count) {
    Warn "acceleration '$($t.Label)' failed:"
    ($result.Error -split "`n" | Where-Object { $_ -match "WHPX|Unexpected|error" } |
      Select-Object -First 3) | ForEach-Object { Info "  $_" }
    Warn "retrying with the next option..."
    Info ""
    continue
  }

  if ($result.Error) {
    Warn "qemu reported:"
    ($result.Error -split "`n" | Select-Object -First 10) | ForEach-Object { Info "  $_" }
  }
  if ($result.Code -ne 0) { Die "qemu exited with code $($result.Code)" }
  break
}