import { toaster } from "@decky/api";
import { PanelSection } from "@decky/ui";
import { useEffect, useState } from "react";
import {
  getRgb, getRgbChargeIndicator, setRgb, setRgbChargeIndicatorBrightness, setRgbChargeIndicatorEnabled,
} from "../backend";
import { t } from "../i18n";
import type { RgbChargeIndicator, RgbConfig, RgbEffect } from "../types";
import { SelectEdit, SliderEdit, ToggleRow } from "./widgets";
import { displayedEffect, EFFECT_OPTIONS, USES_BASE_COLOR, USES_SATURATION, USES_SPEED } from "../lib/rgbEffects";
import { useDebouncedApply } from "../hooks/useDebouncedApply";
import { effectiveSyncScale } from "../lib/rgbRequest";

const UPDATE_INTERVAL_MS: number = 100;

function colorHue(color: string): number {
  const red: number = Number.parseInt(color.slice(0, 2), 16) / 255;
  const green: number = Number.parseInt(color.slice(2, 4), 16) / 255;
  const blue: number = Number.parseInt(color.slice(4, 6), 16) / 255;
  const maximum: number = Math.max(red, green, blue);
  const difference: number = maximum - Math.min(red, green, blue);

  if (difference === 0) return 0;

  let hue: number;
  if (maximum === red) hue = (green - blue) / difference;
  else if (maximum === green) hue = 2 + (blue - red) / difference;
  else hue = 4 + (red - green) / difference;

  return Math.round((hue * 60 + 360) % 360);
}

function hexChannel(value: number): string {
  return Math.round(value).toString(16).padStart(2, "0").toUpperCase();
}

function hueColor(hue: number): string {
  const normalizedHue: number = hue % 360;
  const section: number = Math.floor(normalizedHue / 60);
  const value: number = ((normalizedHue % 60) / 60) * 255;
  const rising: string = hexChannel(value);
  const falling: string = hexChannel(255 - value);

  switch (section) {
    case 0: return `FF${rising}00`;
    case 1: return `${falling}FF00`;
    case 2: return `00FF${rising}`;
    case 3: return `00${falling}FF`;
    case 4: return `${rising}00FF`;
    default: return `FF00${falling}`;
  }
}

export function RgbLighting({ config, setConfig }: {
  config: RgbConfig;
  setConfig: (next: RgbConfig | null) => void;
}) {
  const update = useDebouncedApply<RgbConfig | null>(
    getRgb,
    setConfig,
    async (next) => next ? setRgb(next) : null,
    t("rgb.changeError"),
    UPDATE_INTERVAL_MS,
  );

  const effect: RgbEffect = displayedEffect(config.effect);

  return <>
    <PanelSection title={t("rgb.title")}>
      <ToggleRow
        label={t("common.enabled")}
        bottomSeparator={config.enabled ? "standard" : "none"}
        value={config.enabled}
        onChange={(enabled: boolean) => update({
          ...config,
          enabled,
          linkBrightness: enabled ? config.linkBrightness : false,
        })}
      />
      {config.enabled ? <>
        <SelectEdit
          label={t("rgb.effect")}
          value={effect}
          options={EFFECT_OPTIONS.map((option) => ({ data: option.data, label: t(option.labelKey) }))}
          onChange={(next: RgbEffect) => update({ ...config, effect: next })}
        />
        <ToggleRow
          label={t("rgb.smartBrightness")}
          value={config.linkBrightness}
          onChange={(linkBrightness: boolean) => update({
            ...config,
            linkBrightness,
            maxBrightness: linkBrightness
              ? Math.max(1, config.maxBrightness)
              : config.maxBrightness,
          })}
        />
        <SliderEdit
          label={config.linkBrightness ? t("rgb.maxBrightness") : t("common.brightness")}
          value={config.linkBrightness ? config.maxBrightness : config.brightness}
          min={config.linkBrightness ? 1 : 0}
          max={100}
          step={1}
          onChange={(brightness: number) => update(
            config.linkBrightness ?
              { ...config, maxBrightness: brightness } :
              { ...config, brightness })}
        />
        {USES_SPEED.includes(effect) && <SliderEdit
          label={t("rgb.speed")}
          value={config.speed ?? 100}
          min={10}
          max={400}
          step={10}
          renderValue={(value: number) => `${value}%`}
          onChange={(speed: number) => update({ ...config, speed })}
        />}
        <SliderEdit
          label={t("common.color")}
          disabled={!USES_BASE_COLOR.includes(effect)}
          value={colorHue(config.color)}
          min={0}
          max={359}
          step={1}
          showValue={false}
          wrapperClassName="armada-slider-field armada-rgb-hue"
          onChange={(hue: number) => update({ ...config, color: hueColor(hue) })}
        />
        <SliderEdit
          bottomSeparator="none"
          label={t("rgb.saturation")}
          disabled={!USES_SATURATION.includes(effect)}
          value={config.saturation}
          min={0}
          max={100}
          step={1}
          showValue={false}
          wrapperClassName="armada-slider-field armada-rgb-saturation"
          onChange={(saturation: number) => update({ ...config, saturation })}
        />
        {config.linkBrightness ? <SliderEdit
          bottomSeparator="none"
          label={t("rgb.syncScale")}
          value={effectiveSyncScale(config)}
          min={10}
          max={200}
          step={1}
          renderValue={(value: number) => `${value}%`}
          onChange={(syncScale: number) => update({ ...config, syncScale })}
        /> : null}
      </> : null}
    </PanelSection>
    <ChargeIndicator />
  </>;
}

function ChargeIndicator() {
  const [state, setState] = useState<RgbChargeIndicator | null>(null);
  useEffect(() => {
    getRgbChargeIndicator().then(setState).catch((error: unknown) =>
      toaster.toast({ title: t("rgb.chargeIndicatorLoadError"), body: String(error) }));
  }, []);
  const apply = (request: Promise<RgbChargeIndicator>) => request.then(setState).catch((error: unknown) =>
    toaster.toast({ title: t("rgb.chargeIndicatorChangeError"), body: String(error) }));
  if (!state) return null;
  return (
    <PanelSection title={t("rgb.chargeIndicator")}>
      <ToggleRow
        label={t("rgb.chargeIndicatorToggle")}
        description={t("rgb.chargeIndicatorDescription")}
        bottomSeparator={state.enabled ? "standard" : "none"}
        value={state.enabled}
        onChange={(enabled: boolean) => { void apply(setRgbChargeIndicatorEnabled(enabled)); }}
      />
      {state.enabled ? <SliderEdit
        bottomSeparator="none"
        label={t("rgb.chargeIndicatorBrightness")}
        value={state.brightness}
        min={1}
        max={100}
        step={1}
        renderValue={(value: number) => `${value}%`}
        onChange={(brightness: number) => {
          setState({ ...state, brightness });
          void apply(setRgbChargeIndicatorBrightness(brightness));
        }}
      /> : null}
    </PanelSection>
  );
}
