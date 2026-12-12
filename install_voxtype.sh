#!/usr/bin/env bash
set -euo pipefail

echo "=== VoxType Installer ==="

if command -v voxtype >/dev/null 2>&1 && command -v voxtype-audio-bridge >/dev/null 2>&1; then
    echo "VoxType and voxtype-audio-bridge are already installed!"
    exit 0
fi

# Detect distro
DISTRO_ID=""
if [ -f /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    DISTRO_ID="${ID:-}"
fi

# 1. Arch-based distros (AUR helpers)
if command -v paru >/dev/null 2>&1; then
    echo "Detected paru (Arch). Installing voxtype..."
    paru -S --noconfirm voxtype
    exit 0
elif command -v yay >/dev/null 2>&1; then
    echo "Detected yay (Arch). Installing voxtype..."
    yay -S --noconfirm voxtype
    exit 0
fi

# 2. Universal Cargo install (works on Fedora, Ubuntu, Debian, openSUSE, NixOS, etc.)
if command -v cargo >/dev/null 2>&1; then
    echo "Installing voxtype via cargo..."
    cargo install voxtype
    exit 0
fi

# 3. Fallback: try installing cargo/rustup or guide user
echo "No AUR helper (paru/yay) or cargo found on $DISTRO_ID."
echo "Please install Rust/Cargo (https://rustup.rs) or download a release from:"
echo "https://github.com/peteonrails/voxtype/releases"
exit 1
