# SLK — Sprungles' Linux Kernel Builds

Custom, hardware-tuned Linux kernel builds. No bloat. No generic configs.
Every kernel in here is configured for a specific machine.

---

## Target Hardware — HP ProLiant DL380 G7

This build targets an HP ProLiant DL380 G7 rack server
manufactured by Hewlett-Packard (now HPE). Here is the full spec:

### System

| Component | Detail |
|-----------|--------|
| Model     | HP ProLiant DL380 G7 |
| Chassis   | 2U rack-mount server |
| iLO       | HP Integrated Lights-Out Standard (2nd gen) |

### CPU

| Property | Value |
|----------|-------|
| Model    | 2x Intel Xeon E5649 @ 2.53 GHz |
| Arch     | Westmere-EP (32 nm, Socket 1366 LGA) |
| Cores    | 6 per socket (12 physical, 24 with Hyper-Threading) |
| Cache    | 12 MB L3 per socket |
| Features | SSE4.2, AES-NI, VMX (VT-x), EPT, FlexPriority, IBRS, IBPB, STIBP, SSBD, PTI |

Both sockets are populated. The system has 24 logical processors.

### Memory

| Property | Value |
|----------|-------|
| Total    | 64 GB |
| Type     | DDR3 ECC Registered |
| Channels | 3 per socket (triple-channel) |

### Graphics

| Property | Value |
|----------|-------|
| GPU      | AMD/ATI ES1000 (RV100) — PCI ID `1002:515e` |
| VRAM     | 16 MB (128 MB memory aperture) |
| Type     | 2D-only embedded server GPU |
| Bus      | PCI slot 01:03.0 |
| Driver   | `radeon` (kernel DRM modesetting) + custom `xf86-video-es1000` (Xorg) |

**The ES1000 is the worst GPU ever made.** It has 16 MB of VRAM and
zero 3D capability. At 1920×1080×32bpp, a single framebuffer takes
~8 MB. Double buffering consumes all 16 MB. Triple buffering
is impossible. This hardware limit dictates many of the kernel
config decisions.

### Storage

| Property | Value |
|----------|-------|
| Controller | HP Smart Array P410i (onboard) |
| Disk       | 1.6 TB logical volume (SATA HDD, 7200 RPM) |
| Interface  | SATA 3 Gbps via ICH10 |

### Network

| Port | Interface | Description |
|------|-----------|-------------|
| 1    | `enp3s0f0` | HP NC382i Dual-Port Gigabit (port 1) |
| 2    | `enp3s0f1` | HP NC382i Dual-Port Gigabit (port 2) |
| 3    | `enp4s0f0` | HP NC382i Dual-Port Gigabit (port 3) |
| 4    | `enp4s0f1` | HP NC382i Dual-Port Gigabit (port 4) |

Both NC382i mezzanine cards are installed, providing four total
gigabit ports. The `tg3` driver handles these.

### Chipset

| Component | Model |
|-----------|-------|
| Northbridge | Intel 5520 (Tylersburg) I/O Hub |
| Southbridge | Intel 82801JIB (ICH10) |
| USB        | 6× USB 2.0 (UHCI + EHCI) |
| PCI Express | 8× PCIe 2.0 root ports |

---

## Kernel Config Changes vs Stock

Every kernel config change was made to support this specific hardware.
Here is what was enabled and why:

### Graphics / DRM

| Option | Why |
|--------|-----|
| `CONFIG_DRM_RADEON=y` | ES1000 requires the `radeon` DRM driver. The `amdgpu` driver does not support RV100 chips. |
| `CONFIG_DRM_RADEON_USERPTR=y` | Allows user-space to register memory for DMA. Required by the custom `xf86-video-es1000` Xorg driver. |
| `CONFIG_AGP_INTEL=y` | ES1000 sits behind the Intel 5520 northbridge AGP aperture. |
| `CONFIG_FB_RADEON=y` | Fallback framebuffer console for the ES1000 when KMS is not available (early boot, recovery). |

### HP ProLiant Management

| Option | Why |
|--------|-----|
| `CONFIG_HP_ILO=y` | HP Integrated Lights-Out — server management processor. Required for remote console, power control, and sensor monitoring. |
| `CONFIG_HP_WDT=y` | HP watchdog timer — iLO can reset the system if the kernel hangs. |
| `CONFIG_HP_SDC=y` | HP System Display Controller — front panel LCD and status LEDs. |

### Storage Controllers

| Option | Why |
|--------|-----|
| `CONFIG_SCSI_HPSA=y` | HP Smart Array SCSI driver — the P410i controller that manages the 1.6 TB boot volume. This is the most critical storage option. |
| `CONFIG_SATA_AHCI=y` | AHCI SATA — used by the ICH10 southbridge for the optical drive and diagnostic ports. |
| `CONFIG_ATA_PIIX=y` | Intel PIIX/ICH PATA — legacy IDE compatibility mode on ICH10. |

### Network

| Option | Why |
|--------|-----|
| `CONFIG_TIGON3=y` | Broadcom Tigon3 — the kernel driver for the HP NC382i gigabit NICs. Supports all four ports. |

### System Management

| Option | Why |
|--------|-----|
| `CONFIG_I2C_PIIX4=y` | I2C controller in the ICH10 southbridge — reads DIMM temperature sensors, fan tachometers, and voltage monitors on the ProLiant system board. |
| `CONFIG_SENSORS_CORETEMP=y` | Digital thermal sensor inside the Xeon E5649 cores. Without this, `sensors` cannot report CPU temperature. |
| `CONFIG_HWMON=y` | Hardware monitoring subsystem. Required by `sensors`, `lm-sensors`, and any monitoring daemon. |
| `CONFIG_DM_SNAPSHOT=y` | LVM snapshot support. The root filesystem is on an LVM volume (`/dev/ArchinstallVg/root`). |

### Preemption Model

The stock `linux-zen` kernel uses full preemption (`CONFIG_PREEMPT=y`) which
is tuned for interactive desktop low-latency. This server runs a GUI and
needs responsiveness, so this kernel uses **voluntary preemption**
(`CONFIG_PREEMPT_VOLUNTARY`) — a middle ground that keeps the system
responsive under load without the scheduler overhead of full preemption.

| Option | Value |
|--------|-------|
| `CONFIG_PREEMPT_VOLUNTARY=y` | Preempt only in explicit cond_resched() calls. Balanced for a server that also runs a desktop. |
| `CONFIG_HZ_1000=y` | 1000 Hz timer. Needed for smooth mouse cursor on the ES1000. Lower values cause visible stutter. |
| `CONFIG_NO_HZ_FULL=y` | Full adaptive tick — reduces overhead on lightly loaded cores. |

### Debug

| Option | Value |
|--------|-------|
| `CONFIG_DEBUG_INFO=n` | Disabled — saves ~2 GB of build artifacts and dramatically speeds up compilation. |
| `CONFIG_DEBUG_KERNEL=n` | Disabled — no kernel debugging features. Production build. |

---

## How to Build

### Prerequisites

```bash
sudo pacman -S --needed base-devel bc flex bison cpio elfutils openssl kmod mkinitcpio
```

### Clone and Build

```bash
git clone https://github.com/spivanatalie64/SLK.git
cd SLK
./build.sh
```

The script will:
1. Download the kernel source from kernel.org
2. Load the hardware-tuned `.config`
3. Compile with all available cores
4. Install modules and kernel image
5. Generate initramfs
6. Update your bootloader

### Interactive Config TUI

Stock kernel configuration interfaces (`menuconfig`, `nconfig`, etc.)
are cryptic and hard to navigate. Instead, SLK uses a custom TUI
that presents options in plain language.

```bash
# The TUI auto-clones when you clone SLK:
./slk-tui/bin/slk-tui.sh

# Or clone it manually:
git clone https://github.com/spivanatalie64/SLK-TUI.git
./SLK-TUI/bin/slk-tui.sh
```

The TUI provides:
- Plain-language descriptions of every option
- Search by hardware component name
- Visual comparison between current and stock settings
- One-key toggles for driver families

## Repository Structure

```
SLK/
├── build.sh            # Main build script
├── config-7.1.3        # Hardware-tuned kernel .config
├── README.md           # This file
└── slk-tui/            # Submodule → SLK-TUI repo
    └── bin/slk-tui.sh
```

## TUI Repository

The SLK kernel configurator TUI lives in its own repository:

- GitHub: https://github.com/spivanatalie64/SLK-TUI

It is embedded as a git submodule in every SLK kernel tree.
When you clone SLK with `--recursive`, the TUI comes with it.

## License

MIT — do whatever you want with it.
