import type { RgbConfig } from "../types";

export type RgbSetArgs = [
  boolean, boolean, string, number, number, number,
  string | null, number | null, number | null,
];

// Positional arguments of the plugin's set_rgb. Sliders hand numbers; the
// privileged service rejects anything else for speed and sync scale.
export function rgbSetArgs(config: RgbConfig): RgbSetArgs {
  return [
    config.enabled,
    config.linkBrightness,
    config.color,
    config.saturation,
    config.maxBrightness,
    config.brightness,
    config.effect ?? null,
    config.speed ?? null,
    config.syncScale ?? null,
  ];
}

// What linked brightness uses right now: the user's factor, else the device's.
export function effectiveSyncScale(config: RgbConfig): number {
  return config.syncScale ?? config.deviceSyncScale ?? 100;
}
