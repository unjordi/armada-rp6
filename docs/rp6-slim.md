# The RP6 slim pass: what this fork removes from the image, and why

This fork (`unjordi/armada-rp6`) builds Armada for one device, the Retroid Pocket 6 (SM8550). On top of
upstream's own cleanup, `build_files/70-cleanup.sh` runs a **slim pass** that removes only what nothing on the
RP6 can use, plus desktop apps and documentation the owner chose not to ship, and fails the build if a removal
reaches something the RP6 loads or leaves a package without a dependency.

**Rule for removals:** an item is removed when a search for its consumers in the image (drivers, device tree,
binaries, units, scripts, loader manifests) finds none that can run on the RP6, or when the owner decided to drop
it knowing its scenario (marked "Decided" below). Anything else stays; a directory or package not listed below is
kept.

## What it removes

Measured on `ghcr.io/unjordi/armada-rp6:develop` `20261201.e0210a0` (2026-12-01).

| Removed | Size | Why nothing on the RP6 uses it |
|---|---:|---|
| `qcom/<SoC>` firmware for other Qualcomm SoCs (`sm8750`, `sm8650`, `x1e80100`, `sm7750`, `sc8280xp`, `kaanapali`, … 32 directories, listed in `rp6-slim-firmware.sh`) | 311 MB | Their drivers bind only those SoCs' device trees; the RP6 is SM8550. GPU zap files under them belong to other Adreno chip ids (`a6xx_catalog.c`); the RP6's device tree names its own `qcom/sm8550/a740_zap.mbn`. |
| Firmware families no RP6 driver can load (`dpaa2`, `cxgb4`, `bnx2x`, `ti`, `sdca`, `arm`, … 65 directories) and root symlinks into them | 21 MB | Their driver is not in this kernel, or it only binds hardware the RP6 does not have and cannot take over USB or the SD slot. |
| Vulkan drivers for other GPUs (radeon, panfrost, nouveau, asahi, powervr, broadcom, dzn) and their loader manifests | 93 MB | They only drive their own GPUs; the RP6's Adreno uses turnip. |
| Heroic Games Launcher | 386 MB | Decided: Steam is the store on this device. |
| Firefox | 307 MB | Decided. It was the default `http`/`https` handler (`mimeapps.list` names `org.mozilla.firefox.desktop`) and a menu favourite; the Flathub Firefox exports the same id and takes both back if installed. |
| Bazaar (Flatpak store), its KRunner plugin, WebKitGTK 6.0 and JavaScriptCoreGTK 6.0 | 130 MB | Decided. Nothing else in the image requires WebKitGTK 6.0 or its JavaScriptCore (`rpm -e --test`). |
| Man pages (`/usr/share/man`) | 25 MB | Decided: `man` in a terminal finds nothing. |
| Documentation (`/usr/share/doc`, except `libreswan`) | 121 MB | Decided: KDE Help has no local manuals. `/usr/share/doc/libreswan` stays (owner's choice); `rp6-slim-docs.sh` fails if a file a program reads from `/usr/share/doc` at run time was there and is gone. |

## What it keeps on purpose

- `qcom/sm8550`, `qcom/vpu*` (video decoder; without it WirePlumber hangs and there is no audio), `qcom/eliza`
  (`qcom/sm8550` topology files link into it), `qca` (WCN7850 Bluetooth), `ath*`, `rsi` (USB/SDIO Wi-Fi dongles),
  `microchip` (a built-in PHY driver names it).
- turnip and lavapipe (CPU Vulkan fallback); virtio (VMs) and gfxstream.
- `/usr/share/licenses`, `/usr/share/doc/libreswan`, locales, CJK fonts and input methods, `cpp` (`xrdb` calls
  it), printing (cups), and every package not listed above.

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
3. **Packages.** `rp6-slim-packages.sh` refuses to remove a package that something left in the image needs
   (`rpm -e --test`), fails if dnf took any other package along, and fails if `rpm -Va --nofiles` reports an
   unsatisfied dependency afterwards.
4. **Documentation.** `rp6-slim-docs.sh` fails if a file a program in the image reads from `/usr/share/doc` at
   run time (libreswan's `letsencrypt` configuration; this image does not ship it) was present and is gone.

Tests: `tests/rp6-slim-firmware-test.sh` and `tests/rp6-slim-vulkan-test.sh` run their passes on fixture roots;
`tests/rp6-slim-image-test.sh` runs the package and documentation passes inside the real image
(`ARMADA_SLIM_TEST_IMAGE`, podman; SKIP without them). All of them in both directions: a complete image passes,
a missing RP6 firmware or ICD, a package left without a dependency or a run-time-read documentation file removed fails
the build.
