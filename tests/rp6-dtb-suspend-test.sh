#!/usr/bin/env bash
# Compiles the RP6 DTB the way the kernel build does (kernel tree + this
# checkout's dts/ files and dts/*.patch) and checks the suspend-related nodes
# in the resulting blob. Needs a kernel tree with patches/series applied:
# ARMADA_KERNEL_TREE, or the build-kernel.sh work dir. Without one, SKIP.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
KDIR="$ROOT/packages/kernel"
version=$(. "$KDIR/BASE.env"; echo "$VERSION")
tree=${ARMADA_KERNEL_TREE:-/var/tmp/armada-kernel-build/linux-$version}

if [[ ! -d "$tree/include/dt-bindings" || ! -d "$tree/arch/arm64/boot/dts/qcom" ]]; then
    echo "SKIP: rp6-dtb-suspend-test (no prepared kernel tree at $tree)"
    exit 0
fi
for tool in cpp dtc fdtget python3; do
    command -v "$tool" >/dev/null || { echo "SKIP: rp6-dtb-suspend-test ($tool missing)"; exit 0; }
done

work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
qcom="$work/arch/arm64/boot/dts/qcom"
mkdir -p "$qcom"
# Kernel-side dtsi from the tree, then this checkout's DTS layer on top.
cp "$tree"/arch/arm64/boot/dts/qcom/*.dtsi "$tree"/arch/arm64/boot/dts/qcom/*.h "$qcom"/ 2>/dev/null || true
cp "$tree"/arch/arm64/boot/dts/qcom/*.dts "$qcom"/
cp "$KDIR"/dts/*.dts "$KDIR"/dts/*.dtsi "$qcom"/
for p in "$KDIR"/dts/*.patch; do
    patch -p1 -d "$work" -F0 --no-backup-if-mismatch -s <"$p"
done

dtb() { # <name> -> path of the compiled blob
    local name=$1
    cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
        -I "$qcom" -I "$tree/arch/arm64/boot/dts" -I "$tree/include" \
        -I "$tree/scripts/dtc/include-prefixes" \
        "$qcom/$name.dts" -o "$work/$name.pre"
    dtc -q -@ -I dts -O dtb -o "$work/$name.dtb" "$work/$name.pre"
    printf '%s' "$work/$name.dtb"
}

rp6=$(dtb qcs8550-retroidpocket-rp6)
odin2=$(dtb qcs8550-ayn-odin2)

python3 - "$rp6" "$odin2" <<'PY'
import subprocess, sys

rp6, odin2 = sys.argv[1:3]
fail = 0

def fdt(opts, blob, *where):
    return subprocess.run(["fdtget", *opts, blob, *where], capture_output=True, text=True)

def node(blob, label):
    r = fdt(["-t", "s"], blob, "/__symbols__", label)
    if r.returncode:
        sys.exit(f"FAIL: label {label} not in {blob} (scenario not built)")
    return r.stdout.strip()

def subnodes(blob, path):
    return fdt(["-l"], blob, path).stdout.split()

def check(desc, ok):
    global fail
    print(("ok   - " if ok else "FAIL - ") + desc)
    fail |= not ok

# Fan rail: in suspend-to-RAM the regulator core cuts a rail whose
# regulator-state-mem says off; the RP6 must keep it, the rest of the fleet not.
check("RP6 vdd_fan_5v0 has no regulator-state-mem (rail stays on in deep)",
      "regulator-state-mem" not in subnodes(rp6, node(rp6, "vdd_fan_5v0")))
check("Odin 2 vdd_fan_5v0 keeps regulator-state-mem (fleet unchanged)",
      "regulator-state-mem" in subnodes(odin2, node(odin2, "vdd_fan_5v0")))

# Stick LEDs: without always-on the LED core blanks both HTR3212 controllers
# on suspend entry and the charge indicator goes dark.
for label in ("htr3212l", "htr3212r"):
    path = node(rp6, label)
    check(f"RP6 {label} is always-on",
          fdt(["-t", "x"], rp6, path, "always-on").returncode == 0)

# Stick LED groups: the kernel's multicolor charge trigger fills a group's
# intensities by position as red, green, blue, so the channels each group lists
# must resolve to nodes whose color is RED, GREEN, BLUE (LED_COLOR_ID 1, 2, 3).
phandles = {}
for label in fdt(["-p"], rp6, "/__symbols__").stdout.split():
    path = fdt(["-t", "s"], rp6, "/__symbols__", label).stdout.strip()
    r = fdt(["-t", "u"], rp6, path, "phandle")
    if r.returncode == 0:
        phandles[int(r.stdout)] = path
groups = [name for name in subnodes(rp6, "/") if name.startswith("multi-led")]
if len(groups) != 8:
    sys.exit(f"FAIL: expected 8 RP6 multi-led groups, found {len(groups)}: {groups}")
names = {1: "RED", 2: "GREEN", 3: "BLUE"}
for group in sorted(groups):
    colors = []
    for ph in fdt(["-t", "u"], rp6, f"/{group}", "leds").stdout.split():
        node_path = phandles.get(int(ph))
        color = fdt(["-t", "u"], rp6, node_path, "color").stdout.strip() if node_path else ""
        colors.append(names.get(int(color), color) if color.isdigit() else "?")
    check(f"RP6 {group} channels resolve to RED,GREEN,BLUE (got {','.join(colors)})",
          colors == ["RED", "GREEN", "BLUE"])

sys.exit(1 if fail else 0)
PY
echo "rp6-dtb-suspend-test: OK"
