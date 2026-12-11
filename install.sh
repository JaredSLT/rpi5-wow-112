#!/usr/bin/env bash
# Clone, build, and install Box86 + Box64, then install Wine, on a Raspberry Pi 5
# so a World of Warcraft 1.12.1 client you already own can be launched.
#
# Wine is NOT compiled on the Pi. An x86 Wine build has to be produced by an
# i686 toolchain; a native compile would emit AArch64 Wine, which cannot run
# WoW.exe. This script installs Kron4ek's official Wine builds (the approach
# Box64's own docs recommend) and verifies the Wine 10.0 checksums.
set -euo pipefail

BOX86_REPO="${BOX86_REPO:-https://github.com/ptitSeb/box86.git}"
BOX86_BRANCH="${BOX86_BRANCH:-master}"
BOX64_REPO="${BOX64_REPO:-https://github.com/ptitSeb/box64.git}"
BOX64_BRANCH="${BOX64_BRANCH:-main}"
WINE_VERSION="${WINE_VERSION:-10.0}"
SRC_ROOT="${SRC_ROOT:-$HOME/src/wow112-build}"
REPO_RAW="${REPO_RAW:-https://raw.githubusercontent.com/JaredSLT/rpi5-wow-112/main}"

# Pinned in the Wine 10.0 release notes:
# https://github.com/Kron4ek/Wine-Builds/releases/tag/10.0
WINE10_SHA_X86="c5be273749f5c513b3edf7ad79d8214be558b80c67c6ca343d2f17fdcc30c2d2"
WINE10_SHA_WOW64="aeebbbf239e548f0136f1cd72a2e109dd9a572a8f703da3c09fa40d74d5c255f"

FORCE=0
REBUILD=0
SKIP_PREFIX=0
CLIENT=""

log() { printf '\033[1;32m[install]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[install]\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31m[install]\033[0m %s\n' "$*" >&2; exit 1; }
trap 'die "Failed at line $LINENO. Scroll up for the compiler or apt error."' ERR

# Box86 cannot map wineserver's 4K ELF segments on a 16K page kernel.
# Return only for 4096. Anything else exits before clones and compiles.
gate_kernel_page_size() {
  local page cfg img tmp line trimmed
  local -a lines=()
  local has_good=0 replaced=0

  if [[ -n "${WOW112_PAGE_SIZE+x}" ]]; then
    page="$WOW112_PAGE_SIZE"
  else
    page="$(getconf PAGE_SIZE 2>/dev/null || echo unknown)"
  fi
  if [[ "$page" == "4096" ]]; then
    return 0
  fi
  if [[ "$page" != "16384" ]]; then
    die "Kernel page size is ${page}. Box86 needs 4096 and will not continue."
  fi

  if [[ -n "${WOW112_BOOT_CONFIG+x}" ]]; then
    cfg="$WOW112_BOOT_CONFIG"
  elif [[ -f /boot/firmware/config.txt ]]; then
    cfg=/boot/firmware/config.txt
  elif [[ -f /boot/config.txt ]]; then
    cfg=/boot/config.txt
  else
    die "Boot config was not found (/boot/firmware/config.txt or /boot/config.txt)."
  fi

  if [[ -n "${WOW112_KERNEL_IMAGE+x}" ]]; then
    img="$WOW112_KERNEL_IMAGE"
  else
    img="$(dirname "$cfg")/kernel8.img"
  fi

  if [[ ! -f "$img" ]]; then
    # Test overrides and the page-check-only path must not call sudo or apt.
    if [[ -n "${WOW112_BOOT_CONFIG+x}" || "${WOW112_PAGE_CHECK_ONLY:-}" == "1" ]]; then
      die "kernel8.img is missing. Install linux-image-rpi-v8, then run install.sh again."
    fi
    log "Installing linux-image-rpi-v8 so the 4K kernel image is present"
    sudo DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get install -y linux-image-rpi-v8
    if [[ ! -f "$img" ]]; then
      die "linux-image-rpi-v8 did not provide kernel8.img."
    fi
  fi

  [[ -f "$cfg" ]] || die "Boot config was not found: $cfg"
  mapfile -t lines < "$cfg"
  for line in "${lines[@]+"${lines[@]}"}"; do
    trimmed="${line#"${line%%[![:space:]]*}"}"
    trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"
    if [[ -n "$trimmed" && "${trimmed:0:1}" != "#" && "$trimmed" == "kernel=kernel8.img" ]]; then
      has_good=1
      break
    fi
  done

  tmp="$(mktemp)"
  for line in "${lines[@]+"${lines[@]}"}"; do
    trimmed="${line#"${line%%[![:space:]]*}"}"
    trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"
    if [[ -n "$trimmed" && "${trimmed:0:1}" != "#" && "$trimmed" == kernel=* ]]; then
      if [[ "$has_good" -eq 1 ]]; then
        if [[ "$trimmed" == "kernel=kernel8.img" && "$replaced" -eq 0 ]]; then
          printf '%s\n' "$line" >> "$tmp"
          replaced=1
        fi
      elif [[ "$replaced" -eq 0 ]]; then
        printf '%s\n' "kernel=kernel8.img" >> "$tmp"
        replaced=1
      fi
    else
      printf '%s\n' "$line" >> "$tmp"
    fi
  done
  if [[ "$has_good" -eq 0 && "$replaced" -eq 0 ]]; then
    printf '%s\n' "kernel=kernel8.img" >> "$tmp"
  fi
  if [[ -n "${WOW112_BOOT_CONFIG+x}" ]]; then
    cat "$tmp" > "$cfg"
  else
    sudo tee "$cfg" >/dev/null < "$tmp"
  fi
  rm -f "$tmp"
  die "Box86 cannot map wineserver when the page size is 16384. kernel=kernel8.img is set. reboot so the 4K kernel loads, then run install.sh again."
}

usage() {
  cat <<'EOF'
Usage: bash install.sh [options]

Clone, build, and install Box86 and Box64 for a Raspberry Pi 5, install Wine,
the libraries those emulators call into, and a `wow112` launcher.

The WoW 1.12.1 client is not downloaded. Copy a client you already own onto
the Pi and pass it with --client, or later run:
  wow112 --client /path/to/folder-containing-WoW.exe

Options:
  --client DIR     Remember the client directory and write a first-run config
  --rebuild        Pull and recompile even if box86/box64 are already installed
  --skip-prefix    Do not create the Wine prefix at the end
  --wine-version V Install a different Kron4ek Wine version (checksum verified
                   only for 10.0)
  --jobs N         Compiler jobs (default: picked from RAM)
  --src DIR        Where to clone sources (default: ~/src/wow112-build)
  --force          Do not require a Raspberry Pi 5 (unsupported)
  -h, --help       Show this help
EOF
}

if [[ "${WOW112_PAGE_CHECK_ONLY:-}" == "1" ]]; then
  gate_kernel_page_size
  printf '%s\n' "page size ok"
  exit 0
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --client)
      [[ $# -ge 2 ]] || die "--client needs a directory"
      CLIENT="$2"
      shift 2
      ;;
    --rebuild) REBUILD=1; shift ;;
    --skip-prefix) SKIP_PREFIX=1; shift ;;
    --force) FORCE=1; shift ;;
    --wine-version)
      [[ $# -ge 2 ]] || die "--wine-version needs a version such as 10.0"
      WINE_VERSION="$2"
      shift 2
      ;;
    --jobs)
      [[ $# -ge 2 ]] || die "--jobs needs a number"
      JOBS="$2"
      shift 2
      ;;
    --src)
      [[ $# -ge 2 ]] || die "--src needs a directory"
      SRC_ROOT="$2"
      shift 2
      ;;
    *) die "Unknown option: $1 (try --help)" ;;
  esac
done

if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
  die "Run this as your desktop user, not root. The script will sudo for apt and install."
fi
command -v sudo >/dev/null 2>&1 || die "sudo is required."
sudo -v
export PATH="/usr/local/bin:${PATH}"

if [[ "$(uname -m)" != "aarch64" ]]; then
  die "This needs 64-bit Raspberry Pi OS (uname -m is $(uname -m)). 32-bit Pi OS cannot host Box64, and Box86 on a 32-bit userland is a different build."
fi

if [[ -r /etc/os-release ]]; then
  # shellcheck disable=SC1091
  source /etc/os-release
  case "${ID:-}" in
    debian|ubuntu|raspbian|linuxmint) ;;
    *)
      case "${ID_LIKE:-}" in
        *debian*) ;;
        *) die "Need a Debian-family OS (Raspberry Pi OS, Debian, or Ubuntu). Detected ID=${ID:-unknown}." ;;
      esac
      ;;
  esac
else
  die "/etc/os-release is missing; not sure this is a Debian-family system."
fi

PI_MODEL="unknown"
if [[ -r /proc/device-tree/model ]]; then
  PI_MODEL="$(tr -d '\0' </proc/device-tree/model)"
fi
if [[ "$PI_MODEL" == *"Raspberry Pi 5"* ]]; then
  BOX64_CMAKE=(-DRPI5ARM64=1)
  log "Detected $PI_MODEL"
else
  if [[ "$FORCE" -ne 1 ]]; then
    die "This build is for a Raspberry Pi 5 (detected: $PI_MODEL). Re-run with --force only if you know you want generic ARM64 flags."
  fi
  warn "Not a Pi 5 ($PI_MODEL). Building Box64 with generic -DARM64=1 -DARM_DYNAREC=ON."
  BOX64_CMAKE=(-DARM64=1 -DARM_DYNAREC=ON)
fi

gate_kernel_page_size
log "Kernel page size: 4096"

MEM_MB="$(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo)"
if [[ -z "${JOBS:-}" ]]; then
  if (( MEM_MB >= 7500 )); then
    JOBS="$(nproc)"
  elif (( MEM_MB >= 3500 )); then
    JOBS=2
  else
    JOBS=1
  fi
fi
log "RAM ${MEM_MB} MB, using ${JOBS} compile job(s)."

FREE_KB="$(df -Pk "$HOME" | awk 'NR==2 {print $4}')"
if (( FREE_KB < 3500000 )); then
  die "Need at least 3.5 GB free under $HOME (have $((FREE_KB / 1024)) MB). Box86, Box64, and Wine do not fit otherwise."
fi

ensure_swap() {
  local swap_mb
  swap_mb="$(awk '/SwapTotal/ {printf "%d", $2/1024}' /proc/meminfo)"
  if (( MEM_MB >= 7000 || swap_mb >= 2048 )); then
    return 0
  fi
  if [[ -f /swapfile-wow112 ]]; then
    sudo swapon /swapfile-wow112 2>/dev/null || true
    return 0
  fi
  log "Less than 7 GB RAM and little swap. Creating /swapfile-wow112 (2 GB) so the link step survives."
  sudo fallocate -l 2G /swapfile-wow112 2>/dev/null || sudo dd if=/dev/zero of=/swapfile-wow112 bs=1M count=2048 status=progress
  sudo chmod 600 /swapfile-wow112
  sudo mkswap /swapfile-wow112
  sudo swapon /swapfile-wow112
  if ! grep -q '/swapfile-wow112' /etc/fstab; then
    echo '/swapfile-wow112 none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
  fi
}

install_available() {
  local arch="${1:-}"
  shift
  local pkg candidate
  local -a found=()
  for pkg in "$@"; do
    if [[ -n "$arch" ]]; then
      candidate="${pkg}:${arch}"
    else
      candidate="$pkg"
    fi
    if apt-cache show "$candidate" >/dev/null 2>&1; then
      found+=("$candidate")
      continue
    fi
    # Names that already end in t64 must not become *t64t64.
    if [[ "$pkg" == *t64 ]]; then
      warn "No ${pkg}${arch:+:$arch} in this distro; skipping."
      continue
    fi
    if [[ -n "$arch" ]]; then
      candidate="${pkg}t64:${arch}"
    else
      candidate="${pkg}t64"
    fi
    if apt-cache show "$candidate" >/dev/null 2>&1; then
      found+=("$candidate")
      continue
    fi
    warn "No ${pkg}${arch:+:$arch} (or ${pkg}t64) in this distro; skipping."
  done
  if ((${#found[@]} == 0)); then
    return 0
  fi
  sudo DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get install -y "${found[@]}"
}

apt_update() {
  sudo DEBIAN_FRONTEND=noninteractive apt-get update
}

clone_or_update() {
  local url="$1" dest="$2" branch="$3"
  mkdir -p "$(dirname "$dest")"
  export GIT_TERMINAL_PROMPT=0
  if [[ -d "$dest/.git" ]]; then
    log "Updating $(basename "$dest") ($branch)"
    git -C "$dest" fetch --depth 1 origin "$branch"
    git -C "$dest" checkout -B "$branch" FETCH_HEAD
  else
    rm -rf "$dest"
    log "Cloning $(basename "$dest") ($branch)"
    git clone --depth 1 --branch "$branch" "$url" "$dest"
  fi
}

configure_and_build() {
  local src_dir="$1"
  local cflags="$2"
  shift 2
  rm -rf "${src_dir}/build" 2>/dev/null || sudo rm -rf "${src_dir}/build"
  mkdir -p "${src_dir}/build"
  # The subshell keeps `set -e` local so a failed first attempt can be retried.
  (
    set -euo pipefail
    cd "${src_dir}/build"
    if [[ -n "$cflags" ]]; then
      cmake "$@" -DCMAKE_C_FLAGS="$cflags" ..
    else
      cmake "$@" ..
    fi
    make -j"$JOBS"
  )
}

verify_sha256() {
  local file="$1" expected="$2"
  if [[ -z "$expected" ]]; then
    warn "No pinned checksum for $(basename "$file"); not verifying."
    return 0
  fi
  echo "${expected}  ${file}" | sha256sum -c -
}

download_wine() {
  local flavor="$1" dest="$2" sha="$3"
  local name="wine-${WINE_VERSION}-${flavor}.tar.xz"
  local url="https://github.com/Kron4ek/Wine-Builds/releases/download/${WINE_VERSION}/${name}"
  local stamp="${dest}/.wow112-version"
  if [[ -f "$dest/bin/wine" && -f "$stamp" ]] && [[ "$(cat "$stamp")" == "$WINE_VERSION" ]] && [[ "$REBUILD" -ne 1 ]]; then
    log "Wine ${flavor} ${WINE_VERSION} already in $dest"
    return 0
  fi
  local tmp tarball extracted
  tmp="$(mktemp -d)"
  tarball="$tmp/$name"
  log "Downloading $url"
  curl -fL --retry 3 --retry-delay 2 -o "$tarball" "$url"
  verify_sha256 "$tarball" "$sha"
  tar -xJf "$tarball" -C "$tmp"
  extracted="$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
  [[ -n "$extracted" && -f "$extracted/bin/wine" ]] || die "Archive $name did not contain bin/wine"
  sudo rm -rf "$dest"
  sudo mv "$extracted" "$dest"
  echo "$WINE_VERSION" | sudo tee "$dest/.wow112-version" >/dev/null
  sudo chmod -R a+rX "$dest"
  rm -rf "$tmp"
}

install_launcher() {
  local here
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  sudo mkdir -p /etc/wow112 /usr/local/bin
  if [[ -f "$here/bin/wow112" && -f "$here/config/defaults.env" ]]; then
    sudo install -m 0755 "$here/bin/wow112" /usr/local/bin/wow112
    if [[ ! -f /etc/wow112/defaults.env ]]; then
      sudo install -m 0644 "$here/config/defaults.env" /etc/wow112/defaults.env
    else
      sudo install -m 0644 "$here/config/defaults.env" /etc/wow112/defaults.env.dist
      log "Left existing /etc/wow112/defaults.env in place; new defaults saved as defaults.env.dist"
    fi
  else
    log "Fetching launcher from $REPO_RAW"
    local tmp
    tmp="$(mktemp -d)"
    curl -fL --retry 3 -o "$tmp/wow112" "$REPO_RAW/bin/wow112"
    curl -fL --retry 3 -o "$tmp/defaults.env" "$REPO_RAW/config/defaults.env"
    sudo install -m 0755 "$tmp/wow112" /usr/local/bin/wow112
    if [[ ! -f /etc/wow112/defaults.env ]]; then
      sudo install -m 0644 "$tmp/defaults.env" /etc/wow112/defaults.env
    fi
    rm -rf "$tmp"
  fi
  if [[ ! -x /usr/local/bin/winetricks ]]; then
    sudo curl -fL --retry 3 -o /usr/local/bin/winetricks \
      https://raw.githubusercontent.com/Winetricks/winetricks/master/src/winetricks
    sudo chmod 0755 /usr/local/bin/winetricks
  fi
}

write_desktop_entry() {
  local apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  mkdir -p "$apps"
  cat >"$apps/wow112.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=WoW 1.12.1
Comment=Launch a local World of Warcraft 1.12.1 client under Box86 and Wine
Exec=wow112
Terminal=false
Categories=Game;
EOF
}

enable_binfmt() {
  if command -v systemctl >/dev/null 2>&1; then
    sudo systemctl restart systemd-binfmt || warn "Could not restart systemd-binfmt. Reboot after the install."
  fi
  if [[ ! -d /proc/sys/fs/binfmt_misc ]]; then
    sudo mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc 2>/dev/null || true
  fi
  local name
  for name in box86 box64; do
    if [[ -e "/proc/sys/fs/binfmt_misc/$name" ]]; then
      log "$name binfmt is registered"
    else
      warn "$name binfmt is not registered yet. Reboot once if Wine cannot find wineserver."
    fi
  done
}

LIBS=(
  libgl1
  libglu1-mesa
  libgl1-mesa-dri
  mesa-libgallium
  mesa-vulkan-drivers
  libvulkan1
  libx11-6
  libxext6
  libxcursor1
  libxi6
  libxrandr2
  libxrender1
  libxxf86vm1
  libxinerama1
  libxcomposite1
  libxfixes3
  libsm6
  libfreetype6
  libfontconfig1
  libasound2t64
  libasound2-plugins
  libpulse0
  libdbus-1-3
  libudev1
  libgnutls30t64
  libcups2t64
  libgssapi-krb5-2
  libkrb5-3
  libssl3t64
  zlib1g
  libusb-1.0-0
  libxml2
  libpng16-16t64
  libjpeg62-turbo
  libcap2
  libncurses6
  libtinfo6
  libstdc++6
  libc6
  libglib2.0-0t64
  libnss3
  libnspr4
  libunwind8
  libsdl2-2.0-0
  libosmesa6
)

log "World of Warcraft itself is not downloaded. You supply the 1.12.1 client."
ensure_swap

log "Installing build tools"
apt_update || die "apt-get update failed."
sudo DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get install -y \
  git cmake build-essential gcc-arm-linux-gnueabihf \
  ca-certificates curl wget xz-utils unzip cabextract \
  python3 xvfb pkg-config

log "Enabling armhf multiarch (Box86 calls 32-bit ARM libraries such as libGL)"
if ! dpkg --print-foreign-architectures | grep -qx armhf; then
  sudo dpkg --add-architecture armhf
fi
apt_update || die "apt-get update failed after adding armhf. A third-party apt repo may not publish armhf. Add [arch=arm64] to that deb line and re-run."

sudo DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get install -y libc6:armhf
install_available "" "${LIBS[@]}" mesa-utils fonts-liberation fonts-dejavu-core pipewire-pulse
install_available armhf "${LIBS[@]}"

BOX86_SRC="${SRC_ROOT}/box86"
BOX64_SRC="${SRC_ROOT}/box64"

if [[ -x /usr/local/bin/box86 && "$REBUILD" -ne 1 ]]; then
  log "box86 already installed at /usr/local/bin/box86 (pass --rebuild to compile again)"
else
  clone_or_update "$BOX86_REPO" "$BOX86_SRC" "$BOX86_BRANCH"
  log "Building Box86 (-DRPI4ARM64=1, the upstream 64-bit Pi profile; there is no separate Pi 5 flag)"
  # Drop the ERR trap for the first attempt so a toolchain failure can be retried.
  trap - ERR
  set +e
  configure_and_build "$BOX86_SRC" "" -DRPI4ARM64=1 -DNOGIT=1 -DCMAKE_BUILD_TYPE=RelWithDebInfo
  box86_rc=$?
  set -euo pipefail
  trap 'die "Failed at line $LINENO. Scroll up for the compiler or apt error."' ERR
  if [[ "$box86_rc" -ne 0 ]]; then
    warn "Box86 failed. Retrying with -D_FILE_OFFSET_BITS=64 (time64 toolchain workaround)."
    configure_and_build "$BOX86_SRC" "-D_FILE_OFFSET_BITS=64" -DRPI4ARM64=1 -DNOGIT=1 -DCMAKE_BUILD_TYPE=RelWithDebInfo
  fi
  sudo make -C "${BOX86_SRC}/build" install
fi

if [[ -x /usr/local/bin/box64 && "$REBUILD" -ne 1 ]]; then
  log "box64 already installed at /usr/local/bin/box64 (pass --rebuild to compile again)"
else
  clone_or_update "$BOX64_REPO" "$BOX64_SRC" "$BOX64_BRANCH"
  log "Building Box64 (${BOX64_CMAKE[*]})"
  # BOX32 is left off. It registers the same i386 ELF magic as Box86 and the
  # two binfmt handlers would fight. WoW's default path is Box86. The --box64
  # launcher uses 64-bit Wine WOW64, which does not need BOX32.
  configure_and_build "$BOX64_SRC" "" "${BOX64_CMAKE[@]}" -DNOGIT=1 -DCMAKE_BUILD_TYPE=RelWithDebInfo
  sudo make -C "${BOX64_SRC}/build" install
fi

sudo ldconfig || true
enable_binfmt

SHA_X86=""
SHA_WOW64=""
if [[ "$WINE_VERSION" == "10.0" ]]; then
  SHA_X86="$WINE10_SHA_X86"
  SHA_WOW64="$WINE10_SHA_WOW64"
else
  warn "Wine $WINE_VERSION is not pinned in this script. The download will not be checksum-verified."
fi

download_wine "x86" /opt/wine-x86 "$SHA_X86"
download_wine "amd64-wow64" /opt/wine-wow64 "$SHA_WOW64"

install_launcher
write_desktop_entry

hash -r || true
log "Checking Wine under Box86"
box86 /opt/wine-x86/bin/wine --version
log "Checking Wine under Box64"
box64 /opt/wine-wow64/bin/wine --version

if [[ -n "$CLIENT" ]]; then
  [[ -d "$CLIENT" ]] || die "--client is not a directory: $CLIENT"
  CLIENT="$(cd "$CLIENT" && pwd)"
  /usr/local/bin/wow112 --client "$CLIENT" --prepare
fi

if [[ "$SKIP_PREFIX" -eq 0 ]]; then
  log "Creating the Box86 Wine prefix (Windows XP, core fonts, virtual desktop)."
  if ! /usr/local/bin/wow112 --init; then
    warn "Prefix setup failed. After a reboot, run: wow112 --init"
  fi
else
  log "Skipped Wine prefix (--skip-prefix). Run: wow112 --init"
fi

cat <<EOF

Done.

  Launcher:  wow112
  Box86 Wine: /opt/wine-x86   (default, 32-bit, this is what 1.12.1 should use)
  Box64 Wine: /opt/wine-wow64 (alternate: wow112 --box64)
  Prefix:    ${HOME}/.wine-wow112
  Sources:   ${SRC_ROOT}

Next, point it at a 1.12.1 client you already own (the folder that contains WoW.exe):

  wow112 --client /path/to/WoW1.12.1

Then just:

  wow112

Edit realmlist.wtf in that folder yourself. A missing file is filled with
127.0.0.1 so nothing is contacted by accident.

If the first launch cannot start wineserver, reboot once so binfmt_misc reloads.
Recompile later with:  bash install.sh --rebuild
EOF
