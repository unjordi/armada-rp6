#!/bin/bash
# Removes firmware the Retroid Pocket 6 cannot load, then fails if any firmware its hardware can load is gone.
#
# Only directories whose every file has no consumer on the RP6 are listed (audit:
# docs/rp6-slim.md). A directory not listed here is kept: a new vendor family stays until it is audited.
# The required list comes from rp6-firmware-requerido.py and must be computed BEFORE any pruning.
#
# ARMADA_SLIM_ROOT: root to operate on (default /). Tests point it at a fixture.
# ARMADA_SLIM_REQUIRED: required list computed earlier (70-cleanup.sh computes it before its first removal,
#   so the guard also catches firmware removed by the rest of 70-cleanup.sh); unset = compute it here.
set -euo pipefail

root=${ARMADA_SLIM_ROOT:-/}
fw="${root%/}/usr/lib/firmware"
here=$(dirname "$(readlink -f "$0")")

# qcom/<dir>: firmware for other Qualcomm SoCs (and older venus video cores). Their drivers only bind those
# SoCs' device trees; the RP6 is SM8550. qcom/eliza stays: qcom/sm8550 topology files link into it.
QCOM_OTHER_SOCS=(
    apq8016 apq8096 glymur hawi kaanapali maili nord qcm2290 qcm6490 qcs615 qcs6490 qcs8300 qcs9100
    qrb4210 sa8775p sc8280xp sdm845 shikra sm7750 sm8150 sm8250 sm8350 sm8450 sm8650 sm8750
    venus-1.8 venus-4.2 venus-5.2 venus-5.4 venus-6.0 x1e80100 x1p42100
)

# Vendor families: no driver in this kernel can load them on the RP6 (driver absent, or it only binds
# hardware the RP6 does not have and cannot take over USB/SD).
FW_FAMILIES=(
    3com HP LENOVO Lontium adaptec advansys aeonsemi aic airoha amlogic amphion ar3k arm ath9k_htc atmel
    atusb awinic bnx2 bnx2x cadence cavium cis cnm cpia2 cxgb3 cxgb4 dabusb dell dpaa2 dsp56k e100
    edgeport emi26 ene-ub6250 go7007 hid imx inside-secure isci ixp4xx kaweth keyspan keyspan_pda matrox
    meson morsemicro moxa mwl8k mwlwifi ositech powervr qlogic r128 realtek rockchip sdca slicoss sxg
    tehuti ti ti-keystone tigon ueagle-atm vxge wfx
)

required=$(mktemp)
trap 'rm -f "$required"' EXIT
if [ -n "${ARMADA_SLIM_REQUIRED:-}" ]; then
    cp -- "$ARMADA_SLIM_REQUIRED" "$required"
else
    "$here/rp6-firmware-requerido.py" --root "$root" > "$required"
fi
[ -s "$required" ] || { echo "[rp6-slim] ERROR: rp6-firmware-requerido.py listed nothing; the firmware guard would check nothing" >&2; exit 1; }

removed=()
for d in "${QCOM_OTHER_SOCS[@]}"; do removed+=("$fw/qcom/$d"); done
for d in "${FW_FAMILIES[@]}"; do removed+=("$fw/$d"); done
for d in "${removed[@]}"; do
    rm -rf -- "$d"
done

# Symlinks left pointing into a removed directory (e.g. qcom/a530_zap.mdt -> apq8096/) go with it.
while IFS= read -r -d '' link; do
    target=$(readlink -m -- "$link")
    for d in "${removed[@]}"; do
        if [[ "$target" == "$(readlink -m -- "$d")"/* ]]; then
            rm -f -- "$link"
            break
        fi
    done
done < <(find "$fw" -xtype l -print0)

missing=0
while read -r f; do
    [ -e "$fw/$f" ] || [ -e "$fw/$f.xz" ] || [ -e "$fw/$f.zst" ] \
        || { echo "[rp6-slim] ERROR: the slim pass removed firmware the RP6 needs: $f" >&2; missing=1; }
done < "$required"
[ "$missing" = 0 ] || { echo "[rp6-slim] see: ./rp6-firmware-requerido.py --explain (which driver asks for each file)" >&2; exit 1; }
