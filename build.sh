#!/usr/bin/env bash
# build.sh — SLK Kernel Builder
set -euo pipefail

KERNEL_VERSION="7.1.3"
CONFIG_FILE="config-${KERNEL_VERSION}"
NUM_CORES=$(nproc)
BUILD_DIR="/usr/src/linux-${KERNEL_VERSION}-slk"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

msg()  { echo -e "${GREEN}[SLK]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
err()  { echo -e "${RED}[ERR]${NC} $1"; exit 1; }

usage() {
    echo "Usage: ./build.sh [OPTIONS]"
    echo ""
    echo "Options:"
    echo "  --config-only    Only generate/update kernel config"
    echo "  --install-only   Install existing build without rebuilding"
    echo "  --tui            Launch the SLK-TUI configurator"
    echo "  --clean          Remove build artifacts"
    echo "  --help           Show this help"
    exit 0
}

[ $# -gt 0 ] && case "$1" in
    --help)       usage ;;
    --config-only) CONFIG_ONLY=1 ;;
    --install-only) INSTALL_ONLY=1 ;;
    --tui)        TUI_MODE=1 ;;
    --clean)      CLEAN_MODE=1 ;;
esac

# ── TUI shortcut ──────────────────────────────────────────────────────────
if [ "${TUI_MODE:-0}" = "1" ]; then
    if [ -f "${SCRIPT_DIR}/slk-tui/bin/slk-tui.sh" ]; then
        exec "${SCRIPT_DIR}/slk-tui/bin/slk-tui.sh" "${SCRIPT_DIR}/${CONFIG_FILE}"
    else
        msg "Initializing TUI submodule..."
        cd "${SCRIPT_DIR}" && git submodule update --init 2>/dev/null
        if [ ! -f "${SCRIPT_DIR}/slk-tui/bin/slk-tui.sh" ]; then
            msg "SLK-TUI not found as submodule. Cloning directly..."
            git clone --depth 1 https://github.com/spivanatalie64/SLK-TUI.git "${SCRIPT_DIR}/slk-tui"
        fi
        exec "${SCRIPT_DIR}/slk-tui/bin/slk-tui.sh" "${SCRIPT_DIR}/${CONFIG_FILE}"
    fi
fi
        

# ── Clean mode ────────────────────────────────────────────────────────────
if [ "${CLEAN_MODE:-0}" = "1" ]; then
    msg "Cleaning build directory: ${BUILD_DIR}"
    sudo rm -rf "${BUILD_DIR}"
    msg "Done."
    exit 0
fi

# ── Install only ──────────────────────────────────────────────────────────
if [ "${INSTALL_ONLY:-0}" = "1" ]; then
    if [ ! -d "${BUILD_DIR}" ]; then
        err "No build found at ${BUILD_DIR}. Run build.sh first."
    fi
    msg "Installing from existing build..."
    cd "${BUILD_DIR}"
    sudo make modules_install
    sudo cp arch/x86/boot/bzImage "/boot/vmlinuz-linux-slk"
    sudo cp System.map "/boot/System.map-linux-slk"
    sudo cp .config "/boot/config-linux-slk"
    sudo mkinitcpio --kernel slk --generate "/boot/initramfs-linux-slk.img"
    sudo grub-mkconfig -o /boot/grub/grub.cfg
    msg "Install complete. Reboot to boot linux-slk."
    exit 0
fi

# ── Prerequisites ─────────────────────────────────────────────────────────
msg "Checking build tools..."
MISSING=()
for cmd in make gcc bc flex bison rsync wget; do
    command -v "$cmd" &>/dev/null || MISSING+=("$cmd")
done
if [ ${#MISSING[@]} -gt 0 ]; then
    warn "Missing tools: ${MISSING[*]}"
    msg "Installing build dependencies..."
    sudo pacman -S --needed base-devel bc flex bison cpio elfutils openssl kmod mkinitcpio wget
fi

# ── Clone TUI if missing ──────────────────────────────────────────────────
if [ ! -d "slk-tui" ]; then
    msg "Cloning SLK-TUI (interactive configurator)..."
    git clone --depth 1 https://github.com/spivanatalie64/SLK-TUI.git slk-tui
fi

# ── Download kernel source ────────────────────────────────────────────────
if [ ! -d "${BUILD_DIR}" ]; then
    msg "Downloading Linux ${KERNEL_VERSION}..."
    TARBALL="linux-${KERNEL_VERSION}.tar.xz"
    TARBALL_SIG="${TARBALL}.sign"
    cd /tmp
    wget -q --show-progress "https://cdn.kernel.org/pub/linux/kernel/v7.x/${TARBALL}"
    wget -q "https://cdn.kernel.org/pub/linux/kernel/v7.x/${TARBALL_SIG}" || true
    if command -v gpgv &>/dev/null && [ -f "${TARBALL_SIG}" ]; then
        gpgv --keyring /usr/share/pacman/keyrings/archlinux.gpg \
            "${TARBALL_SIG}" "${TARBALL}" 2>/dev/null && msg "Signature verified" \
            || warn "Signature verification skipped"
    fi
    msg "Extracting..."
    tar xf "${TARBALL}"
    sudo mv "linux-${KERNEL_VERSION}" "${BUILD_DIR}"
    rm -f "${TARBALL}" "${TARBALL_SIG}"
else
    msg "Source already exists at ${BUILD_DIR}"
fi

cd "${BUILD_DIR}"

# ── Apply config ──────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [ -f "${SCRIPT_DIR}/${CONFIG_FILE}" ]; then
    msg "Applying hardware-tuned config..."
    cp "${SCRIPT_DIR}/${CONFIG_FILE}" .config
else
    warn "No prebuilt config found. Generating from current kernel..."
    if [ -f /proc/config.gz ]; then
        zcat /proc/config.gz > .config
    else
        make defconfig
    fi
    msg "Running localmodconfig (strips unused drivers)..."
    make localmodconfig
fi

make olddefconfig

# ── Config only mode ──────────────────────────────────────────────────────
if [ "${CONFIG_ONLY:-0}" = "1" ]; then
    msg "Config generated at ${BUILD_DIR}/.config"
    cp .config "${SCRIPT_DIR}/${CONFIG_FILE}"
    msg "Copied to ${SCRIPT_DIR}/${CONFIG_FILE}"
    exit 0
fi

# ── Build ─────────────────────────────────────────────────────────────────
msg "Building kernel (${NUM_CORES} threads)..."
make -j"${NUM_CORES}" bzImage 2>&1 | tail -5

msg "Building modules..."
make -j"${NUM_CORES}" modules 2>&1 | tail -5

# ── Install ───────────────────────────────────────────────────────────────
msg "Installing..."
sudo make modules_install
sudo cp arch/x86/boot/bzImage "/boot/vmlinuz-linux-slk"
sudo cp System.map "/boot/System.map-linux-slk"
sudo cp .config "/boot/config-linux-slk"
sudo cp .config "${SCRIPT_DIR}/${CONFIG_FILE}"

msg "Generating initramfs..."
if command -v mkinitcpio &>/dev/null; then
    sudo mkinitcpio --kernel slk --generate "/boot/initramfs-linux-slk.img"
fi

msg "Updating GRUB..."
if command -v grub-mkconfig &>/dev/null; then
    sudo grub-mkconfig -o /boot/grub/grub.cfg
fi

msg ""
msg "=========================================="
msg " Build Complete!"
msg " Kernel: linux-slk (${KERNEL_VERSION})"
msg " Image:  /boot/vmlinuz-linux-slk"
msg " Config: /boot/config-linux-slk"
msg ""
msg " Reboot and select 'linux-slk' from GRUB."
msg "=========================================="
