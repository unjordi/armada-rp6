from .privileged import call


def rgb_supported():
    try:
        return get_rgb() is not None
    except Exception:
        return False


def get_rgb():
    return call("get_rgb")


def set_rgb(
    enabled, link_brightness, color, saturation, max_brightness, brightness,
    effect=None, speed=None, sync_scale=None,
):
    return call(
        "set_rgb",
        enabled=enabled,
        linkBrightness=link_brightness,
        color=color,
        saturation=saturation,
        maxBrightness=max_brightness,
        brightness=brightness,
        effect=effect,
        speed=speed,
        syncScale=sync_scale,
    )


def get_rgb_charge_indicator():
    return call("get_rgb_charge_indicator_enabled")


def set_rgb_charge_indicator_enabled(enabled):
    return call("set_rgb_charge_indicator_enabled", enabled=enabled)


def set_rgb_charge_indicator_brightness(brightness):
    return call("set_rgb_charge_indicator_brightness", brightness=brightness)
