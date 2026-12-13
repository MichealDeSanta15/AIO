#!/usr/bin/env bash
# shellcheck shell=bash
#
# archiso profile definition for AIO.
# See https://wiki.archlinux.org/title/Archiso

iso_name="aio"
iso_label="AIO_$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y%m)"
iso_publisher="AIO Project <https://github.com/MichealDeSanta15/AIO>"
iso_application="AIO -- one system, three ecosystems"
iso_version="$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y.%m.%d)"
install_dir="arch"
buildmodes=('iso')
bootmodes=(
  'bios.syslinux.mbr'
  'bios.syslinux.eltorito'
  'uefi-x64.systemd-boot.esp'
  'uefi-x64.systemd-boot.eltorito'
)
arch="x86_64"
pacman_conf="pacman.conf"
airootfs_image_type="squashfs"
airootfs_image_tool_options=(
  '-comp' 'zstd'
  '-Xcompression-level' '15'
  '-b' '1M'
)
file_permissions=(
  ["/etc/shadow"]="0:0:400"
  ["/etc/gshadow"]="0:0:400"
  ["/root"]="0:0:750"
  ["/usr/local/bin/aio"]="0:0:755"
  ["/usr/local/lib/aio"]="0:0:755"
  ["/etc/sudoers.d"]="0:0:750"
)
