#!/bin/bash
# build_files/rp6-slim-vulkan.sh on a fixture root with the ICD layout of the image (absolute library_path):
#   A. removes the drivers for GPUs the RP6 cannot have and their manifests; keeps turnip, lavapipe, virtio;
#   B. fails when turnip or lavapipe is missing; C. fails when a kept manifest points at a missing library.
set -uo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
slim="$repo/build_files/rp6-slim-vulkan.sh"
fail=0
check() { if [ "$2" = 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

make_root() { # dir, drivers...
    local r=$1; shift
    mkdir -p "$r/usr/lib64" "$r/usr/share/vulkan/icd.d"
    for d in "$@"; do
        echo x > "$r/usr/lib64/libvulkan_$d.so"
        printf '{"file_format_version":"1.0.1","ICD":{"library_path":"/usr/lib64/libvulkan_%s.so","api_version":"1.4"}}\n' "$d" \
            > "$r/usr/share/vulkan/icd.d/${d}_icd.aarch64.json"
    done
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

make_root "$work/a" freedreno lvp virtio radeon nouveau panfrost asahi powervr_mesa broadcom dzn
ARMADA_SLIM_ROOT="$work/a" bash "$slim" >"$work/a.out" 2>&1; rc=$?
check "A image ICD set: pass succeeds" "$([ "$rc" = 0 ] && echo 0 || echo 1)"
for d in radeon nouveau panfrost asahi powervr_mesa broadcom dzn; do
    check "A $d driver and manifest removed" \
        "$([ ! -e "$work/a/usr/lib64/libvulkan_$d.so" ] && [ ! -e "$work/a/usr/share/vulkan/icd.d/${d}_icd.aarch64.json" ] && echo 0 || echo 1)"
done
for d in freedreno lvp virtio; do
    check "A $d driver and manifest kept" \
        "$([ -e "$work/a/usr/lib64/libvulkan_$d.so" ] && [ -e "$work/a/usr/share/vulkan/icd.d/${d}_icd.aarch64.json" ] && echo 0 || echo 1)"
done

make_root "$work/b" freedreno radeon
ARMADA_SLIM_ROOT="$work/b" bash "$slim" >"$work/b.out" 2>&1; rc=$?
check "B lavapipe missing: pass fails naming it" "$([ "$rc" != 0 ] && grep -q 'ICD lvp is missing' "$work/b.out" && echo 0 || echo 1)"

make_root "$work/c" freedreno lvp virtio
rm -f "$work/c/usr/lib64/libvulkan_virtio.so"
ARMADA_SLIM_ROOT="$work/c" bash "$slim" >"$work/c.out" 2>&1; rc=$?
check "C manifest pointing at a missing library: pass fails" "$([ "$rc" != 0 ] && grep -q 'virtio_icd.aarch64.json points at missing' "$work/c.out" && echo 0 || echo 1)"

exit "$fail"
