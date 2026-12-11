//! The port's config file, `config/wstweaks.toml`.
//!
//! Upstream reads `Shard Drop Chance`, `Give Bows`, `Delete Swords`, `Convert All Biomes`
//! and `All Biomes Chance` from Placebo's config, which NeoForge
//! loads through `ModContainer.registerConfig` and announces with `ModConfigEvent.Loading`.
//! The SDK has the same pair (`register_configs` writes the default file when it is missing,
//! `config_loading` hands over the text in the Config phase), so this module holds only the
//! parsed value.
//!
//! Upstream reloads on a datapack reload; there is no such moment for a mod's own file, so the
//! file is re-read when its modification time changes — `config_files()` is available in the
//! world phase, where every mob death and loot roll runs.
//!
//! Reads are not silent (fidelity change 5, restored at 0.2.6): the load line is queued by
//! [`loaded`] — `config_loading` runs in the Config phase, where the World-only
//! `Messages::console_log` may not run — and drained by the next world-phase look
//! (`server_started`, then the re-read in [`current`]); a mid-session edit logs its re-read
//! line from that same look, once, when the mtime actually changed.
use std::sync::Mutex;
use std::sync::MutexGuard;

use mod_api::{ConfigPath, ConsoleLevel, ServerHost};

use crate::runtime;

/// The config file's name, relative to the game's `config/` folder.
pub const CONFIG_FILE: &str = "wstweaks.toml";

/// The config in force, with the file state it was read from.
struct Cached {
    config: runtime::Config,
    /// The file's modification time in milliseconds, when it was last looked at. `None` after
    /// a load, so the first world-phase look re-reads once.
    modified_millis: Option<u64>,
    /// Diagnostic lines formed outside the World phase (the load in `config_loading`),
    /// drained by the next world-phase look, where `console_log` may run.
    pending: Vec<String>,
}

static CONFIG: Mutex<Option<Cached>> = Mutex::new(None);

fn cached() -> MutexGuard<'static, Option<Cached>> {
    CONFIG
        .lock()
        .expect("the wstweaks config lock is held for one short read")
}

/// Takes the text the game loaded for this mod (`config_loading`) and queues its
/// diagnostic line for the next world-phase look.
pub fn loaded(text: &str) {
    let config = runtime::parse_config(text);
    let line = runtime::config_load_line(CONFIG_FILE, &config);
    *cached() = Some(Cached {
        config,
        modified_millis: None,
        pending: vec![line],
    });
}

/// The config in force, re-read when the file changed since the last look. A
/// re-read (never the first sync after a load, never an unchanged-file look)
/// queues its diagnostic line, and every queued line is written to the server
/// log here, in the World phase the caller already runs in.
pub fn current(host: &dyn ServerHost) -> runtime::Config {
    let Ok(path) = ConfigPath::new(CONFIG_FILE) else {
        return runtime::Config::default();
    };
    let (config, lines) = {
        let mut guard = cached();
        let Some(state) = guard.as_mut() else {
            return runtime::Config::default();
        };
        let modified_millis = modified(host, &path);
        let mut lines = std::mem::take(&mut state.pending);
        if modified_millis != state.modified_millis {
            let is_re_read =
                runtime::should_log_config_re_read(state.modified_millis, modified_millis);
            if let Ok(bytes) = host.config_files().read(&path) {
                state.config = runtime::parse_config(&String::from_utf8_lossy(&bytes));
                if is_re_read {
                    lines.push(runtime::config_reload_line(CONFIG_FILE, &state.config));
                }
            }
            state.modified_millis = modified_millis;
        }
        (state.config, lines)
    };
    emit(host, &lines);
    config
}

/// Writes diagnostic lines to the server console and its log, each prefixed by
/// the host with `[wstweaks] ` (`Messages::console_log`). A refusal drops the
/// line; diagnostics never fail the game.
fn emit(host: &dyn ServerHost, lines: &[String]) {
    for line in lines {
        let _ = host
            .messages()
            .console_log(crate::MOD_ID, ConsoleLevel::Info, line);
    }
}

fn modified(host: &dyn ServerHost, path: &ConfigPath) -> Option<u64> {
    host.config_files()
        .stat(path)
        .ok()
        .flatten()
        .map(|stat| stat.modified_millis)
}
