#!/usr/bin/env bash
# One-click setup for a minimal headless Wayland GUI (labwc + waybar + fuzzel + foot + thunar)
# with Sunshine + Moonlight hardware-accelerated streaming on Ubuntu Server.
#
# Usage:
#   sudo ./setup-headless-labwc-sunshine.sh [username]
#
# Optional environment overrides:
#   RESOLUTION=2560x1440 REFRESH_RATE=60 RENDER_NODE=/dev/dri/renderD128 sudo -E ./setup-headless-labwc-sunshine.sh

set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "Please run as root: sudo $0 [username]" >&2
  exit 1
fi

TARGET_USER="${1:-${SUDO_USER:-}}"
if [[ -z "${TARGET_USER}" || "${TARGET_USER}" == "root" ]]; then
  echo "Could not determine target non-root user. Pass it explicitly: sudo $0 <username>" >&2
  exit 1
fi

if ! id "${TARGET_USER}" >/dev/null 2>&1; then
  echo "User '${TARGET_USER}' does not exist." >&2
  exit 1
fi

TARGET_HOME="$(getent passwd "${TARGET_USER}" | cut -d: -f6)"
RESOLUTION="${RESOLUTION:-2560x1440}"
REFRESH_RATE="${REFRESH_RATE:-60}"

echo "==> Setting up minimal headless labwc + Sunshine for user: ${TARGET_USER} (${TARGET_HOME})"
echo "    Virtual display: ${RESOLUTION}@${REFRESH_RATE}Hz"

# 1. Detect best non-NVIDIA DRM render node for wlroots + VA-API (falls back to first available)
detect_render_node() {
  if [[ -n "${RENDER_NODE:-}" ]]; then
    echo "${RENDER_NODE}"
    return
  fi

  local dev pci vendor
  # Prefer Intel (0x8086) or AMD (0x1002) for headless wlroots + VA-API
  for dev in /dev/dri/renderD*; do
    [[ -e "${dev}" ]] || continue
    pci="/sys/class/drm/$(basename "${dev}")/device/vendor"
    if [[ -r "${pci}" ]]; then
      vendor="$(cat "${pci}")"
      if [[ "${vendor}" == "0x8086" || "${vendor}" == "0x1002" ]]; then
        echo "${dev}"
        return
      fi
    fi
  done

  # Fallback to first render node if present
  for dev in /dev/dri/renderD*; do
    [[ -e "${dev}" ]] && { echo "${dev}"; return; }
  done

  echo ""
}

CHOSEN_RENDER_NODE="$(detect_render_node)"
GPU_VENDOR=""
if [[ -n "${CHOSEN_RENDER_NODE}" && -r "/sys/class/drm/$(basename "${CHOSEN_RENDER_NODE}")/device/vendor" ]]; then
  GPU_VENDOR="$(cat "/sys/class/drm/$(basename "${CHOSEN_RENDER_NODE}")/device/vendor")"
fi
echo "==> Detected render node: ${CHOSEN_RENDER_NODE:-none (software fallback)} (vendor: ${GPU_VENDOR:-unknown})"

# 2. Install minimal GUI + Wayland + PipeWire packages (never touches NVIDIA drivers)
echo "==> Installing minimal Wayland GUI packages..."
apt-get update -qq
VAAPI_PKGS=()
if [[ "${GPU_VENDOR}" == "0x8086" ]]; then
  VAAPI_PKGS+=(intel-media-va-driver)
elif [[ "${GPU_VENDOR}" == "0x1002" ]]; then
  VAAPI_PKGS+=(mesa-va-drivers)
fi

DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
  labwc \
  wlr-randr \
  foot \
  fuzzel \
  waybar \
  thunar \
  sddm \
  xwayland \
  pipewire \
  wireplumber \
  pipewire-pulse \
  dbus-x11 \
  curl \
  ca-certificates \
  "${VAAPI_PKGS[@]}"

# 3. Install Sunshine if not already present
if ! command -v sunshine >/dev/null 2>&1; then
  echo "==> Installing Sunshine (latest LizardByte Ubuntu .deb)..."
  UBUNTU_VER="$(. /etc/os-release && echo "${VERSION_ID}")"
  DEB_URL="$(curl -fsSL https://api.github.com/repos/LizardByte/Sunshine/releases/latest \
    | grep -oE "https://[^\"]+sunshine-ubuntu-${UBUNTU_VER}-amd64\.deb" | head -n 1 || true)"
  if [[ -z "${DEB_URL}" ]]; then
    # Fallback to latest ubuntu-24.04 deb if current Ubuntu release isn't built yet
    DEB_URL="$(curl -fsSL https://api.github.com/repos/LizardByte/Sunshine/releases/latest \
      | grep -oE 'https://[^"]+sunshine-ubuntu-24\.04-amd64\.deb' | head -n 1 || true)"
  fi
  if [[ -n "${DEB_URL}" ]]; then
    TMP_DEB="$(mktemp /tmp/sunshine-XXXXXX.deb)"
    curl -fsSL "${DEB_URL}" -o "${TMP_DEB}"
    DEBIAN_FRONTEND=noninteractive apt-get install -y "${TMP_DEB}"
    rm -f "${TMP_DEB}"
  else
    echo "WARNING: Could not auto-locate Sunshine .deb. Install Sunshine manually from https://github.com/LizardByte/Sunshine/releases" >&2
  fi
else
  echo "==> Sunshine already installed: $(command -v sunshine)"
fi

# 4. Ensure user groups for DRM/input access
usermod -aG video,render,input "${TARGET_USER}" || true

# 5. Reserve Sunshine ports so outbound/container ephemeral sockets can't steal port 48010
echo "==> Reserving Sunshine ports (47984-48010) via sysctl..."
cat > /etc/sysctl.d/99-sunshine-ports.conf <<'SYSCTL'
net.ipv4.ip_local_reserved_ports = 47984-48010
SYSCTL
sysctl -p /etc/sysctl.d/99-sunshine-ports.conf >/dev/null

# 6. Create headless labwc session wrapper & Wayland desktop entry
echo "==> Creating /usr/local/bin/labwc-headless-session and SDDM autologin..."
{
  echo '#!/bin/sh'
  echo 'export WLR_BACKENDS=headless,libinput'
  echo 'export WLR_LIBINPUT_NO_DEVICES=1'
  echo 'export WLR_HEADLESS_OUTPUTS=1'
  if [[ -n "${CHOSEN_RENDER_NODE}" ]]; then
    echo "export WLR_RENDER_DRM_DEVICE=${CHOSEN_RENDER_NODE}"
  else
    echo 'export WLR_RENDERER=pixman'
  fi
  echo 'export XDG_CURRENT_DESKTOP=wlroots'
  echo 'exec /usr/bin/labwc'
} > /usr/local/bin/labwc-headless-session
chmod +x /usr/local/bin/labwc-headless-session

mkdir -p /usr/share/wayland-sessions /etc/sddm.conf.d
cat > /usr/share/wayland-sessions/labwc-headless.desktop <<'DESKTOP'
[Desktop Entry]
Name=labwc (Headless for Sunshine)
Comment=Minimal headless Wayland compositor for Sunshine/Moonlight
Exec=/usr/local/bin/labwc-headless-session
Type=Application
DesktopNames=wlroots
DESKTOP

cat > /etc/sddm.conf.d/autologin.conf <<SDDM
[Autologin]
User=${TARGET_USER}
Session=labwc-headless.desktop
Relogin=true
SDDM

# 7. Write user configs (labwc, waybar, sunshine)
echo "==> Writing labwc, waybar, and Sunshine configs for ${TARGET_USER}..."
mkdir -p \
  "${TARGET_HOME}/.config/labwc" \
  "${TARGET_HOME}/.config/waybar" \
  "${TARGET_HOME}/.config/sunshine"

cat > "${TARGET_HOME}/.config/labwc/autostart" <<AUTOSTART
# Export Wayland/Xwayland display to systemd user services (Sunshine, PipeWire, etc.)
dbus-update-activation-environment --systemd WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP=wlroots >/dev/null 2>&1
systemctl --user import-environment WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP >/dev/null 2>&1

# Configure virtual display resolution
wlr-randr --output HEADLESS-1 --custom-mode ${RESOLUTION}@${REFRESH_RATE}Hz >/dev/null 2>&1

# Launch minimal bottom bar
waybar >/dev/null 2>&1 &

# Start/restart Sunshine once display is ready
systemctl --user restart app-dev.lizardbyte.app.Sunshine.service >/dev/null 2>&1 || \
  systemctl --user restart sunshine.service >/dev/null 2>&1 &
AUTOSTART
chmod +x "${TARGET_HOME}/.config/labwc/autostart"

cat > "${TARGET_HOME}/.config/labwc/menu.xml" <<'MENU'
<?xml version="1.0" encoding="UTF-8"?>
<openbox_menu>
  <menu id="root-menu" label="Menu">
    <item label="Apps (fuzzel)">
      <action name="Execute" command="fuzzel" />
    </item>
    <item label="Files (Thunar)">
      <action name="Execute" command="thunar" />
    </item>
    <item label="Terminal (foot)">
      <action name="Execute" command="foot" />
    </item>
    <item label="Steam">
      <action name="Execute" command="steam" />
    </item>
    <separator />
    <item label="Reconfigure">
      <action name="Reconfigure" />
    </item>
  </menu>
</openbox_menu>
MENU

cat > "${TARGET_HOME}/.config/labwc/rc.xml" <<'RC'
<?xml version="1.0"?>
<labwc_config>
  <keyboard>
    <default />
    <keybind key="A-space">
      <action name="Execute" command="fuzzel" />
    </keybind>
    <keybind key="W-d">
      <action name="Execute" command="fuzzel" />
    </keybind>
    <keybind key="W-e">
      <action name="Execute" command="thunar" />
    </keybind>
    <keybind key="W-Return">
      <action name="Execute" command="foot" />
    </keybind>
  </keyboard>
</labwc_config>
RC

cat > "${TARGET_HOME}/.config/waybar/config.jsonc" <<'CFG'
{
  "layer": "top",
  "position": "bottom",
  "height": 42,
  "spacing": 6,
  "modules-left": ["custom/apps", "custom/files", "custom/terminal"],
  "modules-center": ["wlr/taskbar"],
  "modules-right": ["clock"],

  "custom/apps": {
    "format": "⊞ Apps",
    "tooltip-format": "Open App Launcher (fuzzel)",
    "on-click": "fuzzel"
  },
  "custom/files": {
    "format": "📁 Files",
    "tooltip-format": "Open File Manager (Thunar)",
    "on-click": "thunar"
  },
  "custom/terminal": {
    "format": "❯_ Terminal",
    "tooltip-format": "Open Terminal (foot)",
    "on-click": "foot"
  },
  "wlr/taskbar": {
    "format": "{icon} {title:.20}",
    "icon-size": 20,
    "on-click": "activate",
    "on-click-middle": "close"
  },
  "clock": {
    "format": "{:%H:%M  %a %d %b}",
    "tooltip-format": "{:%Y-%m-%d}"
  }
}
CFG

cat > "${TARGET_HOME}/.config/waybar/style.css" <<'CSS'
* {
  font-family: sans-serif;
  font-size: 14px;
  border: none;
  border-radius: 6px;
}

window#waybar {
  background: rgba(20, 22, 28, 0.92);
  color: #e6edf3;
  border-top: 1px solid rgba(255, 255, 255, 0.08);
}

#custom-apps,
#custom-files,
#custom-terminal,
#clock {
  padding: 4px 12px;
  margin: 4px 2px;
  background: rgba(255, 255, 255, 0.08);
  color: #e6edf3;
}

#custom-apps {
  background: #2f81f7;
  color: #ffffff;
  font-weight: bold;
  margin-left: 8px;
}

#custom-apps:hover {
  background: #4493f8;
}

#custom-files:hover,
#custom-terminal:hover {
  background: rgba(255, 255, 255, 0.16);
}

#taskbar button {
  padding: 4px 10px;
  margin: 4px 2px;
  background: rgba(255, 255, 255, 0.06);
  color: #c9d1d9;
}

#taskbar button.active {
  background: rgba(255, 255, 255, 0.18);
  color: #ffffff;
}

#clock {
  margin-right: 8px;
}
CSS

SUNSHINE_CONF="${TARGET_HOME}/.config/sunshine/sunshine.conf"
if [[ -f "${SUNSHINE_CONF}" ]]; then
  cp "${SUNSHINE_CONF}" "${SUNSHINE_CONF}.bak.$(date +%Y%m%d%H%M%S)"
fi

{
  echo "capture = wlr"
  if [[ -n "${CHOSEN_RENDER_NODE}" && ( "${GPU_VENDOR}" == "0x8086" || "${GPU_VENDOR}" == "0x1002" ) ]]; then
    echo "encoder = vaapi"
    echo "adapter_name = ${CHOSEN_RENDER_NODE}"
  else
    echo "encoder = software"
  fi
  echo "output_name = HEADLESS-1"
  echo "system_tray = disabled"
} > "${SUNSHINE_CONF}"

chown -R "${TARGET_USER}:${TARGET_USER}" \
  "${TARGET_HOME}/.config/labwc" \
  "${TARGET_HOME}/.config/waybar" \
  "${TARGET_HOME}/.config/sunshine"

# 8. Enable SDDM and user lingering
loginctl enable-linger "${TARGET_USER}" || true
systemctl enable --now sddm

echo ""
echo "==> Done!"
echo "    - Session: labwc headless (${RESOLUTION}@${REFRESH_RATE}Hz on HEADLESS-1)"
echo "    - Sunshine Web UI: https://<this-host-ip>:47990"
echo "    - Shortcuts: Alt+Space / Super+D (Apps), Super+E (Files), Super+Enter (Terminal)"
echo "    - A reboot is recommended on a fresh install so group memberships apply."
