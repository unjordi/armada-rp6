#!/usr/bin/env bash
# 56-armada-rgb-suspend-charging against a fake sysfs, systemctl and
# armada-rgb. Contract: with the charge indicator opted in, `pre` stops the
# armada-rgb daemon and the brightness watcher, keeps the HTR3212 controllers
# alive, arms the kernel charge trigger and seeds amber (charging), green
# (full) or 0 (battery); `post` keeps that up on a non-user wake and gives the
# LEDs, daemon and watcher back on a power-button wake.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK="$ROOT/system_files/usr/lib/systemd/system-sleep/56-armada-rgb-suspend-charging"
[[ -x "$HOOK" ]] || { echo "FAIL: hook not executable"; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
fail=0
TRIGGER="battery-charging-orange-full-green"

# ---- fake sysfs: 8 multicolor group LED nodes (2 HTR3212 controllers) -------
# Each node carries the same attrs the real htr3212 group LEDs expose: a
# `trigger` list, a `multi_index` order (this device reports "blue green red"),
# a `multi_intensity` triple and brightness/max_brightness.
leds=()
for n in l1 l2 l3 l4 r1 r2 r3 r4; do
    d="$tmp/leds/rgb:$n"; mkdir -p "$d"
    printf 'none\n' >"$d/trigger"
    printf 'blue green red\n' >"$d/multi_index"
    printf '10 20 30\n' >"$d/multi_intensity"
    printf '0\n' >"$d/brightness"
    printf '255\n' >"$d/max_brightness"
    leds+=("$d")
done
LEDS_GLOB="$tmp/leds/rgb:l? $tmp/leds/rgb:r?"

# ---- fake keep_alive knobs, one per bound htr3212 controller ----------------
for addr in 3-0030 2-0030; do
    mkdir -p "$tmp/htr3212/$addr"; printf '0\n' >"$tmp/htr3212/$addr/keep_alive"
done
KA_GLOB="$tmp/htr3212/*/keep_alive"

# ---- fake power_supply/battery under ARMADA_SYSFS_ROOT ----------------------
psy_dir="$tmp/sysfs/class/power_supply/battery"; mkdir -p "$psy_dir"
set_charge() { printf '%s\n' "$1" >"$psy_dir/status"; printf '%s\n' "${2:-50}" >"$psy_dir/capacity"; }

# ---- fake wake source: pm_wakeup_irq (under sysfs root) + a fake interrupts ---
# `post` keeps the charge indicator up across a NON-user wake (self-wake /
# rtc) instead of handing the ring back to the daemon; a real user wake (power
# button = pmic_pwrkey) restores. The wake type is read from pm_wakeup_irq mapped
# through /proc/interrupts (override: ARMADA_PROC_INTERRUPTS).
mkdir -p "$tmp/sysfs/power"
fake_int="$tmp/interrupts"
printf '%s\n' ' 21:  0  0  pmic_pwrkey' '200:  0  0  pm8xxx_rtc_alarm' >"$fake_int"
set_user_wake() { printf '21\n'  >"$tmp/sysfs/power/pm_wakeup_irq"; }  # power button
set_self_wake() { printf '\n'    >"$tmp/sysfs/power/pm_wakeup_irq"; }  # no IRQ = "none"
set_rtc_wake()  { printf '200\n' >"$tmp/sysfs/power/pm_wakeup_irq"; }  # background/rtc

# ---- opt-in config ----------------------------------------------------------
indicator_config="$tmp/indicator.conf"
set_indicator()   { printf 'enabled=%s\n' "$1" >"$indicator_config"; }
clear_indicator() { rm -f "$indicator_config"; }

# ---- fake armada-rgb tool (logs its argv) -----------------------------------
rgb_calls="$tmp/calls.log"; : >"$rgb_calls"
rgb_tool="$tmp/armada-rgb"
# `get` prints $RGB_GET_JSON (the saved lighting); other calls are logged.
cat >"$rgb_tool" <<'EOF'
#!/bin/bash
if [[ "$1" == get ]]; then printf '%s\n' "${RGB_GET_JSON:-}"; exit 0; fi
echo "$@" >>"$RGB_CALLS"
EOF
chmod +x "$rgb_tool"

# ---- fake systemctl on PATH (logs argv; is-active reflects a state file) -----
sc_log="$tmp/systemctl.log"; : >"$sc_log"
sc_active_flag="$tmp/service-active"
mkdir -p "$tmp/bin"
cat >"$tmp/bin/systemctl" <<'EOF'
#!/bin/bash
echo "$*" >>"$SYSTEMCTL_LOG"
case "$1" in
    is-active) [[ -f "$SYSTEMCTL_ACTIVE/$3" ]] && exit 0 || exit 1 ;;
    start) : >"$SYSTEMCTL_ACTIVE/$2" ;;
    stop) rm -f "$SYSTEMCTL_ACTIVE/$2" ;;
esac
exit 0
EOF
chmod +x "$tmp/bin/systemctl"
# Units are active while a file named after them exists under $SYSTEMCTL_ACTIVE;
# start creates it, stop removes it.
mkdir -p "$sc_active_flag"
service_active()   { : >"$sc_active_flag/armada-rgb.service"; }
service_inactive() { rm -f "$sc_active_flag/armada-rgb.service"; }
watch_active()     { : >"$sc_active_flag/armada-rgb-brightness-watch.service"; }
watch_inactive()   { rm -f "$sc_active_flag/armada-rgb-brightness-watch.service"; }
daemon_state() { [[ -f "$sc_active_flag/armada-rgb.service" ]] && echo active || echo inactive; }
watch_state()  { [[ -f "$sc_active_flag/armada-rgb-brightness-watch.service" ]] && echo active || echo inactive; }

# Journal stand-in: logger appends its arguments to $JOURNAL.
journal="$tmp/journal"; : >"$journal"
printf '#!/bin/bash\necho "$*" >>"$JOURNAL"\n' >"$tmp/bin/logger"; chmod +x "$tmp/bin/logger"
mkdir -p "$tmp/sysfs/module/qcom_battmgr/parameters"
printf '97\n' >"$tmp/sysfs/module/qcom_battmgr/parameters/full_threshold_pct"

marker="$tmp/daemon-marker"
wmarker="$tmp/watch-marker"

# ---- helpers ----------------------------------------------------------------
run_hook() { # $1=pre|post  $2=suspend|hibernate  [$3=rgb_tool override]
    PATH="$tmp/bin:$PATH" env \
        ARMADA_SYSFS_ROOT="$tmp/sysfs" \
        ARMADA_RGB_TOOL="${3:-$rgb_tool}" \
        ARMADA_RGB_SERVICE="armada-rgb.service" \
        ARMADA_RGB_DAEMON_MARKER="$marker" \
        ARMADA_RGB_WATCH_MARKER="${WMARKER:-$wmarker}" \
        ARMADA_DEVICE_ENV="${DEVICE_ENV:-$tmp/no-device-env}" \
        ARMADA_LOGGER="$tmp/bin/logger" JOURNAL="$journal" \
        ARMADA_RGB_CHARGE_INDICATOR_CONFIG="$indicator_config" \
        ARMADA_RGB_INDICATOR_LEDS="$LEDS_GLOB" \
        ARMADA_RGB_KEEPALIVE="$KA_GLOB" \
        ARMADA_PROC_INTERRUPTS="$fake_int" \
        ARMADA_DARK_RESUME_PWRKEY0="${ARMADA_DARK_RESUME_PWRKEY0:-$tmp/no-dark-resume-round}" \
        RGB_CALLS="$rgb_calls" \
        SYSTEMCTL_LOG="$sc_log" \
        SYSTEMCTL_ACTIVE="$sc_active_flag" \
        bash "$HOOK" "$1" "$2"
}
triggers()   { for d in "${leds[@]}"; do cat "$d/trigger"; done | sort -u | paste -sd, -; }
keepalives() { cat "$tmp"/htr3212/*/keep_alive | sort -u | paste -sd, -; }
intensities(){ for d in "${leds[@]}"; do cat "$d/multi_intensity"; done | sort -u | paste -sd, -; }
brights()    { for d in "${leds[@]}"; do cat "$d/brightness"; done | sort -u | paste -sd, -; }
reset_nodes() {
    for d in "${leds[@]}"; do
        printf 'none\n' >"$d/trigger"; printf '10 20 30\n' >"$d/multi_intensity"; printf '0\n' >"$d/brightness"
    done
    for f in "$tmp"/htr3212/*/keep_alive; do printf '0\n' >"$f"; done
    : >"$rgb_calls"; : >"$sc_log"; rm -f "$marker" "$wmarker"; watch_inactive
    set_user_wake   # default: a real (power-button) resume -> normal restore
}
check() { # $1=msg $2=got $3=exp
    if [[ "$2" == "$3" ]]; then echo "ok: $1"; else echo "FAIL: $1 — got [$2] exp [$3]"; fail=1; fi
}
grep_ok() { # $1=msg $2=file $3=pattern
    if grep -qE "$3" "$2"; then echo "ok: $1"; else echo "FAIL: $1 — pattern [$3] not in $(paste -sd'|' "$2")"; fail=1; fi
}
grep_absent() { # $1=msg $2=file $3=pattern
    if grep -qE "$3" "$2"; then echo "FAIL: $1 — pattern [$3] unexpectedly present"; fail=1; else echo "ok: $1"; fi
}

# 1) opt-in ON, charging mid-SOC, daemon active -> pre suspend:
#    stops the daemon, arms the trigger + keep_alive on ALL nodes, and SEEDS
#    amber (multi_index "blue green red" -> "0 168 255") at full brightness.
reset_nodes; set_indicator 1; set_charge Charging 60; service_active
run_hook pre suspend
check "pre+on: every LED handed to the kernel trigger" "$(triggers)" "$TRIGGER"
check "pre+on: every controller kept alive through sleep" "$(keepalives)" "1"
check "pre+on: daemon stopped before arming" "$(daemon_state)" inactive
check "pre+on: marker recorded that WE stopped it" "$([[ -e "$marker" ]] && echo yes || echo no)" "yes"
check "pre+on+charging: seeds amber on every LED (0 168 255)" "$(intensities)" "0 168 255"
check "pre+on+charging: seeds full brightness" "$(brights)" "255"
check "pre+on: no armada-rgb call at pre (kernel + seed own the paint)" "$(cat "$rgb_calls")" ""

# 2) opt-in ON, FULL -> seeds green (0 255 0).
reset_nodes; set_indicator 1; set_charge Full 100; service_active
run_hook pre suspend
check "pre+on+full: seeds green on every LED (0 255 0)" "$(intensities)" "0 255 0"
check "pre+on+full: trigger still armed" "$(triggers)" "$TRIGGER"

# 3) opt-in ON, charging AT 100% but status still 'Charging' -> treated as full.
reset_nodes; set_indicator 1; set_charge Charging 100; service_active
run_hook pre suspend
check "pre+on+charging@100: seeds green (topped off)" "$(intensities)" "0 255 0"

# 4) opt-in ON, DISCHARGING -> arms the trigger (plug-in-while-asleep still
#    works) and BLANKS the LEDs: the controllers stay alive, so a lit frame left
#    as-is would glow all night on battery. Start lit, like the real device.
reset_nodes; set_indicator 1; set_charge Discharging 55; service_active
for d in "${leds[@]}"; do printf '38\n' >"$d/brightness"; done
run_hook pre suspend
check "pre+on+discharging: trigger still armed (catches later plug-in)" "$(triggers)" "$TRIGGER"
check "pre+on+discharging: keep_alive on (plug-in can repaint)" "$(keepalives)" "1"
check "pre+on+discharging: LEDs blanked (no glow on battery)" "$(intensities)" "0 0 0"
check "pre+on+discharging: brightness 0" "$(brights)" "0"

# 5) daemon NOT active at pre -> we don't stop it, no marker, no seed-blocking.
reset_nodes; set_indicator 1; set_charge Charging 60; service_inactive
run_hook pre suspend
check "pre+inactive: no marker (nothing to restart later)" "$([[ -e "$marker" ]] && echo yes || echo no)" "no"
check "pre+inactive: still arms + seeds (charge shown regardless)" "$(triggers)" "$TRIGGER"

# 7) opt-in OFF -> pre suspend is a no-op (nothing armed, daemon untouched).
reset_nodes; set_indicator 0; set_charge Charging 60; service_active
run_hook pre suspend
check "pre+off: nothing armed (trigger left alone)" "$(triggers)" "none"
check "pre+off: keep_alive left alone"              "$(keepalives)" "0"
check "pre+off: no seed"                            "$(intensities)" "10 20 30"
check "pre+off: daemon left running" "$(daemon_state)" active

# 7b) opt-in OFF: the brightness watcher keeps running.
reset_nodes; set_indicator 0; set_charge Charging 60; service_active; watch_active
run_hook pre suspend
check "pre+off: watcher left running" "$(watch_state)" active
set_indicator 1

# 8) opt-in config MISSING -> default OFF -> no-op.
reset_nodes; clear_indicator; service_active
run_hook pre suspend
check "pre+missing-config: default off, nothing armed" "$(triggers)" "none"
set_indicator 1

# 9) resume after WE stopped the daemon (marker present, service down as `pre`
#    left it) -> disarms UNCONDITIONALLY and STARTS the daemon back up (not
#    `apply`).
reset_nodes; : >"$marker"; service_inactive
for d in "${leds[@]}"; do printf '%s\n' "$TRIGGER" >"$d/trigger"; done
for f in "$tmp"/htr3212/*/keep_alive; do printf '1\n' >"$f"; done
run_hook post suspend
check "post: trigger disarmed on every LED"      "$(triggers)" "none"
check "post: keep_alive cleared on every ctrl"   "$(keepalives)" "0"
check "post: daemon running again" "$(daemon_state)" active
check "post: marker cleared"                     "$([[ -e "$marker" ]] && echo yes || echo no)" "no"
check "post: did NOT use apply (started service instead)" "$(cat "$rgb_calls")" ""

# 9b) `pre` stopped the daemon but the marker write FAILED (tmpfs
#     full / race), so `post` sees NO marker AND a down service. It must START
#     the daemon anyway (is-active||start, marker-independent) -- otherwise RGB +
#     screen_sync stay dead until reboot.
reset_nodes; rm -f "$marker"; service_inactive
for d in "${leds[@]}"; do printf '%s\n' "$TRIGGER" >"$d/trigger"; done
run_hook post suspend
check "post+no-marker+down: trigger disarmed"    "$(triggers)" "none"
check "post+no-marker+down: daemon running anyway (self-heal)" "$(daemon_state)" active
check "post+no-marker+down: did NOT fall back to apply" "$(cat "$rgb_calls")" ""

# 10) resume with NO marker AND the daemon still running (never ours to stop) ->
#     disarms + nudges a repaint via `armada-rgb apply`, no restart.
reset_nodes; service_active
for d in "${leds[@]}"; do printf '%s\n' "$TRIGGER" >"$d/trigger"; done
run_hook post suspend
check "post+no-marker+up: trigger disarmed"      "$(triggers)" "none"
check "post+no-marker+up: repaints user lighting via apply" "$(cat "$rgb_calls")" "apply"

# 11) post is unconditional even with opt-in OFF (restore lighting either way):
#     daemon still up -> nudge a repaint.
reset_nodes; set_indicator 0; service_active
for d in "${leds[@]}"; do printf '%s\n' "$TRIGGER" >"$d/trigger"; done
run_hook post suspend
check "post+off: still disarmed unconditionally" "$(triggers)" "none"
check "post+off: still repaints via apply"       "$(cat "$rgb_calls")" "apply"
set_indicator 1

# 12) non-suspend sleep type (hibernate) is ignored entirely.
reset_nodes; set_charge Charging 60; service_active
run_hook pre hibernate
check "hibernate pre ignored (nothing armed)" "$(triggers)" "none"
check "hibernate pre: daemon still running" "$(daemon_state)" active
run_hook post hibernate
check "hibernate post ignored (no apply)" "$(cat "$rgb_calls")" ""

# 13) armada-rgb tool missing on resume (no marker) -> still disarms, exits 0.
reset_nodes
for d in "${leds[@]}"; do printf '%s\n' "$TRIGGER" >"$d/trigger"; done
if run_hook post suspend "$tmp/does-not-exist"; then echo "ok: missing tool -> exit 0"; else echo "FAIL: missing tool should not fail"; fail=1; fi
check "post+missing-tool: still disarmed" "$(triggers)" "none"

# 14) never blocks suspend: pre exits 0 even with no LED nodes at all.
reset_nodes; set_charge Charging 60; service_active
if PATH="$tmp/bin:$PATH" env ARMADA_RGB_INDICATOR_LEDS="$tmp/nope/rgb:l?" ARMADA_RGB_KEEPALIVE="$tmp/nope/*/keep_alive" \
     ARMADA_SYSFS_ROOT="$tmp/sysfs" ARMADA_RGB_SERVICE="armada-rgb.service" ARMADA_RGB_DAEMON_MARKER="$marker" \
     ARMADA_RGB_CHARGE_INDICATOR_CONFIG="$indicator_config" ARMADA_RGB_TOOL="$rgb_tool" RGB_CALLS="$rgb_calls" \
     SYSTEMCTL_LOG="$sc_log" SYSTEMCTL_ACTIVE="$sc_active_flag" \
     bash "$HOOK" pre suspend; then echo "ok: no nodes -> pre exit 0"; else echo "FAIL: missing nodes should not block suspend"; fail=1; fi

# 15) partial hardware: a node ABSENT mid-list is skipped gracefully — the hook
#     still exits 0 (never blocks suspend) and the LEDs that ARE present still
#     get armed. (One HTR3212 controller unbound / a node not yet probed.)
reset_nodes; set_indicator 1; set_charge Charging 60; service_active
rm -rf "$tmp/leds/rgb:l2"   # yank one node from the middle of the glob
if run_hook pre suspend; then partial_rc=1; else partial_rc=0; fail=1; fi
check "pre+missing-node: exit 0 (never blocks suspend)" "$partial_rc" "1"
check "pre+missing-node: a present LED still got armed" "$(cat "$tmp/leds/rgb:l1/trigger" 2>/dev/null)" "$TRIGGER"

# ---- the charge indicator survives a non-user wake while charging ----------

# restore the node that test 15 yanked, so the multi-LED helpers see all 8 again
mkdir -p "$tmp/leds/rgb:l2"
printf 'none\n' >"$tmp/leds/rgb:l2/trigger"; printf 'blue green red\n' >"$tmp/leds/rgb:l2/multi_index"
printf '10 20 30\n' >"$tmp/leds/rgb:l2/multi_intensity"; printf '0\n' >"$tmp/leds/rgb:l2/brightness"
printf '255\n' >"$tmp/leds/rgb:l2/max_brightness"

# 16) post + SELF-WAKE (no IRQ) + charging + on -> KEEP: re-arm trigger, keep
#     keep_alive=1, re-seed amber, daemon NOT restarted, no `apply`.
reset_nodes; set_indicator 1; set_charge Charging 60; set_self_wake; : >"$marker"; service_inactive
run_hook post suspend
check "post+self-wake+charging: trigger stays armed (indicator kept)" "$(triggers)" "$TRIGGER"
check "post+self-wake+charging: keep_alive stays 1"                   "$(keepalives)" "1"
check "post+self-wake+charging: re-seeds amber (0 168 255)"           "$(intensities)" "0 168 255"
check "post+self-wake: daemon stays stopped" "$(daemon_state)" inactive
check "post+self-wake: no apply (kernel trigger + seed own the paint)" "$(cat "$rgb_calls")" ""
check "post+self-wake: marker kept (restore still owed on real wake)"  "$([[ -e "$marker" ]] && echo yes || echo no)" "yes"

# 17) post + SELF-WAKE + FULL -> KEEP green.
reset_nodes; set_indicator 1; set_charge Full 100; set_self_wake; : >"$marker"; service_inactive
run_hook post suspend
check "post+self-wake+full: keeps green (0 255 0)" "$(intensities)" "0 255 0"
check "post+self-wake+full: trigger stays armed"   "$(triggers)" "$TRIGGER"

# 18) post + SELF-WAKE but DISCHARGING (charger yanked while asleep), OUTSIDE a
#     dark-resume round -> RESTORE (nothing to indicate; the device is awake).
reset_nodes; set_indicator 1; set_charge Discharging 55; set_self_wake; : >"$marker"; service_inactive
for d in "${leds[@]}"; do printf '%s\n' "$TRIGGER" >"$d/trigger"; done
run_hook post suspend
check "post+self-wake+discharging: trigger disarmed (restore)" "$(triggers)" "none"
check "post+self-wake+discharging: keep_alive cleared"        "$(keepalives)" "0"
check "post+self-wake+discharging: daemon running again" "$(daemon_state)" active

# 18d) same, but INSIDE a dark-resume round (dark-resume-lib wrote pwrkey0, counter
#      unchanged) -> KEEP the indicator up, blanked: the next thing is another
#      sleep, and restoring would flash the user's colour on a dark screen.
reset_nodes; set_indicator 1; set_charge Discharging 55; set_self_wake; : >"$marker"; service_inactive
for d in "${leds[@]}"; do printf '%s\n' "$TRIGGER" >"$d/trigger"; done
printf '0\n' >"$tmp/pwrkey0-round"
ARMADA_DARK_RESUME_PWRKEY0="$tmp/pwrkey0-round" run_hook post suspend
check "post+dark-round+discharging: trigger stays armed (no flash)" "$(triggers)" "$TRIGGER"
check "post+dark-round+discharging: LEDs blanked (0 0 0)"            "$(intensities)" "0 0 0"
check "post+dark-round+discharging: keep_alive stays 1"              "$(keepalives)" "1"
check "post+dark-round+discharging: daemon stays stopped" "$(daemon_state)" inactive

# 18b) ARMADA_RGB_FORCE_RESTORE=1 (dark-resume-lib, final non-user wake) -> full
#      restore even on a self-wake while still charging.
reset_nodes; set_indicator 1; set_charge Charging 60; set_self_wake; : >"$marker"; service_inactive
for d in "${leds[@]}"; do printf '%s\n' "$TRIGGER" >"$d/trigger"; done
for f in "$tmp"/htr3212/*/keep_alive; do printf '1\n' >"$f"; done
ARMADA_RGB_FORCE_RESTORE=1 run_hook post suspend
check "post+FORCE_RESTORE: trigger disarmed"   "$(triggers)" "none"
check "post+FORCE_RESTORE: keep_alive cleared" "$(keepalives)" "0"
check "post+FORCE_RESTORE: daemon running again" "$(daemon_state)" active

# 18c) pwrkey counter delta (dark-resume-lib wrote the pre-sleep counter) with a
#      "none" wake IRQ == the user pressed the button -> RESTORE, even charging.
pk_file="$tmp/pwrkey0"
printf '%s\n' ' 21:  5  2  pmic_pwrkey' '200:  0  0  pm8xxx_rtc_alarm' >"$fake_int"
reset_nodes; set_indicator 1; set_charge Charging 60; set_self_wake; : >"$marker"; service_inactive
for d in "${leds[@]}"; do printf '%s\n' "$TRIGGER" >"$d/trigger"; done
printf '6\n' >"$pk_file"
ARMADA_DARK_RESUME_PWRKEY0="$pk_file" run_hook post suspend
check "post+pwrkey-delta (irq none): treated as user wake -> disarmed" "$(triggers)" "none"
check "post+pwrkey-delta: daemon running again" "$(daemon_state)" active
# ... and an UNCHANGED counter is still a self-wake (keep).
reset_nodes; set_indicator 1; set_charge Charging 60; set_self_wake; : >"$marker"; service_inactive
printf '7\n' >"$pk_file"
ARMADA_DARK_RESUME_PWRKEY0="$pk_file" run_hook post suspend
check "post+pwrkey-unchanged (irq none): still a self-wake -> indicator kept" "$(triggers)" "$TRIGGER"
printf '%s\n' ' 21:  0  0  pmic_pwrkey' '200:  0  0  pm8xxx_rtc_alarm' >"$fake_int"

# 19) post + SELF-WAKE + charging but indicator OFF -> RESTORE (opt-out honored).
reset_nodes; set_indicator 0; set_charge Charging 60; set_self_wake; service_active
for d in "${leds[@]}"; do printf '%s\n' "$TRIGGER" >"$d/trigger"; done
run_hook post suspend
check "post+self-wake+off: disarmed (indicator opt-out honored)" "$(triggers)" "none"
check "post+self-wake+off: repaints user lighting via apply"     "$(cat "$rgb_calls")" "apply"
set_indicator 1

# 20) post + USER WAKE (power button) while charging + on -> RESTORE (the user
#     picked it up: give them their own lighting back, not the charge color).
reset_nodes; set_indicator 1; set_charge Charging 60; set_user_wake; : >"$marker"; service_inactive
for d in "${leds[@]}"; do printf '%s\n' "$TRIGGER" >"$d/trigger"; done
run_hook post suspend
check "post+user-wake+charging: trigger disarmed (user's lighting back)" "$(triggers)" "none"
check "post+user-wake+charging: keep_alive cleared"                      "$(keepalives)" "0"
check "post+user-wake+charging: daemon running again" "$(daemon_state)" active

# W) Smart-brightness watcher: stopped at pre (it would repaint the LEDs when
#    dark resume zeroes the panel), restarted only if the hook stopped it.
reset_nodes; set_indicator 1; set_charge Charging 60; service_active; watch_active
run_hook pre suspend
check "W pre: watcher stopped" "$(watch_state)" inactive
check "W pre: watcher marker recorded" "$([[ -e "$wmarker" ]] && echo yes || echo no)" "yes"
reset_nodes; set_indicator 1; set_charge Charging 60; service_active; watch_inactive
run_hook pre suspend
check "W pre: no watcher marker when it was not running" "$([[ -e "$wmarker" ]] && echo yes || echo no)" "no"
reset_nodes; set_indicator 1; set_charge Charging 60; set_self_wake; : >"$marker"; : >"$wmarker"; service_inactive
run_hook post suspend
check "W post self-wake: watcher stays stopped" "$(watch_state)" inactive
check "W post self-wake: watcher marker kept" "$([[ -e "$wmarker" ]] && echo yes || echo no)" "yes"
reset_nodes; set_indicator 1; set_charge Charging 60; set_user_wake; : >"$marker"; : >"$wmarker"; service_inactive
run_hook post suspend
check "W post user wake: watcher running again" "$(watch_state)" active
check "W post user wake: watcher marker cleared" "$([[ -e "$wmarker" ]] && echo yes || echo no)" "no"
reset_nodes; set_indicator 1; set_charge Charging 60; set_user_wake; service_active
run_hook post suspend
check "W post: watcher the hook did not stop and lighting does not want stays off" "$(watch_state)" inactive

# W2) Lost marker: `pre` stopped the watcher but could not record it; a user
#     wake brings it back when the saved lighting links brightness, and leaves
#     it off when the user turned linked brightness off.
linked='{"version": 1, "enabled": true, "linkBrightness": true}'
unlinked='{"version": 1, "enabled": true, "linkBrightness": false}'
mkdir -p "$tmp/ro"; chmod 555 "$tmp/ro"
reset_nodes; set_indicator 1; set_charge Charging 60; service_active; watch_active
WMARKER="$tmp/ro/sub/watch-marker" run_hook pre suspend
check "W2 pre: watcher stopped even though the marker cannot be written" "$(watch_state)" inactive
check "W2 pre: no marker written" "$([[ -e $tmp/ro/sub/watch-marker ]] && echo yes || echo no)" "no"
: >"$sc_log"; watch_inactive; set_user_wake
WMARKER="$tmp/ro/sub/watch-marker" RGB_GET_JSON="$linked" run_hook post suspend
check "W2 post user wake: linked lighting gets its watcher back" "$(watch_state)" active
reset_nodes; set_indicator 1; set_charge Charging 60; set_user_wake; service_active
RGB_GET_JSON="$unlinked" run_hook post suspend
check "W2 post user wake: linked brightness off -> watcher stays off" "$(watch_state)" inactive
chmod 755 "$tmp/ro"

# D) Device default with no config file: device-env (this checkout's device
#    confs) turns the indicator on for the RP6 only; the user's toggle wins.
for model in "Retroid Pocket 6" "AYN Odin 2"; do
    printf '#!/bin/bash\nARMADA_MODEL=%q ARMADA_DEVICE_DIR=%q ARMADA_MEM_SLEEP_PATH=/nonexistent ARMADA_SLEEP_CONFIG=/nonexistent exec %q\n' \
        "$model" "$ROOT/system_files/usr/lib/armada/devices" "$ROOT/system_files/usr/libexec/armada/device-env" \
        >"$tmp/denv-${model// /-}"
    chmod +x "$tmp/denv-${model// /-}"
done
reset_nodes; clear_indicator; set_charge Charging 60; service_active
DEVICE_ENV="$tmp/denv-Retroid-Pocket-6" run_hook pre suspend
check "D RP6 no config: trigger armed" "$(triggers)" "$TRIGGER"
check "D RP6 no config: amber seeded" "$(intensities)" "0 168 255"
reset_nodes; clear_indicator; set_charge Charging 60; service_active
DEVICE_ENV="$tmp/denv-AYN-Odin-2" run_hook pre suspend
check "D other device no config: nothing armed" "$(triggers)" "none"
check "D other device no config: daemon still running" "$(daemon_state)" active
reset_nodes; set_indicator 0; set_charge Charging 60; service_active
DEVICE_ENV="$tmp/denv-Retroid-Pocket-6" run_hook pre suspend
check "D RP6 user turned it off: nothing armed" "$(triggers)" "none"
set_indicator 1

# J) Every run leaves one armada-charge-led journal line with the battery
#    state, the battmgr full threshold and what happened to the trigger.
reset_nodes; : >"$journal"; set_indicator 1; set_charge Charging 60; service_active
run_hook pre suspend
check "J pre armed: journal line" "$(cat "$journal")" \
    "-t armada-charge-led pre status=Charging capacity=60 full_threshold=97 trigger=$TRIGGER"
reset_nodes; : >"$journal"; set_indicator 0; set_charge Charging 60; service_active
run_hook pre suspend
check "J pre opted out: journal line" "$(cat "$journal")" \
    "-t armada-charge-led pre status=Charging capacity=60 full_threshold=97 indicator=off"
reset_nodes; : >"$journal"; set_indicator 1; set_charge Full 100; set_self_wake; : >"$marker"; service_inactive
run_hook post suspend
check "J post kept: journal line" "$(cat "$journal")" \
    "-t armada-charge-led post status=Full capacity=100 full_threshold=97 trigger=$TRIGGER kept"
reset_nodes; : >"$journal"; set_indicator 1; set_charge Discharging 99; set_user_wake; service_inactive
run_hook post suspend
check "J post restored: journal line" "$(cat "$journal")" \
    "-t armada-charge-led post status=Discharging capacity=99 full_threshold=97 trigger=none restored"

# Charge-indicator brightness (Armada Control slider): the seed paints at that
# percent of max_brightness; no key or a bad value keeps the full 255.
reset_nodes; printf 'enabled=1\nbrightness=30\n' >"$indicator_config"; set_charge Charging 60; service_active
run_hook pre suspend
check "brightness=30: amber seeded at 30% of 255"                        "$(brights)" "77"
reset_nodes; printf 'enabled=1\nbrightness=1\n' >"$indicator_config"; set_charge Full 100; service_active
run_hook pre suspend
check "brightness=1: never rounds down to off"                           "$(brights)" "3"
reset_nodes; printf 'enabled=1\nbrightness=250\n' >"$indicator_config"; set_charge Charging 60; service_active
run_hook pre suspend
check "brightness out of range: full brightness"                         "$(brights)" "255"
reset_nodes; set_indicator 1; set_charge Charging 60; service_active
run_hook pre suspend
check "no brightness key: full brightness (as before)"                   "$(brights)" "255"

if (( fail )); then echo "rgb-suspend-charging hook: FAILURES"; exit 1; fi
echo "PASS: rgb-suspend-charging-hook-test"
