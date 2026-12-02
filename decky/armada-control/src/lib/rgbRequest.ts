import type { RgbConfig } from "../types";

export type RgbSetArgs = [
  boolean, boolean, string, number, number, number,
  string | null, number | null, number | null,
];

// A slider value as the whole number in [min, max] the privileged service
// accepts; sliders can report fractions while dragging.
export function wholeSliderValue(value: number, min: number, max: number): number {
  return Math.min(max, Math.max(min, Math.round(value)));
}

const optionalWhole = (value: number | null | undefined, min: number, max: number) =>
  value == null ? null : wholeSliderValue(value, min, max);

// Positional arguments of the plugin's set_rgb.
export function rgbSetArgs(config: RgbConfig): RgbSetArgs {
  return [
    config.enabled,
    config.linkBrightness,
    config.color,
    wholeSliderValue(config.saturation, 0, 100),
    wholeSliderValue(config.maxBrightness, 0, 100),
    wholeSliderValue(config.brightness, 0, 100),
    config.effect ?? null,
    optionalWhole(config.speed, 1, 1000),
    optionalWhole(config.syncScale, 10, 200),
  ];
}

// What linked brightness uses right now: the user's factor, else the device's.
export function effectiveSyncScale(config: RgbConfig): number {
  return config.syncScale ?? config.deviceSyncScale ?? 100;
}
