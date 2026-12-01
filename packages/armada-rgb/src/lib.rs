//! RGB lighting support for Armada devices.

mod backend;
mod config;
mod controller;
mod correction;
mod display_brightness;
mod effects;
mod rgb_saturation;
mod runtime;
mod state;
mod watcher;

pub use backend::{
    ChannelBackend, LightingBackend, MulticolorBackend, SerialBackend, SerialProtocol,
};
pub use controller::Controller;
pub use correction::ColorCorrection;
pub use effects::{Effect, EffectState, Frame, ScreenSyncProbe};
pub use state::LightingConfig;
pub use watcher::watch_brightness;

/// The running model's LED-vs-screen factor in percent (profiles.json
/// `sync_scale`, 100 without one): what linked brightness uses while the user
/// has not set their own.
pub fn device_sync_scale_percent() -> u16 {
    (runtime::profile_sync_scale().unwrap_or(1.0) * 100.0).round() as u16
}
