import assert from "node:assert/strict";
import test from "node:test";
import { loadModule } from "./helpers/loadModule.ts";
import * as rgbEffects from "../src/lib/rgbEffects.ts";
import * as rgbRequest from "../src/lib/rgbRequest.ts";

// Renders RgbLighting once with stubbed hooks and widgets, and returns the
// controls it lays out (type plus props), in order.
function controls(config: Record<string, unknown>) {
  const updates: unknown[] = [];
  const module = loadModule("components/RgbLighting.tsx", {
    "@decky/api": { toaster: { toast: () => {} } },
    "@decky/ui": { PanelSection: "PanelSection" },
    react: { useEffect: () => {}, useState: (value: unknown) => [value, () => {}] },
    "../backend": {},
    "../i18n": { t: (key: string) => key },
    "./widgets": { SelectEdit: "SelectEdit", SliderEdit: "SliderEdit", ToggleRow: "ToggleRow" },
    "../lib/rgbEffects": rgbEffects,
    "../hooks/useDebouncedApply": { useDebouncedApply: () => (next: unknown) => updates.push(next) },
    "../lib/rgbRequest": rgbRequest,
  });
  const found: Array<{ type: string; props: any }> = [];
  const walk = (node: any) => {
    if (!node || typeof node !== "object") return;
    if (Array.isArray(node)) return node.forEach(walk);
    if (typeof node.type === "string" && ["SelectEdit", "SliderEdit", "ToggleRow"].includes(node.type)) {
      found.push({ type: node.type, props: node.props });
    }
    walk(node.props?.children);
  };
  walk(module.RgbLighting({ config, setConfig: () => {} }));
  return { found, updates, byLabel: (label: string) => found.find((c) => c.props.label === label) };
}

const base = {
  version: 1, enabled: true, linkBrightness: false, maxBrightness: 80,
  brightness: 50, color: "00FF00", saturation: 100,
};

test("the effect selector shows the saved effect and offers all seven", () => {
  const { byLabel } = controls({ ...base, effect: "screen_sync" });
  const select = byLabel("rgb.effect");
  assert.equal(select?.props.value, "screen_sync");
  assert.deepEqual(select?.props.options.map((o: any) => o.data),
    ["static", "breathing", "color_cycle", "rainbow", "load", "battery", "screen_sync"]);
});

test("speed shows only for breathing, color cycle and rainbow", () => {
  for (const effect of ["breathing", "color_cycle", "rainbow"]) {
    assert.ok(controls({ ...base, effect }).byLabel("rgb.speed"), effect);
  }
  for (const effect of ["static", "load", "battery", "screen_sync"]) {
    assert.equal(controls({ ...base, effect }).byLabel("rgb.speed"), undefined, effect);
  }
});

test("color is editable only for static and breathing; saturation for all but screen sync", () => {
  const disabled = (effect: string, label: string) => controls({ ...base, effect }).byLabel(label)?.props.disabled;
  assert.equal(disabled("static", "common.color"), false);
  assert.equal(disabled("breathing", "common.color"), false);
  assert.equal(disabled("rainbow", "common.color"), true);
  assert.equal(disabled("screen_sync", "rgb.saturation"), true);
  assert.equal(disabled("rainbow", "rgb.saturation"), false);
});

test("choosing an effect or a speed sends it with the rest of the lighting", () => {
  const { byLabel, updates } = controls({ ...base, effect: "breathing", speed: 100 });
  byLabel("rgb.effect")?.props.onChange("rainbow");
  byLabel("rgb.speed")?.props.onChange(250);
  assert.deepEqual(updates.map((u: any) => [u.effect, u.speed]), [["rainbow", 100], ["breathing", 250]]);
});
