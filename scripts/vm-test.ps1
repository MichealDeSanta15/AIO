# Boot the most recent AIO ISO in QEMU, from Windows.
#
# No WSL, no Linux, no administrator rights. QEMU is the only requirement:
#   winget install --id SoftwareFreedomConservancy.QEMU -e
#
# Usage:
#   .\scripts\vm-test.ps1                     boot the newest ISO, 4 GB RAM
#   .\scripts\vm-test.ps1 -RamMB 2048         less memory, for the low-RAM test
#   .\scripts\vm-test.ps1 -Iso out\aio.iso    a specific image
#   .\scripts\vm-test.ps1 -Fresh              discard the previous disk
#   .\scripts\vm-test.ps1 -Install            keep the disk (default) and boot it
#
# The disk lives in out\disk.qcow2 and persists, so you install AIO once and
# then keep using it. -Fresh throws it away.

[CmdletBinding()]
param(
  [string]$Iso = "",
  [int]$RamMB = 4096,
  [int]$Cpus = 4,
  [switch]$Fresh,
  [switch]$Install,
  [switch]$NoAccel
)

$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
$OutDir = Join-Path $Root "out"
$Disk = Join-Path $OutDir "disk.qcow2"

function Say($Message) { Write-Host "==> $Message" -ForegroundColor Cyan }
function Warn($Message) { Write-Host "warning: $Message" -ForegroundColor Yellow }
function Die($Message) { Write-Host "error: $Message" -ForegroundColor Red; exit 1 }

# --- locate qemu ------------------------------------------------------------
function Find-Qemu {
  $names = @("qemu-system-x86_64.exe", "qemu-system-x86_64")

  foreach ($n in $names) {
    $cmd = Get-Command $n -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
  }

  $candidates = @(
    "C:\Program Files\qemu\qemu-system-x86_64.exe",
    "C:\Program Files (x86)\qemu\qemu-system-x86_64.exe",
    "$env:LOCALAPPDATA\Programs\qemu\qemu-system-x86_64.exe"
  )
  foreach ($c in $candidates) { if (Test-Path $c) { return $c } }

  # winget installs QEMU under a package directory with a version in the path.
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
  Write-Host "Install it with:" -ForegroundColor Yellow
  Write-Host "  winget install --id SoftwareFreedomConservancy.QEMU -e"
  Write-Host ""
  Write-Host "Then reopen this terminal so PATH is refreshed."
  exit 1
}

$QemuDir = Split-Path -Parent $Qemu
$QemuImg = Join-Path $QemuDir "qemu-img.exe"
Say "qemu: $Qemu"

# --- locate the ISO ---------------------------------------------------------
if (-not $Iso) {
  if (-not (Test-Path $OutDir)) { Die "no out\ directory - download an ISO from the Actions tab first" }
  $Iso = Get-ChildItem $OutDir -Filter "aio-*.iso" -ErrorAction SilentlyContinue |
         Sort-Object LastWriteTime -Descending |
         Select-Object -First 1 -ExpandProperty FullName
}
if (-not $Iso -or -not (Test-Path $Iso)) {
  Die "no ISO found. Build one, or download the artifact from GitHub Actions, then pass -Iso <path>."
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
# WHPX is Windows' Hyper-V platform and is far faster than pure emulation.
# It needs Virtual Machine Platform enabled; if it fails, fall back rather than
# refusing to start.
$Accel = @("-accel", "whpx", "-cpu", "max")
if ($NoAccel) { $Accel = @("-accel", "tcg", "-cpu", "max") }

$HyperV = (Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -ErrorAction SilentlyContinue).State
$VmPlatform = (Get-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -ErrorAction SilentlyContinue).State
if (-not $NoAccel -and $HyperV -ne "Enabled" -and $VmPlatform -ne "Enabled") {
  Warn "neither Hyper-V nor Virtual Machine Platform appears enabled."
  Warn "The VM will run without hardware acceleration and will be slow."
  Warn "Enable 'Virtual Machine Platform' in Windows Features for usable speed."
}

# --- run --------------------------------------------------------------------
Say "starting: $RamMB MB RAM, $Cpus CPUs"
if ($Install) { Say "boot mode: installed system (no ISO attached)" }

$QemuArgs = @(
  "-m", "$RamMB"
  "-smp", "$Cpus"
  "-machine", "q35"
) + $Accel + @(
  # virtio-vga gives working 3D acceleration once Mesa loads in the guest.
  "-device", "virtio-vga"
  "-display", "sdl"
  "-device", "qemu-xhci"
  "-device", "usb-tablet"
  # User-mode networking: the guest reaches the internet, the host reaches
  # nothing. Enough for testing, and no firewall changes.
  "-nic", "user,model=virtio-net-pci"
  "-drive", "file=$Disk,if=virtio,format=qcow2"
)

if (-not $Install) {
  $QemuArgs += @("-cdrom", $Iso, "-boot", "order=d")
}

Write-Host ""
Write-Host "In the guest:" -ForegroundColor DarkGray
Write-Host "  - the live session auto-logs in as 'aio'" -ForegroundColor DarkGray
Write-Host "  - 'aio doctor' tells you whether the engines are healthy" -ForegroundColor DarkGray
Write-Host "  - close the window to stop the VM; the disk is kept" -ForegroundColor DarkGray
Write-Host ""

& $Qemu @QemuArgs