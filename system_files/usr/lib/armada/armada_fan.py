import configparser
import math
from pathlib import Path


HWMON_ROOT = Path("/sys/class/hwmon")
FAN_DEFAULTS = {"ramp_up": 36, "ramp_down": 6, "smoothing": 0.50, "min_pwm": 51}


def device_battery_floor(env, factory):
    """Whether the battery-temperature fan floor runs when the user has not
    chosen: the device's ARMADA_FAN_BATTERY_FLOOR, else the factory config."""
    value = str((env or {}).get("ARMADA_FAN_BATTERY_FLOOR", "")).strip()
    return value == "1" if value in ("0", "1") else factory


def device_charging_pwm(env, factory):
    """Fan speed while charging asleep when the user has not set one: the
    device's ARMADA_FAN_SLEEP_CHARGING_PWM, else the factory power config."""
    value = str((env or {}).get("ARMADA_FAN_SLEEP_CHARGING_PWM", "")).strip()
    return int(value) if value.isdigit() and int(value) <= 255 else factory


def normalize_fan_setting(key, raw, *, clamp_values=False):
    minimum = 0 if key in ("min_pwm", "smoothing") else 1
    maximum = 0.99 if key == "smoothing" else 255
    try:
        number = float(raw)
    except (TypeError, ValueError, OverflowError):
        raise ValueError(f"invalid {key}: {raw!r}")
    if isinstance(raw, bool) or not math.isfinite(number) or (key != "smoothing" and not number.is_integer()):
        raise ValueError(f"invalid {key}: {raw!r}")
    if clamp_values:
        number = max(minimum, min(number, maximum))
    elif not minimum <= number <= maximum:
        raise ValueError(f"{key} out of range: {raw!r}")
    return number if key == "smoothing" else int(number)


def normalize_fan_settings(values, *, clamp_values=False):
    if not isinstance(values, dict):
        raise ValueError("invalid fan settings")
    return {key: normalize_fan_setting(key, values.get(key), clamp_values=clamp_values) for key in FAN_DEFAULTS}


def read_fan_settings(parser, section="fan", fallback=None):
    inherited = FAN_DEFAULTS if fallback is None else fallback
    settings = dict(inherited)
    for key in FAN_DEFAULTS:
        try:
            raw = parser.get(section, key, fallback=inherited[key])
            settings[key] = normalize_fan_setting(key, raw, clamp_values=True)
        except (ValueError, configparser.InterpolationError):
            if fallback is None:
                raise
            # An invalid curve override must not discard other power settings.
    return settings


def discover_fan_hwmon():
    controls = [path for path in HWMON_ROOT.glob("hwmon*") if (path / "pwm1").exists()]
    for path in controls:
        try:
            if (path / "name").read_text().strip() == "pwmfan":
                return path
        except OSError:
            pass
    return next(iter(controls), None)
