#!/usr/bin/env bash

set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf -- "$WORK"' EXIT

python3 -B - "$ROOT" "$WORK" <<'PYEOF'
import importlib.machinery
import importlib.util
from pathlib import Path
import sys

root = Path(sys.argv[1])
sys.path.insert(0, str(root / "system_files/usr/lib/armada"))

control_path = root / "system_files/usr/libexec/armada/armada-control"
loader = importlib.machinery.SourceFileLoader("armada_control_service", str(control_path))
spec = importlib.util.spec_from_loader("armada_control_service", loader)
control = importlib.util.module_from_spec(spec)
loader.exec_module(control)

commands = []
rgb_environments = []
supported = False


device_scale = '{"deviceSyncScale": 88}'


def check_output(command, **kwargs):
    if command[-1] == "device-sync-scale":
        if device_scale is None:
            raise control.subprocess.CalledProcessError(1, command, stderr="")
        return device_scale
    commands.append(command)
    if command and command[0] == control.RGB_TOOL:
        rgb_environments.append(kwargs.get("env", {}))
    if command[-1] == "get":
        return '{"version":1,"enabled":false,"linkBrightness":false,"brightness":25,"maxBrightness":25,"color":"FFFFFF","saturation":100}'
    return '{"version":1,"enabled":true,"linkBrightness":true,"brightness":40,"maxBrightness":60,"color":"A1B2C3","saturation":50}'


def run(command, **kwargs):
    assert command == [control.RGB_TOOL, "supported"]
    return control.subprocess.CompletedProcess(command, 0 if supported else 1)


control.subprocess.check_output = check_output
control.subprocess.run = run
# Unsupported devices return no RGB state and do not invoke the RGB tool.
assert control.action_get_rgb({}) is None
assert commands == []

supported = True
# Supported devices return the saved RGB configuration through the get command.
state = control.action_get_rgb({})
assert state["color"] == "FFFFFF"
assert commands.pop() == [control.RGB_TOOL, "get"]
# The UI gets the device's own sync factor (armada-rgb device-sync-scale),
# and 100 when armada-rgb cannot report one.
assert state["deviceSyncScale"] == 88
device_scale = None
assert control.action_get_rgb({})["deviceSyncScale"] == 100
commands.pop()
device_scale = '{"deviceSyncScale": 88}'

control.device_env = lambda: {"ARMADA_PRIMARY_BACKLIGHT": "panel0"}
# A complete payload forwards enabled, smart brightness, saturation, and brightness settings.
state = control.action_set_rgb({
    "enabled": True,
    "linkBrightness": True,
    "color": "a1b2c3",
    "saturation": 50,
    "maxBrightness": 60,
    "brightness": 40,
})
assert state["color"] == "A1B2C3"
assert rgb_environments[-1]["ARMADA_PRIMARY_BACKLIGHT"] == "panel0"
assert commands.pop() == [
    control.RGB_TOOL,
    "set",
    "--enabled",
    "true",
    "--link-brightness",
    "true",
    "--max-brightness",
    "60",
    "--color",
    "a1b2c3",
    "--saturation",
    "50",
    "--brightness",
    "40",
]

# Smart-brightness fields are independently optional so omitted values remain
# preserved by armada-rgb's saved configuration.
# Supplying only linkBrightness forwards that flag without inventing maxBrightness.
state = control.action_set_rgb({
    "enabled": True,
    "linkBrightness": True,
    "color": "a1b2c3",
    "brightness": 40,
})
assert state["color"] == "A1B2C3"
assert commands.pop() == [
    control.RGB_TOOL,
    "set",
    "--enabled",
    "true",
    "--link-brightness",
    "true",
    "--color",
    "a1b2c3",
    "--brightness",
    "40",
]

# Supplying only maxBrightness forwards that ceiling while preserving other saved settings.
state = control.action_set_rgb({
    "enabled": True,
    "color": "a1b2c3",
    "saturation": 75,
    "maxBrightness": 35,
    "brightness": 40,
})
assert state["color"] == "A1B2C3"
assert commands.pop() == [
    control.RGB_TOOL,
    "set",
    "--enabled",
    "true",
    "--max-brightness",
    "35",
    "--color",
    "a1b2c3",
    "--saturation",
    "75",
    "--brightness",
    "40",
]

# Legacy callers that omit smart brightness and saturation preserve the saved values.
# The legacy payload forwards only the fields it actually supplied.
state = control.action_set_rgb({"enabled": True, "color": "a1b2c3", "brightness": 40})
assert state["color"] == "A1B2C3"
assert commands.pop() == [
    control.RGB_TOOL,
    "set",
    "--enabled",
    "true",
    "--color",
    "a1b2c3",
    "--brightness",
    "40",
]

# Disabling RGB with a full settings payload still persists the disabled state.
# A complete disabled payload uses set so the configuration fields are retained.
state = control.action_set_rgb({
    "enabled": False,
    "linkBrightness": True,
    "color": "a1b2c3",
    "saturation": 50,
    "maxBrightness": 60,
    "brightness": 40,
})
assert state["color"] == "A1B2C3"
assert commands.pop() == [
    control.RGB_TOOL,
    "set",
    "--enabled",
    "false",
    "--link-brightness",
    "true",
    "--max-brightness",
    "60",
    "--color",
    "a1b2c3",
    "--saturation",
    "50",
    "--brightness",
    "40",
]

# The legacy enabled=false payload still maps to the off command.
control.action_set_rgb({"enabled": False})
assert commands.pop() == [control.RGB_TOOL, "off"]

# Invalid smart-brightness, color, saturation, and brightness values are rejected.
invalid_requests = (
    {"enabled": True, "linkBrightness": "true", "color": "FFFFFF", "brightness": 40},
    {"enabled": True, "linkBrightness": 1, "color": "FFFFFF", "brightness": 40},
    {"enabled": True, "color": "FFFFFF", "maxBrightness": -1, "brightness": 40},
    {"enabled": True, "color": "FFFFFF", "maxBrightness": 101, "brightness": 40},
    {"enabled": True, "color": "FFFFFF", "maxBrightness": True, "brightness": 40},
    {"enabled": True, "color": "12345", "brightness": 40},
    {"enabled": True, "color": "FFFFFF", "brightness": 101},
    {"enabled": True, "color": "FFFFFF", "saturation": 101, "brightness": 40},
    {"enabled": True, "color": "FFFFFF", "brightness": 40, "effect": "sparkle"},
    {"enabled": True, "color": "FFFFFF", "brightness": 40, "speed": 0},
    {"enabled": True, "color": "FFFFFF", "brightness": 40, "speed": 1001},
    {"enabled": True, "color": "FFFFFF", "brightness": 40, "syncScale": 9},
    {"enabled": True, "color": "FFFFFF", "brightness": 40, "syncScale": 201},
    {"enabled": True, "color": "FFFFFF", "brightness": 40, "syncScale": "60"},
    {"enabled": True, "color": "FFFFFF", "brightness": 40, "syncScale": True},
)
for request in invalid_requests:
    try:
        control.action_set_rgb(request)
    except ValueError:
        pass
    else:
        raise AssertionError("invalid RGB state was accepted")

# Effect, speed and the LED-vs-screen factor ride on `set` as armada-rgb flags.
control.action_set_rgb({
    "enabled": True, "color": "a1b2c3", "brightness": 40,
    "effect": "breathing", "speed": 250, "syncScale": 60,
})
assert commands.pop()[-6:] == ["--effect", "breathing", "--speed", "250", "--sync-scale", "60"]
control.action_set_rgb({"enabled": True, "color": "a1b2c3", "brightness": 40, "syncScale": "default"})
assert commands.pop()[-2:] == ["--sync-scale", "default"]
control.action_set_rgb({"enabled": True, "color": "a1b2c3", "brightness": 40})
assert not {"--effect", "--speed", "--sync-scale"} & set(commands.pop())

# Charge indicator: opt-in (default off) and brightness, written where
# 56-armada-rgb-suspend-charging reads them (checked against the hook below).
work = Path(sys.argv[2])
control.RGB_CHARGE_INDICATOR_CONFIG = work / "rgb-charge-indicator.conf"
assert control.action_get_rgb_charge_indicator_enabled({}) == {"enabled": False, "brightness": 100}
assert control.action_set_rgb_charge_indicator_enabled({"enabled": True}) == {"enabled": True, "brightness": 100}
assert control.action_set_rgb_charge_indicator_brightness({"brightness": 30}) == {"enabled": True, "brightness": 30}
assert control.action_set_rgb_charge_indicator_enabled({"enabled": False}) == {"enabled": False, "brightness": 30}
for bad in (0, 101, True, "30", None, 37.5):
    try:
        control.action_set_rgb_charge_indicator_brightness({"brightness": bad})
    except ValueError as error:
        assert "whole number from 1 to 100" in str(error), error
    else:
        raise AssertionError(f"charge indicator brightness {bad!r} was accepted")
# A whole number sent as a float by the slider is stored as that number.
assert control.action_set_rgb_charge_indicator_brightness({"brightness": 37.0})["brightness"] == 37
assert control.action_get_rgb_charge_indicator_enabled({})["brightness"] == 37
assert control.action_set_rgb_charge_indicator_brightness({"brightness": 30})["brightness"] == 30

# Every numeric RGB setting takes a whole float and refuses a fraction.
for key, flag in (("saturation", "--saturation"), ("maxBrightness", "--max-brightness"),
                  ("brightness", "--brightness"), ("speed", "--speed"), ("syncScale", "--sync-scale")):
    request = {"enabled": True, "color": "a1b2c3", "brightness": 40, key: 37.0}
    command = None
    control.action_set_rgb(request)
    command = commands.pop()
    assert command[command.index(flag) + 1] == "37", (key, command)
    try:
        control.action_set_rgb({**request, key: 37.5})
    except ValueError as error:
        assert "whole number" in str(error), (key, error)
    else:
        raise AssertionError(f"fractional {key} was accepted")
try:
    control.action_set_rgb_charge_indicator_enabled({"enabled": "yes"})
except ValueError:
    pass
else:
    raise AssertionError("non-bool charge indicator state was accepted")
assert control.action_get_rgb_charge_indicator_enabled({}) == {"enabled": False, "brightness": 30}
# Device default: with no file the RP6 (ARMADA_SLEEP_CHARGE_LED=1) is on and a
# device without it is off; the user's toggle is stored only while it differs.
saved_env = control.device_env
control.RGB_CHARGE_INDICATOR_CONFIG.unlink()
device_on = lambda: {"ARMADA_SLEEP_CHARGE_LED": "1"}
device_off = lambda: {"ARMADA_SLEEP_CHARGE_LED": ""}
control.device_env = device_on
assert control.action_get_rgb_charge_indicator_enabled({})["enabled"] is True
# The user's "off" is kept while the device default is on.
control.action_set_rgb_charge_indicator_enabled({"enabled": False})
assert control.action_get_rgb_charge_indicator_enabled({})["enabled"] is False
# Back to the device default: it follows the device again when that changes.
control.action_set_rgb_charge_indicator_enabled({"enabled": True})
control.device_env = device_off
assert control.action_get_rgb_charge_indicator_enabled({})["enabled"] is False
control.RGB_CHARGE_INDICATOR_CONFIG.unlink()
assert control.action_get_rgb_charge_indicator_enabled({})["enabled"] is False
control.device_env = saved_env

# The socket dispatch table routes the plugin's calls to these actions.
control.ACTIONS["set_rgb_charge_indicator_enabled"]({"enabled": True})
control.ACTIONS["set_rgb_charge_indicator_brightness"]({"brightness": 30})
assert control.ACTIONS["get_rgb_charge_indicator_enabled"]({}) == {"enabled": True, "brightness": 30}

# armada-rgb failures reach the UI as a readable error, not a traceback.
def failing(exc):
    def run(command, **kwargs):
        raise exc
    return run
for exc, text in (
    (FileNotFoundError("armada-rgb"), "not installed"),
    (control.subprocess.TimeoutExpired(["armada-rgb"], 5), "timed out"),
    (control.subprocess.CalledProcessError(2, ["armada-rgb"], stderr="error: bad flag\n"), "bad flag"),
):
    control.subprocess.check_output = failing(exc)
    try:
        control.action_set_rgb({"enabled": True, "color": "a1b2c3", "brightness": 40})
    except RuntimeError as error:
        assert text in str(error), error
    else:
        raise AssertionError(f"{exc!r} was not reported")
control.subprocess.check_output = lambda command, **kwargs: "not json"
try:
    control.action_set_rgb({"enabled": True, "color": "a1b2c3", "brightness": 40})
except RuntimeError as error:
    assert "unexpected response" in str(error)
else:
    raise AssertionError("malformed armada-rgb output was not reported")
control.subprocess.check_output = check_output

sys.path.insert(0, str(root / "decky/armada-control/py_modules"))
from armada_control import rgb

# The Python RGB wrapper reports unsupported devices when its privileged call fails.
rgb.call = lambda action, **payload: None
assert not rgb.rgb_supported()

calls = []
# The Python RGB wrapper forwards the complete settings payload unchanged.
rgb.call = lambda action, **payload: calls.append((action, payload)) or {}
assert rgb.rgb_supported()
assert calls.pop() == ("get_rgb", {})
assert rgb.get_rgb() == {}
assert calls.pop() == ("get_rgb", {})
rgb.set_rgb(True, False, "112233", 75, 100, 50)
assert calls.pop() == (
    "set_rgb",
    {
        "enabled": True,
        "linkBrightness": False,
        "color": "112233",
        "saturation": 75,
        "maxBrightness": 100,
        "brightness": 50,
        "effect": None,
        "speed": None,
        "syncScale": None,
    },
)
rgb.set_rgb(True, True, "112233", 75, 40, 50, "breathing", 200, 60)
assert calls.pop()[1] | {} == {
    "enabled": True, "linkBrightness": True, "color": "112233", "saturation": 75,
    "maxBrightness": 40, "brightness": 50, "effect": "breathing", "speed": 200, "syncScale": 60,
}
rgb.set_rgb_charge_indicator_brightness(40)
assert calls.pop() == ("set_rgb_charge_indicator_brightness", {"brightness": 40})

# Device files do not contain RGB environment overrides.
paths = list((root / "system_files/usr/lib/armada/devices").rglob("*"))
paths.append(root / "system_files/usr/libexec/armada/device-env")
for path in paths:
    if path.is_file():
        assert "ARMADA_RGB_" not in path.read_text(), path
PYEOF

grep -Fq 'ExecStart=/usr/libexec/armada/armada-rgb-env run' "$ROOT/system_files/usr/lib/systemd/system/armada-rgb.service"
grep -Fq 'ExecCondition=/usr/bin/armada-rgb supported' "$ROOT/system_files/usr/lib/systemd/system/armada-rgb.service"
grep -Fq 'systemctl enable armada-rgb.service' "$ROOT/build_files/40-vendor-system-files.sh"

grep -Fq 'ConditionPathExists=/etc/armada/rgb.json' "$ROOT/system_files/usr/lib/systemd/system/armada-rgb-brightness-watch.service"
grep -Fq 'Wants=armada-rgb.service' "$ROOT/system_files/usr/lib/systemd/system/armada-rgb-brightness-watch.service"
! grep -Fq 'Requires=armada-rgb.service' "$ROOT/system_files/usr/lib/systemd/system/armada-rgb-brightness-watch.service"
grep -Fq 'ExecStart=/usr/libexec/armada/armada-rgb-env watch' "$ROOT/system_files/usr/lib/systemd/system/armada-rgb-brightness-watch.service"
grep -Fq 'systemctl enable armada-rgb-brightness-watch.service' "$ROOT/build_files/40-vendor-system-files.sh"
! grep -Fq 'PathExists=/etc/armada/rgb.json' "$ROOT/system_files/usr/lib/systemd/system/armada-rgb-brightness-watch.path"
grep -Fq 'PathChanged=/etc/armada/rgb.json' "$ROOT/system_files/usr/lib/systemd/system/armada-rgb-brightness-watch.path"
grep -Fq 'Unit=armada-rgb-brightness-watch.service' "$ROOT/system_files/usr/lib/systemd/system/armada-rgb-brightness-watch.path"
grep -Fq 'systemctl enable armada-rgb-brightness-watch.path' "$ROOT/build_files/40-vendor-system-files.sh"
printf 'Armada Control RGB tests passed\n'

# The file armada-control wrote (enabled=1, brightness=30) drives the hook: a
# charging pre-suspend seeds amber at 30% of max_brightness.
led="$WORK/leds/rgb:l1"; mkdir -p "$led" "$WORK/sys/class/power_supply/battery"
printf 'none\n' >"$led/trigger"; printf 'red green blue\n' >"$led/multi_index"
printf '0 0 0\n' >"$led/multi_intensity"; printf '0\n' >"$led/brightness"; printf '255\n' >"$led/max_brightness"
printf 'Charging\n' >"$WORK/sys/class/power_supply/battery/status"; printf '60\n' >"$WORK/sys/class/power_supply/battery/capacity"
mkdir -p "$WORK/bin"; printf '#!/bin/sh\nexit 1\n' >"$WORK/bin/systemctl"; chmod +x "$WORK/bin/systemctl"
PATH="$WORK/bin:$PATH" ARMADA_SYSFS_ROOT="$WORK/sys" ARMADA_RGB_INDICATOR_LEDS="$led" \
    ARMADA_RGB_KEEPALIVE="$WORK/none/keep_alive" ARMADA_RGB_CHARGE_INDICATOR_CONFIG="$WORK/rgb-charge-indicator.conf" \
    ARMADA_RGB_DAEMON_MARKER="$WORK/m1" ARMADA_RGB_WATCH_MARKER="$WORK/m2" \
    bash "$ROOT/system_files/usr/lib/systemd/system-sleep/56-armada-rgb-suspend-charging" pre suspend
[[ "$(cat "$led/multi_intensity") $(cat "$led/brightness")" == "255 168 0 77" ]] ||
    { echo "FAIL: hook did not honor the armada-control indicator file: $(cat "$led/multi_intensity") $(cat "$led/brightness")"; exit 1; }
echo "armada-control-rgb-test: OK"

