#!/bin/bash
# Removes the Vulkan drivers for GPUs the Retroid Pocket 6 cannot have, with their loader manifests, and fails
# if turnip (freedreno, the Adreno a740) or lavapipe (lvp, the CPU fallback) is gone or any manifest points at
# a missing library. virtio (VMs) and gfxstream stay: not audited as inert (docs/rp6-slim.md).
#
# ARMADA_SLIM_ROOT: root to operate on (default /). Tests point it at a fixture.
set -euo pipefail

root=${ARMADA_SLIM_ROOT:-/}
root=${root%/}

for icd in radeon panfrost nouveau asahi powervr_mesa broadcom dzn; do
    rm -f "$root/usr/lib64/libvulkan_${icd}.so" "$root"/usr/share/vulkan/icd.d/"${icd}"_icd.*.json
done

for icd in freedreno lvp; do
    [ -e "$root/usr/lib64/libvulkan_${icd}.so" ] && compgen -G "$root/usr/share/vulkan/icd.d/${icd}_icd.*.json" >/dev/null \
        || { echo "[rp6-slim] ERROR: Vulkan ICD ${icd} is missing" >&2; exit 1; }
done
for json in "$root"/usr/share/vulkan/icd.d/*.json; do
    lib=$(sed -n 's/.*"library_path": *"\([^"]*\)".*/\1/p' "$json")
    [[ -z "$lib" || "$lib" == /* ]] || lib=/usr/lib64/$lib
    [ -z "$lib" ] || [ -e "$root$lib" ] || { echo "[rp6-slim] ERROR: $json points at missing $lib" >&2; exit 1; }
done
