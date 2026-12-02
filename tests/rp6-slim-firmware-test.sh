#!/bin/bash
# The RP6 slim pass (build_files/rp6-slim-firmware.sh) on a fixture root:
#   A. complete image: removes the listed firmware, keeps what the RP6 loads and anything unlisted, exits 0;
#   B. an RP6 device-tree firmware under a removed directory: the build fails naming the file;
#   C. a firmware asked for only by a driver built into the kernel is kept by the guard;
#   E. a firmware declared only by a built-in driver that binds no RP6 node is not required.
# The fixture is a minimal RP6: device tree (compatible + firmware-name), modules.alias/dep, one module whose
# bytes carry a runtime-built firmware name, modules.builtin.modinfo and a kernel image with strings.
set -uo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
slim="$repo/build_files/rp6-slim-firmware.sh"
fail=0
check() { # name, condition result (0 = pass)
    if [ "$2" = 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi
}

# make_root <dir> <extra firmware-name> : builds the fixture.
make_root() {
    local r=$1 extra=$2 kv=7.2.6-test
    local m="$r/usr/lib/modules/$kv" fw="$r/usr/lib/firmware"
    mkdir -p "$m/dtb/qcom" "$m/kernel/drivers/bluetooth" "$fw"
    python3 - "$m/dtb/qcom/qcs8550-retroidpocket-rp6.dtb" "$extra" <<'PY'
import struct, sys
out, extra = sys.argv[1], sys.argv[2]
strings = bytearray(); off = {}
def soff(n):
    if n not in off: off[n] = len(strings); strings.extend(n.encode() + b"\0")
    return off[n]
st = bytearray()
def u32(v): st.extend(struct.pack(">I", v))
def begin(name):
    u32(1); b = name.encode() + b"\0"; st.extend(b + b"\0" * ((4 - len(b) % 4) % 4))
def prop(name, val):
    u32(3); u32(len(val)); u32(soff(name)); st.extend(val + b"\0" * ((4 - len(val) % 4) % 4))
def sl(*xs): return b"".join(x.encode() + b"\0" for x in xs)
begin(""); prop("compatible", sl("retroidpocket,rp6", "qcom,sm8550"))
begin("remoteproc"); prop("compatible", sl("qcom,sm8550-adsp-pas"))
fws = ["qcom/sm8550/retroidpocket/rp6/adsp.mbn"] + ([extra] if extra else [])
prop("firmware-name", sl(*fws)); u32(2)
begin("bluetooth"); prop("compatible", sl("qcom,wcn7850-bt")); u32(2)
begin("gpu"); prop("compatible", sl("qcom,adreno-43050a01")); u32(2)
u32(2); u32(9)
hdr = 40; rsv = 16
off_struct = hdr + rsv; off_strings = off_struct + len(st); total = off_strings + len(strings)
blob = struct.pack(">IIIIIIIIII", 0xD00DFEED, total, off_struct, off_strings, hdr, 17, 16, 0, len(strings), len(st))
open(out, "wb").write(blob + b"\0" * rsv + bytes(st) + bytes(strings))
PY
    printf 'alias of:N*T*Cqcom,sm8550-adsp-pasC* qcom_q6v5_pas\nalias of:N*T*Cqcom,wcn7850-btC* hci_uart\n' > "$m/modules.alias"
    : > "$m/kernel/drivers/bluetooth/qcom_q6v5_pas.ko"
    printf 'xx\0qca/hmtbtfw%%02x.tlv\0yy' > "$m/kernel/drivers/bluetooth/hci_uart.ko"
    printf 'kernel/drivers/bluetooth/qcom_q6v5_pas.ko:\nkernel/drivers/bluetooth/hci_uart.ko:\n' > "$m/modules.dep"
    printf 'msm.alias=of:N*T*Cqcom,adreno-43050a01*\0msm.license=GPL\0' > "$m/modules.builtin.modinfo"
    printf 'BOOT\0a740_sqe.fw\0gmu_gen70200.bin\0END' > "$m/vmlinuz"
    mkdir -p "$fw/qcom/sm8550/retroidpocket/rp6" "$fw/qca" "$fw/qcom/sm8750" "$fw/qcom/apq8096" "$fw/qcom/eliza" "$fw/newvendor"
    echo x > "$fw/qcom/sm8550/retroidpocket/rp6/adsp.mbn"
    echo x > "$fw/qca/hmtbtfw20.tlv.xz"
    echo x > "$fw/qcom/a740_sqe.fw.xz"
    echo x > "$fw/qcom/gmu_gen70200.bin.xz"
    echo x > "$fw/qcom/sm8750/adsp.mbn"
    echo x > "$fw/qcom/apq8096/a530_zap.mbn"
    ln -s apq8096/a530_zap.mbn "$fw/qcom/a530_zap.mdt"
    echo x > "$fw/qcom/eliza/eliza-cqs-evk-tplg.bin"
    ln -s ../eliza/eliza-cqs-evk-tplg.bin "$fw/qcom/sm8550/SM8550-HDK-tplg.bin"
    echo x > "$fw/newvendor/unknown.bin"
    mkdir -p "$fw/dpaa2" "$fw/ti/audio" "$fw/rsi"
    echo x > "$fw/dpaa2/mc.itb"
    echo x > "$fw/ti/audio/tas.bin"
    ln -s ti/audio/tas.bin "$fw/TAS2XXX0C94.bin"
    echo x > "$fw/rsi/rs9113_wlan_qspi.rps"
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# A. complete image
make_root "$work/a" ""
fw="$work/a/usr/lib/firmware"
ARMADA_SLIM_ROOT="$work/a" bash "$slim" >"$work/a.out" 2>&1; rc=$?
check "A complete image: slim pass succeeds" "$([ "$rc" = 0 ] && echo 0 || echo 1)"
[ "$rc" = 0 ] || sed 's/^/     /' "$work/a.out"
check "A other-SoC firmware removed (qcom/sm8750)" "$([ ! -e "$fw/qcom/sm8750" ] && echo 0 || echo 1)"
check "A symlink into a removed directory removed (qcom/a530_zap.mdt)" "$([ ! -L "$fw/qcom/a530_zap.mdt" ] && echo 0 || echo 1)"
for f in qcom/sm8550/retroidpocket/rp6/adsp.mbn qca/hmtbtfw20.tlv.xz qcom/a740_sqe.fw.xz qcom/gmu_gen70200.bin.xz; do
    check "A RP6 firmware kept: $f" "$([ -e "$fw/$f" ] && echo 0 || echo 1)"
done
check "A RP6 topology link into qcom/eliza still resolves" "$([ -e "$fw/qcom/sm8550/SM8550-HDK-tplg.bin" ] && echo 0 || echo 1)"
check "A unaudited family kept (newvendor)" "$([ -e "$fw/newvendor/unknown.bin" ] && echo 0 || echo 1)"
check "A vendor family with no RP6 consumer removed (dpaa2)" "$([ ! -e "$fw/dpaa2" ] && echo 0 || echo 1)"
check "A root symlink into a removed family removed (TAS2XXX0C94.bin -> ti/)" "$([ ! -L "$fw/TAS2XXX0C94.bin" ] && echo 0 || echo 1)"
check "A USB/SDIO dongle family kept (rsi)" "$([ -e "$fw/rsi/rs9113_wlan_qspi.rps" ] && echo 0 || echo 1)"

# B. the RP6 device tree asks for a file under a directory the pass removes
make_root "$work/b" "qcom/sm8750/adsp.mbn"
ARMADA_SLIM_ROOT="$work/b" bash "$slim" >"$work/b.out" 2>&1; rc=$?
check "B missing RP6 firmware: slim pass fails" "$([ "$rc" != 0 ] && echo 0 || echo 1)"
check "B the error names the file" "$(grep -q 'removed firmware the RP6 needs: qcom/sm8750/adsp.mbn' "$work/b.out" && echo 0 || echo 1)"

# C. built-in driver firmware is part of the required list; an unreferenced file is not
make_root "$work/c" ""
list=$(python3 "$repo/build_files/rp6-firmware-requerido.py" --root "$work/c" 2>&1)
check "C built-in GPU firmware required (qcom/a740_sqe.fw)" "$(grep -qx 'qcom/a740_sqe.fw' <<<"$list" && echo 0 || echo 1)"
check "C unreferenced file not required (newvendor/unknown.bin)" "$(grep -q 'newvendor' <<<"$list" && echo 1 || echo 0)"

# D. the list computed before 70-cleanup.sh's first removal also catches a removal made earlier in the script
make_root "$work/d" ""
python3 "$repo/build_files/rp6-firmware-requerido.py" --root "$work/d" > "$work/d.req"
rm -f "$work/d/usr/lib/firmware/qca/hmtbtfw20.tlv.xz"
ARMADA_SLIM_ROOT="$work/d" ARMADA_SLIM_REQUIRED="$work/d.req" bash "$slim" >"$work/d.out" 2>&1; rc=$?
check "D firmware removed before the slim pass: build fails naming it" \
    "$([ "$rc" != 0 ] && grep -q 'needs: qca/hmtbtfw20.tlv' "$work/d.out" && echo 0 || echo 1)"

# E. a kernel-image string declared only by a built-in driver that binds no RP6 node (xhci_tegra) is not
#    required, so removing it earlier (as 70-cleanup.sh does with nvidia-gpu-firmware) does not fail the
#    build; a name an RP6 built-in also declares stays required.
make_root "$work/e" ""
m="$work/e/usr/lib/modules/7.2.6-test"; efw="$work/e/usr/lib/firmware"
printf 'xhci_tegra.alias=of:N*T*Cnvidia,tegra124-xusbC*\0xhci_tegra.firmware=nvidia/tegra124/xusb.bin\0xhci_tegra.firmware=qcom/gmu_gen70200.bin\0msm.firmware=qcom/gmu_gen70200.bin\0' \
    >> "$m/modules.builtin.modinfo"
printf '\0nvidia/tegra124/xusb.bin\0' >> "$m/vmlinuz"
mkdir -p "$efw/nvidia/tegra124"; echo x > "$efw/nvidia/tegra124/xusb.bin.xz"
python3 "$repo/build_files/rp6-firmware-requerido.py" --root "$work/e" > "$work/e.req" 2>&1
check "E foreign built-in firmware not required (nvidia/tegra124/xusb.bin)" \
    "$(grep -q 'nvidia/tegra124' "$work/e.req" && echo 1 || echo 0)"
check "E firmware an RP6 built-in also declares stays required (qcom/gmu_gen70200.bin)" \
    "$(grep -qx 'qcom/gmu_gen70200.bin' "$work/e.req" && echo 0 || echo 1)"
rm -rf "$efw/nvidia"
ARMADA_SLIM_ROOT="$work/e" ARMADA_SLIM_REQUIRED="$work/e.req" bash "$slim" >"$work/e.out" 2>&1; rc=$?
check "E foreign built-in firmware removed earlier: slim pass succeeds" "$([ "$rc" = 0 ] && echo 0 || echo 1)"
[ "$rc" = 0 ] || sed 's/^/     /' "$work/e.out"

exit "$fail"
