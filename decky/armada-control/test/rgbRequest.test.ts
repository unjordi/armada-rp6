import assert from "node:assert/strict";
import test from "node:test";
import { loadModule } from "./helpers/loadModule.ts";
import * as configPatch from "../src/lib/configPatch.ts";
import * as saves from "../src/lib/configSaveQueue.ts";
import * as rgbRequest from "../src/lib/rgbRequest.ts";
import { effectiveSyncScale } from "../src/lib/rgbRequest.ts";

function backend() {
  const calls: Array<{ name: string; args: unknown[] }> = [];
  const api = loadModule("backend.ts", {
    "./lib/configPatch": configPatch,
    "./lib/configSaveQueue": saves,
    "./lib/rgbRequest": rgbRequest,
    "@decky/api": { call: async (name: string, ...args: unknown[]) => { calls.push({ name, args }); return {}; } },
  });
  return { api, calls };
}

const base = {
  version: 1, enabled: true, linkBrightness: true, maxBrightness: 80,
  brightness: 50, color: "00FF00", saturation: 100,
};

test("setRgb sends slider values to set_rgb as numbers in their positions", async () => {
  const { api, calls } = backend();
  await api.setRgb({ ...base, effect: "breathing", speed: 250, syncScale: 88 });
  assert.deepEqual(calls, [{ name: "set_rgb", args: [true, true, "00FF00", 100, 80, 50, "breathing", 250, 88] }]);
});

test("setRgb sends untouched effect, speed and sync scale as null", async () => {
  const { api, calls } = backend();
  await api.setRgb(base);
  await api.setRgb({ ...base, syncScale: null });
  assert.deepEqual(calls.map((call) => call.args.slice(6)), [[null, null, null], [null, null, null]]);
});

test("charge indicator brightness is sent as the slider's number", async () => {
  const { api, calls } = backend();
  await api.setRgbChargeIndicatorBrightness(30);
  assert.deepEqual(calls, [{ name: "set_rgb_charge_indicator_brightness", args: [30] }]);
});

test("the sync-scale slider shows the factor in effect", () => {
  assert.equal(effectiveSyncScale({ ...base, deviceSyncScale: 88 }), 88);
  assert.equal(effectiveSyncScale({ ...base, deviceSyncScale: 100 }), 100);
  assert.equal(effectiveSyncScale({ ...base, deviceSyncScale: 88, syncScale: 60 }), 60);
});

test("slider fractions reach the service as whole numbers in range", async () => {
  const { api, calls } = backend();
  await api.setRgb({ ...base, brightness: 37.5, saturation: 99.6, maxBrightness: 0.2, speed: 249.5, syncScale: 87.6 });
  await api.setRgbChargeIndicatorBrightness(37.5);
  await api.setRgbChargeIndicatorBrightness(0);
  await api.setBottomScreenBrightness(37.4);
  assert.deepEqual(calls.map((call) => call.args), [
    [true, true, "00FF00", 100, 0, 38, null, 250, 88],
    [38],
    [1],
    [37],
  ]);
});
