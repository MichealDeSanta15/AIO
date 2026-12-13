#!/usr/bin/env bash
# Runs inside the live environment at boot (archiso airootfs/root/customize_airootfs.sh).
# Keep this fast: it runs on every live boot.

set -o errexit
set -o nounset
set -o pipefail

echo "==> AIO live environment setup"

# --- users ----------------------------------------------------------------
# The live session runs as 'aio' with passwordless doas for the installer.
if ! id aio >/dev/null 2>&1; then
  useradd -m -G wheel,video,audio,storage,optical,network -s /bin/bash aio
  echo "aio:aio" | chpasswd
fi

echo 'aio ALL=(ALL) NOPASSWD: ALL' >/etc/sudoers.d/10-aio-live
chmod 0440 /etc/sudoers.d/10-aio-live

# --- live-only defaults ---------------------------------------------------
# The live session should boot straight to a desktop with no password.
mkdir -p /etc/sddm.conf.d
cat >/etc/sddm.conf.d/10-aio-live.conf <<'EOF'
[Autologin]
User=aio
Session=plasma

[Theme]
Current=aio
EOF

# --- install the AIO command ----------------------------------------------
if [[ -d /usr/local/lib/aio ]]; then
  chmod 0755 /usr/local/bin/aio /usr/local/lib/aio/*.sh 2>/dev/null || true
fi

# --- desktop integration --------------------------------------------------
# Makes double-clicking a .exe, .dmg or .pkg offer "Install with AIO".
if [[ -f /usr/share/mime/packages/aio.xml ]]; then
  command -v update-mime-database >/dev/null 2>&1 && \
    update-mime-database /usr/share/mime || true
fi
if [[ -f /usr/share/applications/aio-install.desktop ]]; then
  command -v update-desktop-database >/dev/null 2>&1 && \
    update-desktop-database /usr/share/applications 2>/dev/null || true
fi

# --- live services --------------------------------------------------------
systemctl enable sddm.service --force 2>/dev/null || true
systemctl enable systemd-timesyncd.service --force 2>/dev/null || true
systemctl enable systemd-oomd.service --force 2>/dev/null || true
systemctl enable systemd-zram-setup@zram0.service --force 2>/dev/null || true

# --- first-run state ------------------------------------------------------
mkdir -p /var/lib/aio
chown -R aio:aio /var/lib/aio 2>/dev/null || true

# --- compatibility engines ------------------------------------------------
# Prepare the Windows engine once, in the live image, so the user does not wait
# for a baseline prefix on their first .exe. Failure here is not fatal: the
# command prepares the engine lazily anyway.
if [[ -x /usr/local/lib/aio/scripts/prepare-engines.sh ]]; then
  echo "==> Preparing the Windows compatibility engine"
  if ! runuser -u aio -- /usr/local/lib/aio/scripts/prepare-engines.sh wine; then
    echo "==> Engine preparation did not complete; it will retry on first use"
  fi
fi

echo "==> AIO live environment ready"
