# Validation

Validated on Linux with Rust 1.95.0 on 2026-11-10, using
Horizon `1d63e0a5a37a7a708eb0b32b49bf0dfeb28ed8a9`, horizon-mixins
`5a64af938ec86b00d53d16a408aabc0038fb3e57` (`game.rs` SHA-256
`64813cf4db0b9c3983d42908609bb633b9fbbc705f0c890396f940a6c7cef80f`) and the
real bundle committed here.

| Check | Result |
|---|---|
| `cargo fmt --all -- --check` | Pass |
| `cargo clippy --workspace --all-targets --locked --offline -- -D warnings` | Pass, 0 warnings |
| `cargo test --workspace --locked --offline` | 9/9 runtime unit tests pass |
| `python3 tools/horizon.py stage` | Pinned `1d63e0a5` export stages; exit 0 |
| `python3 tools/horizon.py check` | `cargo_exit: 0`, 0 warnings in `target/horizon-check.log` |
| `python3 tools/horizon.py test` | `game::wstweaks::tests`: 9 passed, 1240 filtered; `cargo_exit: 0` |
| `python3 tools/horizon.py build` (fast) | `cargo_exit: 0`, 0 warnings |
| `cargo-horizon-mod horizon-mod build` in `content/` | rebuilt `.hmod` byte-identical to the delivered file |
| `python3 tools/package.py` | `wstweaks.hnmod` 17,254 B, SHA-256 `25db76a2…0edfe`, 10 entries; reproduces the recorded bytes |
| `content/wstweaks.hmod` | 8,049 B, SHA-256 `6d10ecac…7c8d86`, 24 entries |
| `tools/e2e.sh` (default) | `PASS` + `EXIT:0` (`_shared/evidence/wstweaks/e2e-default.log`) |
| `NEGATIVE=1 tools/e2e.sh` | `FAIL: NEGATIVE: the Nether skeleton converted…` + `EXIT:1` (fail-capable) |
| `EMBEDDED=1 tools/e2e.sh` | `PASS` + `EXIT:0` (content from the bundle, no `--dev-mod`) |
| `EMBEDDED=1 NEGATIVE=1 tools/e2e.sh` | `FAIL` + `EXIT:1` |
| `python3 ports/tools/check-e2e-logs.py wstweaks --strict` | 5 logs, 0 missing/bad exit statuses, exit 0 |
| `python3 ports/tools/upstream_ready.py wstweaks` | READY (MIT), exit 0 |

The earlier "e2e blocked" state is resolved: both hypotheses in the brief (the
embedded content's load path, and a pin behaviour change) were tested and
refuted, and the red runs' only remaining variables were the harness's random
world and its nearest-skeleton target selection. `tools/e2e.sh` now seeds the
world, builds its own arena in both levels and targets the skeleton it just
summoned; the assertion is unchanged. The full measurement, the four legs and
the one gap it exposed (`blade_held_by` cannot fire at this pin) are in
[notes.md](notes.md), section "The blade-behead red runs (2026-11-10)".

All builds/tests/e2e went through `ports/tools/build-slot.sh` with
`CARGO_INCREMENTAL=0`, no bare `cargo`, no `--target-dir` and no private target
dir. The e2e legs ran in one lease on a fast binary built from these sources,
against a scratch `HORIZON_HOME`; no player data was touched.

## 0.2.8 blade fireworks labelling at Horizon 11cd443 (supersedes the sections below)

Pin Horizon `11cd4438f756aa5ed1fb90802dfde0cf7a9e38be` + mixins
`e59da9094f0c2fdda6c627fe9eff22dec6a906f0`. Archive `wstweaks.hmod` 38,915 B,
sha256 `4eba28af30446abc4e73d2c19bc41be454ea1357e4310f31f8a5ddc53c23314e`,
built twice byte-identical, no packed `Cargo.lock`. The Immolation Blade's
beheading hit is now dealt as upstream deals it: health set to 1, then a
labelled 150-damage `minecraft:fireworks` hit with a plain source
(`ImmolationBladeItem.java:23-24`; the skull rule keys on that label,
`WSTLootModifier.java:34`), through `EntityRef::hurt` at this pin. The
marked `kill_mob` path remains only as the fallback when the labelled hurt
is refused.

| Check | Result |
|---|---|
| `cargo test --offline` | 23 passed (`bladefireworks-11cd443/sdk-test-clippy.log`) |
| clippy `-D warnings` / fmt `--check` | clean, exit 0 (forwarded) |
| `cargo horizon-mod build` x2 | byte-identical, sha256 above (forwarded) |
| `cargo horizon-mod check` | exit 0, format native-1/11cd4438.../e59da909... |
| `fits --build 11cd4438...` | `11cd443 made for`, exit 0 |
| `verify-sdk-package.py wstweaks` | 1/1 exit 0 |
| e2e bladefireworks (ordinary 0 skulls, labelled blade kill exactly 1 parsed) | PASS + EXIT:0 |
| e2e bladefireworks no-mark diagnostic (mark removed; skull can only come via the fireworks loot rule) | PASS + EXIT:0, exactly 1 parsed |
| e2e default (recut, spawn-stage probe, alias, blade stats, exact-1 skull) | PASS + EXIT:0 |
| e2e allbiomes / deleteswords / configkeys / logsurface / control | PASS + EXIT:0 each |
| `SELFTEST=1` / `BLADEFIREWORKS_SELFTEST=1` / `LOGSURFACE_SELFTEST=1` | FAIL + EXIT:1 each (fail-capable) |
| `check-slice.py wstweaks --strict` | exit 0 |
| `check-e2e-logs.py wstweaks --strict` | exit 0 |

All logs under `ports/_shared/evidence/wstweaks/bladefireworks-11cd443/`
(including `gate.log`/`upstream.log` with the labelled-hurt surface
verdicts, and the forwarded exit-127 logs for the launcher build and the
first e2e attempt; those two steps ran scoped-local after the logged
forwarded failures). Headless runs: no screenshot/visual claim; all
assertions are parsed `ctl` replies.

## 0.2.7 build proof at Horizon 11cd443 (superseded by 0.2.8 above)

Pin Horizon `11cd4438f756aa5ed1fb90802dfde0cf7a9e38be` + mixins
`e59da9094f0c2fdda6c627fe9eff22dec6a906f0`. Archive `wstweaks.hmod` 37,996 B,
sha256 `d7ba56fc55b0ec1ecee25831e9af3a187e783c8cc0ae49f3dc57753352b8aeb3`,
built twice byte-identical, no packed `Cargo.lock`. This is the build-proof
refresh for the PR #1986 reviewer blocker: at tag `wstweaks-0.2.6` the receipt
pointed at notes/VALIDATION snapshots that ended at 0.2.5 / the retired pin
and never recorded the 0.2.6 digest or a ladder at 11cd443. Publisher
mechanics (var/autopilot/publish.py): the tag snapshot carries `src/`,
`assets/`, `data/`, `tools/`, `Cargo.toml`, `horizon-mod.toml`, `README.md`,
`LICENSE*`, `notes.md` and this file, while `RECEIPT.md` is generated at
publish time from the archive's own manifest (its sha256 and pins), so the
proof payload the receipt points at is exactly these two documents. Package
diff against 0.2.6 (entry-by-entry sha comparison of both archives, 38
entries each): only `horizon-mod.toml` and `Cargo.toml` differ, by the
version line 0.2.6 to 0.2.7; no `src/`, `assets/` or `data/` byte changed.

| Check | Result |
|---|---|
| `cargo test --offline` | 22 passed (`buildproof-11cd443/sdk-clippy-test.log`) |
| clippy `-D warnings` / fmt `--check` | clean, exit 0 (forwarded) |
| `cargo horizon-mod build` x2 | byte-identical, sha256 above (forwarded) |
| `cargo horizon-mod check` | exit 0, format native-1/11cd4438.../e59da909... |
| `fits --build 11cd4438...` | `11cd443 made for`, exit 0 |
| `verify-sdk-package.py wstweaks` | 1/1 exit 0, tests 22 passed |
| e2e default (recut, spawn-stage probe, alias) | PASS + EXIT:0 |
| e2e allbiomes (dark converted/kept/key-off/bright) | PASS + EXIT:0 |
| e2e deleteswords (bow stacks 1 at false, 0 at true) | PASS + EXIT:0 |
| e2e configkeys (max_damage 50 on all three ids) | PASS + EXIT:0 |
| e2e logsurface (DIAG boot load + re-read lines) | PASS + EXIT:0 |
| `SELFTEST=1` / `LOGSURFACE_SELFTEST=1` | FAIL + EXIT:1 each (fail-capable) |
| CONTROL (no package) | PASS + EXIT:0 (refuses wstweaks ids) |
| `check-slice.py wstweaks --strict` | exit 0 |
| `check-e2e-logs.py wstweaks --strict` | exit 0 |

All logs under `ports/_shared/evidence/wstweaks/buildproof-11cd443/`
(including `gate.log` with the publisher mechanics and the package diff).
Headless runs: no screenshot/visual claim; all assertions are parsed `ctl`
replies. The first allbiomes attempt missed its bright-phase token (empty
chat reply at the query point); the genuine re-run on the same bytes is the
recorded `e2e-allbiomes.log`, PASS + EXIT:0.

## 0.2.6 at Horizon 11cd443 (history; superseded by 0.2.7 above)

Pin Horizon `11cd4438f756aa5ed1fb90802dfde0cf7a9e38be` + mixins
`e59da9094f0c2fdda6c627fe9eff22dec6a906f0`. Archive `wstweaks.hmod` 37,996 B,
sha256 `eaf9d34e64b5d6fda9b7c91bac479b0f848d9c0c4f87e8c89c47d5e46f8cefb1`,
built twice byte-identical, no packed `Cargo.lock`.

| Check | Result |
|---|---|
| `cargo test --offline` | 22 passed (`evidence/wstweaks/logsurface-11cd443/sdk-test.log`) |
| clippy `-D warnings` / fmt | clean (`sdk-build-check-fits.log`) |
| `cargo horizon-mod check` | exit 0 (`sdk-build-check-fits.log`) |
| `fits --build 11cd4438...` | `11cd443 made for`, exit 0 |
| `verify-sdk-package.py wstweaks` | 1/1 exit 0 |
| e2e default (recut, spawn-stage probe, alias) | PASS + EXIT:0 |
| e2e allbiomes (dark converted/kept/key-off/bright) | PASS + EXIT:0 |
| e2e deleteswords (bow stacks 1 at false, 0 at true) | PASS + EXIT:0 |
| e2e configkeys | PASS + EXIT:0 |
| e2e logsurface (DIAG boot load + re-read lines) | PASS + EXIT:0 |
| `SELFTEST` / `ALIAS_SELFTEST` / `CONFIG_SELFTEST` / `DELETE_SELFTEST` / `ALLBIOMES_SELFTEST` / `LOGSURFACE_SELFTEST` | FAIL + EXIT:1 each (fail-capable) |
| CONTROL (no package) | PASS + EXIT:0 (refuses wstweaks ids) |
| `check-slice.py wstweaks --strict` | exit 0 |
| `check-e2e-logs.py wstweaks --strict` | 45 logs ok, exit 0 |

All logs under `ports/_shared/evidence/wstweaks/logsurface-11cd443/` (and
`allbiomes-11cd443/` for the Convert All Biomes slice). The 2026-11-10 table
above describes the retired `1d63e0a` pin validation and is kept as history.
