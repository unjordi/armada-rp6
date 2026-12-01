# The RP6 slim pass: what this fork removes from the image, and why

This fork (`unjordi/armada-rp6`) builds Armada for one device, the Retroid Pocket 6 (SM8550). On top of
upstream's own cleanup, `build_files/70-cleanup.sh` runs a **slim pass** that removes only what nothing on the
RP6 can use, and fails the build if a removal reaches something the RP6 loads.

**Rule for removals:** an item is removed only when a search for its consumers in the image (drivers,
device tree, binaries, units, scripts, loader manifests) finds none that can run on the RP6. An item with a
consumer in some scenario (a USB dongle, a VM, a user opening an app) or one that was not audited stays until
it is decided on its own. A directory or package not listed below is kept.

## What it removes

Measured on `ghcr.io/unjordi/armada-rp6:develop` `20261201.e0210a0` (2026-12-01).

| Removed | Size | Why nothing on the RP6 uses it |
|---|---:|---|
| `qcom/<SoC>` firmware for other Qualcomm SoCs (`sm8750`, `sm8650`, `x1e80100`, `sm7750`, `sc8280xp`, `kaanapali`, … 32 directories, listed in `rp6-slim-firmware.sh`) | 311 MB | Their drivers bind only those SoCs' device trees; the RP6 is SM8550. GPU zap files under them belong to other Adreno chip ids (`a6xx_catalog.c`); the RP6's device tree names its own `qcom/sm8550/a740_zap.mbn`. |
| Firmware families no RP6 driver can load (`dpaa2`, `cxgb4`, `bnx2x`, `ti`, `sdca`, `arm`, … 65 directories) and root symlinks into them | 21 MB | Their driver is not in this kernel, or it only binds hardware the RP6 does not have and cannot take over USB or the SD slot. |
| Vulkan drivers for other GPUs (radeon, panfrost, nouveau, asahi, powervr, broadcom, dzn) and their loader manifests | 93 MB | They only drive their own GPUs; the RP6's Adreno uses turnip. |

## What it keeps on purpose

- `qcom/sm8550`, `qcom/vpu*` (video decoder; without it WirePlumber hangs and there is no audio), `qcom/eliza`
  (`qcom/sm8550` topology files link into it), `qca` (WCN7850 Bluetooth), `ath*`, `rsi` (USB/SDIO Wi-Fi dongles),
  `microchip` (a built-in PHY driver names it).
- turnip and lavapipe (CPU Vulkan fallback); virtio (VMs) and gfxstream.
- Documentation, man pages, locales, CJK fonts and input methods, and every package.

## Guards (the build fails instead of shipping a broken image)

1. **Firmware.** `rp6-firmware-requerido.py` derives the firmware the RP6 can load from the RP6 itself: the
   enabled `compatible` strings and `firmware-name` properties of its device tree; the modules that bind them
   (`modules.alias` plus `modules.dep`) and the drivers built into the kernel that bind them
   (`modules.builtin.modinfo`, e.g. `msm` for the Adreno a740); and the firmware those drivers ask for
   (`modinfo`, firmware-like strings in the modules, and in the kernel image for built-in drivers). Files of
   other SoCs are excluded. `70-cleanup.sh` computes that list before its first removal and
   `rp6-slim-firmware.sh` fails after its last one, naming each missing file.
   `./rp6-firmware-requerido.py --explain` shows which driver asks for each file.
2. **Vulkan.** `rp6-slim-vulkan.sh` fails if turnip or lavapipe is missing, or if a manifest in
   `/usr/share/vulkan/icd.d` points at a library that does not exist.

Tests: `tests/rp6-slim-firmware-test.sh` and `tests/rp6-slim-vulkan-test.sh` run both passes on fixture roots,
in both directions (a complete image passes; a missing RP6 firmware or ICD fails the build).
