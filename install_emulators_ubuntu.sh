#!/usr/bin/env bash
set -Eeuo pipefail

# Ubuntu emulator installer + launcher optimizer
# Installs common emulators and creates optimized launchers.
#
# Default set:
#   PPSSPP, Dolphin, PCSX2, RPCS3, RMG, Gopher64, RetroArch
# Extras:
#   Flycast, melonDS, Cemu, DuckStation (AppImage)
#
# Optional runtime helpers:
#   GameMode, MangoHud
#
# Notes:
# - Tested for Ubuntu-family systems with sudo access
# - Flatpak apps are installed system-wide
# - Optimized launchers are created in ~/.local/share/applications
# - Wrapper scripts are created in ~/.local/bin

SCRIPT_NAME="$(basename "$0")"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
APPIMAGE_DIR="${HOME}/Applications"
DESKTOP_DIR="${HOME}/.local/share/applications"
BIN_DIR="${HOME}/.local/bin"
ICON_DIR="${HOME}/.local/share/icons/hicolor/256x256/apps"

USE_DUCKSTATION=1
USE_FLYCAST=1
USE_MELONDS=1
USE_CEMU=1
USE_RETROARCH=1
USE_GOPHER64=1
USE_RMG=1
USE_GAMEMODE=1
USE_MANGOHUD=0

log()  { printf '\n==> %s\n' "$*"; }
warn() { printf '\n[warn] %s\n' "$*" >&2; }
die()  { printf '\n[error] %s\n' "$*" >&2; exit 1; }

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Missing required command: $1"
}

cleanup() {
  local rc=$?
  if [[ $rc -ne 0 ]]; then
    warn "The script stopped because a command failed. Scroll up for the first real error."
  fi
}
trap cleanup EXIT

usage() {
  cat <<'USAGE'
Usage:
  bash install_emulators_ubuntu.sh [options]

Options:
  --no-duckstation   Skip DuckStation (PS1 AppImage)
  --no-flycast       Skip Flycast (Dreamcast/Naomi/Atomiswave)
  --no-melonds       Skip melonDS (DS/DSi)
  --no-cemu          Skip Cemu (Wii U)
  --no-retroarch     Skip RetroArch
  --no-gopher64      Skip Gopher64 (N64)
  --no-rmg           Skip RMG (N64)
  --no-gamemode      Skip installing/using GameMode
  --mangohud         Install/use MangoHud
  -h, --help         Show this help

Examples:
  bash install_emulators_ubuntu.sh
  bash install_emulators_ubuntu.sh --mangohud
  bash install_emulators_ubuntu.sh --no-duckstation --no-cemu

Notes:
- Run on Ubuntu with sudo access.
- Flatpak apps should appear in the app menu automatically.
- DuckStation is installed as an AppImage and a .desktop launcher is created.
USAGE
}

for arg in "$@"; do
  case "$arg" in
    --no-duckstation) USE_DUCKSTATION=0 ;;
    --no-flycast) USE_FLYCAST=0 ;;
    --no-melonds) USE_MELONDS=0 ;;
    --no-cemu) USE_CEMU=0 ;;
    --no-retroarch) USE_RETROARCH=0 ;;
    --no-gopher64) USE_GOPHER64=0 ;;
    --no-rmg) USE_RMG=0 ;;
    --no-gamemode) USE_GAMEMODE=0 ;;
    --mangohud) USE_MANGOHUD=1 ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown option: $arg" ;;
  esac
done

need_cmd sudo
need_cmd apt
need_cmd curl
need_cmd wget

mkdir -p "$APPIMAGE_DIR" "$DESKTOP_DIR" "$BIN_DIR" "$ICON_DIR"

is_ubuntu_like() {
  [[ -r /etc/os-release ]] || return 1
  grep -Eqi 'ubuntu|pop|mint|zorin|elementary|kubuntu|xubuntu|lubuntu|ubuntu-based' /etc/os-release
}

install_apt_packages() {
  local packages=(
    flatpak
    curl
    wget
    desktop-file-utils
    ca-certificates
  )

  if [[ "$USE_GAMEMODE" -eq 1 ]]; then
    packages+=(gamemode)
  fi

  if [[ "$USE_MANGOHUD" -eq 1 ]]; then
    packages+=(mangohud)
  fi

  # Try plugin + libfuse package names that vary by Ubuntu release.
  log "Updating apt metadata"
  sudo apt update

  log "Installing apt dependencies"
  sudo apt install -y "${packages[@]}"

  if ! dpkg -s gnome-software-plugin-flatpak >/dev/null 2>&1; then
    sudo apt install -y gnome-software-plugin-flatpak || true
  fi

  if ! dpkg -s libfuse2 >/dev/null 2>&1; then
    sudo apt install -y libfuse2 || sudo apt install -y libfuse2t64 || true
  fi
}

add_flatpak_remotes() {
  log "Adding Flathub"
  flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo

  log "Adding Dolphin official Flatpak repo"
  flatpak remote-add --if-not-exists dolphin https://flatpak.dolphin-emu.org/releases.flatpakrepo
}

install_flatpak() {
  local remote="$1"
  local ref="$2"

  if flatpak info "$ref" >/dev/null 2>&1; then
    log "$ref already installed"
  else
    log "Installing $ref from $remote"
    flatpak install -y "$remote" "$ref"
  fi
}

write_wrapper() {
  local name="$1"
  local exec_line="$2"
  local wrapper="${BIN_DIR}/${name}"

  cat > "$wrapper" <<EOF
#!/usr/bin/env bash
set -Eeuo pipefail

export XDG_DATA_DIRS="/var/lib/flatpak/exports/share:\$HOME/.local/share/flatpak/exports/share:\${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"

# Safe, general Linux gaming/emulation optimizations:
export __GL_SHADER_DISK_CACHE=1
export __GL_SHADER_DISK_CACHE_SKIP_CLEANUP=1
export __GL_THREADED_OPTIMIZATIONS=1
export mesa_glthread=true
export MESA_SHADER_CACHE_DISABLE=false
export MESA_SHADER_CACHE_MAX_SIZE=10737418240

# Prefer PipeWire on modern Ubuntu if available.
if command -v pw-cli >/dev/null 2>&1; then
  export SDL_AUDIODRIVER=pipewire
fi

# Use MangoHud only if requested and available.
if command -v mangohud >/dev/null 2>&1 && [[ "${USE_MANGOHUD:-0}" = "1" ]]; then
  MANGO_PREFIX=(mangohud)
else
  MANGO_PREFIX=()
fi

# Use GameMode if available.
if command -v gamemoderun >/dev/null 2>&1; then
  exec "\${MANGO_PREFIX[@]}" gamemoderun $exec_line "\$@"
else
  exec "\${MANGO_PREFIX[@]}" $exec_line "\$@"
fi
EOF

  chmod +x "$wrapper"
}

write_desktop() {
  local desktop_id="$1"
  local name="$2"
  local comment="$3"
  local exec_path="$4"
  local icon="$5"
  local categories="${6:-Game;Emulator;}"
  local keywords="${7:-Emulator;Game;}"

  cat > "${DESKTOP_DIR}/${desktop_id}.desktop" <<EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=${name}
Comment=${comment}
Exec=${exec_path}
Icon=${icon}
Terminal=false
Categories=${categories}
StartupNotify=true
Keywords=${keywords}
EOF
}

write_flatpak_launcher() {
  local desktop_id="$1"
  local visible_name="$2"
  local comment="$3"
  local ref="$4"
  local icon="$5"
  local keywords="$6"

  local wrapper="${BIN_DIR}/${desktop_id}"
  write_wrapper "$desktop_id" "flatpak run ${ref}"
  write_desktop "$desktop_id" "$visible_name" "$comment" "$wrapper" "$icon" "Game;Emulator;" "$keywords"
}

download_duckstation_appimage() {
  local appimage="${APPIMAGE_DIR}/DuckStation-x64.AppImage"

  log "Fetching latest DuckStation release metadata"

  local release_json asset_url
  release_json="$(
    curl -fsSL https://api.github.com/repos/stenzek/duckstation/releases/latest \
    || curl -fsSL https://api.github.com/repos/duckstation/old-releases/releases/latest
  )"

  asset_url="$(
    printf '%s' "$release_json" \
      | grep -Eo 'https://[^"]+DuckStation-x64\.AppImage' \
      | head -n1
  )"

  if [[ -z "$asset_url" ]]; then
    warn "Could not find DuckStation AppImage URL automatically. Skipping DuckStation."
    return 1
  fi

  log "Downloading DuckStation AppImage"
  wget -q --show-progress -O "$appimage" "$asset_url"
  chmod +x "$appimage"

  # Optional icon download if present in old/new repos.
  local icon_url="${ICON_DIR}/duckstation.png"
  if curl -fsSL https://raw.githubusercontent.com/stenzek/duckstation/master/data/resources/images/duckstation.png -o "$icon_url" 2>/dev/null; then
    :
  elif curl -fsSL https://raw.githubusercontent.com/stenzek/duckstation/master/data/resources/duckstation-512.png -o "$icon_url" 2>/dev/null; then
    :
  else
    rm -f "$icon_url" 2>/dev/null || true
  fi

  local wrapper="${BIN_DIR}/duckstation"
  write_wrapper "duckstation" "\"${appimage}\""

  local icon_name="applications-games"
  if [[ -f "${ICON_DIR}/duckstation.png" ]]; then
    icon_name="${ICON_DIR}/duckstation.png"
  fi

  write_desktop \
    "duckstation" \
    "DuckStation" \
    "PlayStation 1 Emulator" \
    "$wrapper" \
    "$icon_name" \
    "Game;Emulator;" \
    "PS1;PSX;PlayStation;Emulator;"
}

apply_flatpak_overrides() {
  log "Applying useful Flatpak permissions/overrides"

  local refs=(
    org.ppsspp.PPSSPP
    org.DolphinEmu.dolphin-emu
    net.pcsx2.PCSX2
    net.rpcs3.RPCS3
    com.github.Rosalie241.RMG
    io.github.gopher64.gopher64
    org.libretro.RetroArch
    org.flycast.Flycast
    net.kuribo64.melonDS
    info.cemu.Cemu
  )

  for ref in "${refs[@]}"; do
    if flatpak info "$ref" >/dev/null 2>&1; then
      # Access for common ROM locations + removable drives.
      flatpak override --user \
        --filesystem="${HOME}/Games:ro" \
        --filesystem="${HOME}/ROMs:ro" \
        --filesystem="${HOME}/Emulation:ro" \
        --filesystem=xdg-run/gvfsd \
        "$ref" || true
    fi
  done
}

refresh_desktop() {
  update-desktop-database "$DESKTOP_DIR" >/dev/null 2>&1 || true
  gtk-update-icon-cache "${HOME}/.local/share/icons/hicolor" >/dev/null 2>&1 || true
}

print_summary() {
  log "Installed emulators"

  cat <<EOF
- PPSSPP (PSP)
- Dolphin (GameCube/Wii)
- PCSX2 (PS2)
- RPCS3 (PS3)
- RMG (N64) [$([[ "$USE_RMG" -eq 1 ]] && echo "enabled" || echo "disabled")]
- Gopher64 (N64) [$([[ "$USE_GOPHER64" -eq 1 ]] && echo "enabled" || echo "disabled")]
- RetroArch [$([[ "$USE_RETROARCH" -eq 1 ]] && echo "enabled" || echo "disabled")]
- Flycast (Dreamcast/Naomi/Atomiswave) [$([[ "$USE_FLYCAST" -eq 1 ]] && echo "enabled" || echo "disabled")]
- melonDS (DS/DSi) [$([[ "$USE_MELONDS" -eq 1 ]] && echo "enabled" || echo "disabled")]
- Cemu (Wii U) [$([[ "$USE_CEMU" -eq 1 ]] && echo "enabled" || echo "disabled")]
- DuckStation (PS1) [$([[ "$USE_DUCKSTATION" -eq 1 ]] && echo "enabled" || echo "disabled")]
EOF

  printf '\nPerformance helpers:\n'
  printf -- '- GameMode: %s\n' "$([[ "$USE_GAMEMODE" -eq 1 ]] && echo "enabled" || echo "disabled")"
  printf -- '- MangoHud: %s\n' "$([[ "$USE_MANGOHUD" -eq 1 ]] && echo "enabled (set USE_MANGOHUD=1 before launching wrappers)" || echo "disabled")"

  printf '\nDone. Open your app menu and search for the emulator names.\n'
  printf 'If one does not appear immediately, log out and back in once.\n'
  printf 'Legal note: use your own BIOS, firmware, and game dumps where required.\n\n'
}

main() {
  if ! is_ubuntu_like; then
    warn "This script is intended for Ubuntu-family systems. Continuing anyway."
  fi

  install_apt_packages
  add_flatpak_remotes

  install_flatpak flathub org.ppsspp.PPSSPP
  install_flatpak dolphin org.DolphinEmu.dolphin-emu
  install_flatpak flathub net.pcsx2.PCSX2
  install_flatpak flathub net.rpcs3.RPCS3

  if [[ "$USE_RMG" -eq 1 ]]; then
    install_flatpak flathub com.github.Rosalie241.RMG
  fi

  if [[ "$USE_GOPHER64" -eq 1 ]]; then
    install_flatpak flathub io.github.gopher64.gopher64
  fi

  if [[ "$USE_RETROARCH" -eq 1 ]]; then
    install_flatpak flathub org.libretro.RetroArch
  fi

  if [[ "$USE_FLYCAST" -eq 1 ]]; then
    install_flatpak flathub org.flycast.Flycast
  fi

  if [[ "$USE_MELONDS" -eq 1 ]]; then
    install_flatpak flathub net.kuribo64.melonDS
  fi

  if [[ "$USE_CEMU" -eq 1 ]]; then
    install_flatpak flathub info.cemu.Cemu
  fi

  log "Creating optimized launchers"
  write_flatpak_launcher "ppsspp"     "PPSSPP"     "PSP Emulator"                        "org.ppsspp.PPSSPP"           "org.ppsspp.PPSSPP"           "PSP;PlayStation Portable;Emulator;"
  write_flatpak_launcher "dolphin"    "Dolphin"    "GameCube and Wii Emulator"           "org.DolphinEmu.dolphin-emu"  "org.DolphinEmu.dolphin-emu"  "GameCube;Wii;Nintendo;Emulator;"
  write_flatpak_launcher "pcsx2"      "PCSX2"      "PlayStation 2 Emulator"              "net.pcsx2.PCSX2"             "net.pcsx2.PCSX2"             "PS2;PlayStation 2;Emulator;"
  write_flatpak_launcher "rpcs3"      "RPCS3"      "PlayStation 3 Emulator"              "net.rpcs3.RPCS3"             "net.rpcs3.RPCS3"             "PS3;PlayStation 3;Emulator;"

  if [[ "$USE_RMG" -eq 1 ]]; then
    write_flatpak_launcher "rmg" "RMG" "Nintendo 64 Emulator" "com.github.Rosalie241.RMG" "com.github.Rosalie241.RMG" "N64;Nintendo 64;Emulator;"
  fi

  if [[ "$USE_GOPHER64" -eq 1 ]]; then
    write_flatpak_launcher "gopher64" "Gopher64" "Nintendo 64 Emulator" "io.github.gopher64.gopher64" "io.github.gopher64.gopher64" "N64;Nintendo 64;Emulator;"
  fi

  if [[ "$USE_RETROARCH" -eq 1 ]]; then
    write_flatpak_launcher "retroarch" "RetroArch" "Frontend for emulators and game engines" "org.libretro.RetroArch" "org.libretro.RetroArch" "Retro;Libretro;Emulator;"
  fi

  if [[ "$USE_FLYCAST" -eq 1 ]]; then
    write_flatpak_launcher "flycast" "Flycast" "Dreamcast, Naomi, and Atomiswave Emulator" "org.flycast.Flycast" "org.flycast.Flycast" "Dreamcast;Naomi;Atomiswave;Sega;Emulator;"
  fi

  if [[ "$USE_MELONDS" -eq 1 ]]; then
    write_flatpak_launcher "melonds" "melonDS" "Nintendo DS and DSi Emulator" "net.kuribo64.melonDS" "net.kuribo64.melonDS" "DS;DSi;Nintendo DS;Emulator;"
  fi

  if [[ "$USE_CEMU" -eq 1 ]]; then
    write_flatpak_launcher "cemu" "Cemu" "Wii U Emulator" "info.cemu.Cemu" "info.cemu.Cemu" "Wii U;Nintendo;Emulator;"
  fi

  if [[ "$USE_DUCKSTATION" -eq 1 ]]; then
    download_duckstation_appimage || true
  fi

  apply_flatpak_overrides

  log "Refreshing Flatpak runtimes"
  flatpak update -y || true

  refresh_desktop
  print_summary
}

main "$@"
