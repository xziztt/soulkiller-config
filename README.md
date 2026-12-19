# soulkiller-config

Minimal headless Wayland GUI (`labwc` + `waybar` + `fuzzel` + `foot` + `thunar`) configured for **Sunshine + Moonlight** hardware-accelerated streaming on Ubuntu Server.

## What It Sets Up

- **Compositor:** `labwc` running with `WLR_BACKENDS=headless,libinput` (`HEADLESS-1`, default `2560x1440@60Hz`)
- **UI:** `waybar` bottom bar (Apps, Files, Terminal, taskbar, clock), `fuzzel` app launcher, `foot` terminal, `thunar` file manager
- **Streaming:** Sunshine using `capture = wlr` + hardware VA-API encoding on Intel/AMD iGPU (leaves NVIDIA dGPU untouched and free for PRIME-offloaded games)
- **Networking:** Reserves ports `47984-48010` via `/etc/sysctl.d/99-sunshine-ports.conf` so outbound/container ephemeral sockets cannot steal Sunshine's RTSP port

## Usage

```bash
git clone https://github.com/xziztt/soulkiller-config.git
cd soulkiller-config
sudo ./setup-headless-labwc-sunshine.sh
```

Custom resolution, refresh rate, or target user:

```bash
RESOLUTION=1920x1080 REFRESH_RATE=120 sudo -E ./setup-headless-labwc-sunshine.sh myuser
```

## Shortcuts

- `Alt + Space` or `Super + D` — App launcher (`fuzzel`)
- `Super + E` — File manager (`thunar`)
- `Super + Enter` — Terminal (`foot`)
- Right-click desktop — Quick menu
