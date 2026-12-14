// Wither Skeleton Tweaks for Horizon — the logic engine (pure, no game access).
//
// Ported from Wither Skeleton Tweaks (mod id `wstweaks`, MIT) for Minecraft
// 1.21.1 NeoForge. Local-only port, never published without approval.
//
// Behaviour, from the mod's public documentation and upstream source:
// 1. A wither skeleton that does not drop a Wither Skeleton Skull drops a
//    Wither Skull Fragment instead (`wstweaks:fragment`), gated by
//    `Shard Drop Chance` (default 1.0).
// 2. Any skeleton or stray that spawns in the Nether becomes a wither
//    skeleton (upstream also gives it a fresh bow; the pin has no mob
//    equipment write, so the replacement spawns bare — see the port notes).
// 3. Stone swords and bows are removed from the drops of all skeleton-based
//    creatures (skeletons, wither skeletons, strays, bogged), damaged or not.
// 4. The Immolation Blade ignites its target for 150 seconds and beheads the
//    skeleton family, guaranteeing a skull.
//
// This file is pure logic so it compiles and unit-tests as the crate's
// standalone library. The game-side glue lives in the bundle's support
// module; hook helpers stay single-function adapters.

pub const SKELETON: &str = "minecraft:skeleton";
pub const WITHER_SKELETON: &str = "minecraft:wither_skeleton";
pub const STRAY: &str = "minecraft:stray";
pub const BOGGED: &str = "minecraft:bogged";

pub const NETHER: &str = "minecraft:the_nether";

pub const STONE_SWORD: &str = "minecraft:stone_sword";
pub const BOW: &str = "minecraft:bow";
pub const WITHER_SKULL: &str = "minecraft:wither_skeleton_skull";

/// The item added by the mod (content carry: registered by the `.hmod`).
pub const SKULL_FRAGMENT: &str = "wstweaks:fragment";

/// One dropped stack, as the engine sees it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Drop {
    pub item: String,
    pub count: u32,
    /// Damage value of the stack (0 = undamaged).
    pub damage: u32,
}

#[cfg(test)]
impl Drop {
    pub fn new(item: &str, count: u32, damage: u32) -> Self {
        Drop {
            item: item.to_owned(),
            count,
            damage,
        }
    }
}

/// The skeleton family whose drops the mod cleans.
pub fn is_skeleton_family(kind: &str) -> bool {
    matches!(kind, SKELETON | WITHER_SKELETON | STRAY | BOGGED)
}

/// The mob a spawn converts to, if any: skeletons and strays spawning in the
/// Nether become wither skeletons. Bogged and wither skeletons are excluded
/// (they are not `Skeleton` subclasses upstream).
pub fn conversion_target(dimension: &str, kind: &str) -> Option<&'static str> {
    (dimension == NETHER && matches!(kind, SKELETON | STRAY)).then_some(WITHER_SKELETON)
}

/// `All Biomes Chance`, default 0.15 (`WSTConfig.java:20`, range 0..1).
pub const ALL_BIOMES_CHANCE: f32 = 0.15;

/// Upstream converts outside the Nether only below this raw brightness
/// (`WSTEvents.java:27`): raw brightness `< 9` converts, `>= 9` never does.
pub const ALL_BIOMES_BRIGHTNESS_LIMIT: i32 = 9;

/// Raw brightness at zero sky darkening (`getRawBrightness(pos, 0)`,
/// `WSTEvents.java:27`): the brighter of the block and sky light layers.
pub fn raw_brightness(block_light: i32, sky_light: i32) -> i32 {
    block_light.max(sky_light)
}

/// Whether an all-biomes roll passes `chance`. Upstream uses a strict `<`
/// (`WSTEvents.java:27`), unlike the shard roll's `<=`: chance 0 never
/// passes, and chance 1 passes every roll in `[0, 1)`.
pub fn all_biomes_roll_passes(chance: f32, roll: f32) -> bool {
    roll < chance
}

/// The mob a spawn converts to under the full upstream gate
/// (`WSTEvents.java:27`): `dimension == NETHER || (convert_all_biomes &&
/// raw < 9 && roll < chance)`, for skeletons and strays only — so with
/// `Convert All Biomes` on, the dimension check is skipped and any biome
/// (Overworld and End included) converts in the dark at a passing roll.
/// `raw_brightness` is the combined light at the spawn (`None` when the
/// position could not be read) and `roll` the drawn chance roll (`None`
/// when none was drawn); the Nether branch needs neither, exactly as
/// upstream's `||` short-circuits there.
pub fn conversion_target_gated(
    dimension: &str,
    kind: &str,
    convert_all_biomes: bool,
    raw_brightness: Option<i32>,
    chance: f32,
    roll: Option<f32>,
) -> Option<&'static str> {
    if !matches!(kind, SKELETON | STRAY) {
        return None;
    }
    if dimension == NETHER {
        return Some(WITHER_SKELETON);
    }
    if convert_all_biomes
        && raw_brightness.is_some_and(|raw| raw < ALL_BIOMES_BRIGHTNESS_LIMIT)
        && roll.is_some_and(|roll| all_biomes_roll_passes(chance, roll))
    {
        Some(WITHER_SKELETON)
    } else {
        None
    }
}

/// A stone sword or bow dropped by a skeleton-family mob: removed, damaged or
/// not (upstream has no damage predicate).
pub fn is_cleaned_drop(kind: &str, drop: &Drop) -> bool {
    is_skeleton_family(kind) && (drop.item == STONE_SWORD || drop.item == BOW)
}

/// Whether a drop is deleted on death: upstream removes the cleaned drops
/// only when `Delete Swords` is on (`WSTConfig.java:21`, default true;
/// `WSTEvents.java:52-56`). With it off, a skeleton-family mob keeps its
/// stone sword or bow in its drops, exactly as a non-skeleton mob does.
pub fn is_deleted_drop(kind: &str, drop: &Drop, delete_swords: bool) -> bool {
    delete_swords && is_cleaned_drop(kind, drop)
}

/// Removes the cleaned drops in place; returns how many were removed.
#[cfg(test)]
pub fn clean_drops(kind: &str, drops: &mut Vec<Drop>) -> usize {
    if !is_skeleton_family(kind) {
        return 0;
    }
    let before = drops.len();
    drops.retain(|drop| !is_cleaned_drop(kind, drop));
    before - drops.len()
}

/// A wither skeleton dropped no skull: the fragment replaces it (the glue
/// adds it only when the content item is registered). `fragment_for` adds the
/// `Shard Drop Chance` roll on top.
pub fn needs_fragment(kind: &str, drops: &[Drop]) -> bool {
    kind == WITHER_SKELETON && !drops.iter().any(|drop| drop.item == WITHER_SKULL)
}

/// The Immolation Blade item carried as content (`WSTObjects.java:16`).
pub const IMMOLATION_BLADE: &str = "wstweaks:immolation_blade";

/// The blade's old ids, registered upstream as aliases of the one blade item
/// (`WitherSkeletonTweaks.java:37-38`); the content format has no alias, so the
/// port declares each as its own item with the blade's components.
pub const BLAZE_BLADE: &str = "wstweaks:blaze_blade";
pub const LAVA_BLADE: &str = "wstweaks:lava_blade";

/// Every content id that is the Immolation Blade: the canonical id and its two
/// alias ids, in that order.
pub const BLADE_ITEM_IDS: [&str; 3] = [IMMOLATION_BLADE, BLAZE_BLADE, LAVA_BLADE];

/// Whether `id` names the blade under any of its three ids.
pub fn is_blade_item(id: &str) -> bool {
    BLADE_ITEM_IDS.contains(&id)
}

/// The blade's configurable stats (upstream's `blades` config section,
/// `WSTConfig.java:23-25`): `Durability` (default 4096, range 1..=65536),
/// `Attack Damage` (default 11, range 1..=4096; a modifier, so the real
/// damage is always 1 higher) and `Attack Speed` (default -2, range
/// -4096..=4096; a modifier). Upstream marks all three `[Requires Restart]`.
///
/// These are read at the load boundary, not from `config/wstweaks.toml`:
/// the game asks each mod to modify the blade's default components once per
/// item after registries freeze and before the defaults are published
/// (upstream writes them into the blade's tier at construction,
/// `WitherSkeletonTweaks.java:29`), so the values arrive as the load's
/// captured settings (`DataLoadContext::setting`) and a later config-file
/// edit cannot replay the event.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct BladeStats {
    /// `Durability`: the blade stack's `minecraft:max_damage`.
    pub durability: u32,
    /// `Attack Damage`: the `minecraft:attack_damage` modifier amount.
    pub attack_damage: f32,
    /// `Attack Speed`: the `minecraft:attack_speed` modifier amount.
    pub attack_speed: f32,
}

impl Default for BladeStats {
    fn default() -> Self {
        BladeStats {
            durability: 4096,
            attack_damage: 11.0,
            attack_speed: -2.0,
        }
    }
}

/// The configured blade stats from the load's captured settings, one raw
/// value per key (`durability`, `attack_damage`, `attack_speed`). An absent,
/// non-numeric, non-finite or out-of-range value keeps that key's upstream
/// default; the other keys are unaffected.
pub fn blade_stats_from_settings(
    durability: Option<&str>,
    attack_damage: Option<&str>,
    attack_speed: Option<&str>,
) -> BladeStats {
    let mut stats = BladeStats::default();
    if let Some(value) = durability
        && let Ok(value) = value.trim().parse::<i64>()
        && (1..=65536).contains(&value)
    {
        stats.durability = value as u32;
    }
    if let Some(value) = attack_damage
        && let Ok(value) = value.trim().parse::<f32>()
        && value.is_finite()
        && (1.0..=4096.0).contains(&value)
    {
        stats.attack_damage = value;
    }
    if let Some(value) = attack_speed
        && let Ok(value) = value.trim().parse::<f32>()
        && value.is_finite()
        && (-4096.0..=4096.0).contains(&value)
    {
        stats.attack_speed = value;
    }
    stats
}

/// The stats applied to `id`, or `None` when it is not one of the three
/// blade ids: the configured keys cover every blade id and nothing else.
pub fn blade_stats_for(id: &str, stats: BladeStats) -> Option<BladeStats> {
    is_blade_item(id).then_some(stats)
}

/// The bow a converted skeleton is given (`Give Bows`).
pub const CONVERSION_BOW: &str = "minecraft:bow";

/// The skull a blade kill guarantees on a normal skeleton-family mob
/// (`WSTLootModifier.java:38-40`).
pub const SKELETON_SKULL: &str = "minecraft:skeleton_skull";

/// Upstream defaults: `Shard Drop Chance` (`WSTConfig.java:18`) and the
/// blade's 150-second ignite (`ImmolationBladeItem.java:20`). The blade's tier
/// stats are carried as content components (`content/data/wstweaks/horizon/
/// item/immolation_blade.json`).
pub const SHARD_DROP_CHANCE: f32 = 1.0;
pub const BLADE_FIRE_SECONDS: u32 = 150;

/// The damage type of the blade's beheading hit (`DamageTypes.FIREWORKS`,
/// `ImmolationBladeItem.java:24`): the label upstream's loot modifier keys
/// the guaranteed skull on (`WSTLootModifier.java:34`).
pub const FIREWORKS: &str = "minecraft:fireworks";

/// The beheading hit's amount (`ImmolationBladeItem.java:24`): dealt after
/// the target is set to 1 health, so it is lethal however armor absorbs it.
pub const BLADE_BEHEAD_DAMAGE: f32 = 150.0;

/// The port's config surface (`config/wstweaks.toml`).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Config {
    /// `Shard Drop Chance`, 0..=1.
    pub shard_drop_chance: f32,
    /// `Give Bows`, default true: a converted skeleton gets a fresh bow in its
    /// main hand (`WSTEvents.java:39-42`).
    pub give_bows: bool,
    /// `Delete Swords`, default true: stone swords and bows are removed from
    /// skeleton-family drops on death (`WSTEvents.java:52-56`).
    pub delete_swords: bool,
    /// `Convert All Biomes`, default false: skeletons and strays convert in
    /// every biome, not only the Nether (`WSTConfig.java:19`).
    pub convert_all_biomes: bool,
    /// `All Biomes Chance`, 0..=1, default 0.15 when the key is on
    /// (`WSTConfig.java:20`).
    pub all_biomes_chance: f32,
}

impl Default for Config {
    fn default() -> Self {
        Config {
            shard_drop_chance: SHARD_DROP_CHANCE,
            give_bows: true,
            delete_swords: true,
            convert_all_biomes: false,
            all_biomes_chance: ALL_BIOMES_CHANCE,
        }
    }
}

/// Parses `shard_drop_chance = <0..1>` from the config text. Unknown keys,
/// comments and invalid values are ignored; the chance is clamped.
pub fn parse_config(text: &str) -> Config {
    let mut config = Config::default();
    for line in text.lines() {
        let line = line.split('#').next().unwrap_or_default().trim();
        let Some((key, value)) = line.split_once('=') else {
            continue;
        };
        if key.trim() == "give_bows" {
            match value.trim() {
                "true" => config.give_bows = true,
                "false" => config.give_bows = false,
                _ => {}
            }
            continue;
        }
        if key.trim() == "delete_swords" {
            match value.trim() {
                "true" => config.delete_swords = true,
                "false" => config.delete_swords = false,
                _ => {}
            }
            continue;
        }
        if key.trim() == "convert_all_biomes" {
            match value.trim() {
                "true" => config.convert_all_biomes = true,
                "false" => config.convert_all_biomes = false,
                _ => {}
            }
            continue;
        }
        if key.trim() == "all_biomes_chance" {
            if let Ok(value) = value.trim().parse::<f32>()
                && value.is_finite()
            {
                config.all_biomes_chance = value.clamp(0.0, 1.0);
            }
            continue;
        }
        if key.trim() != "shard_drop_chance" {
            continue;
        }
        let Ok(value) = value.trim().parse::<f32>() else {
            continue;
        };
        if value.is_finite() {
            config.shard_drop_chance = value.clamp(0.0, 1.0);
        }
    }
    config
}

/// The config text written when the file is absent.
pub fn format_config(config: &Config) -> String {
    format!(
        "# Wither Skeleton Tweaks (Horizon port)\n\
         # The chance a wither skeleton without a skull drops a fragment (0..1).\n\
         shard_drop_chance = {}\n\
         # Give a converted skeleton a fresh bow (upstream's Give Bows).\n\
         give_bows = {}\n\
         # Remove stone swords and bows from skeleton-family drops (upstream's Delete Swords).\n\
         delete_swords = {}\n\
         # Convert skeletons in all biomes, not just the Nether (upstream's Convert All Biomes).\n\
         convert_all_biomes = {}\n\
         # Chance a dark skeleton converts when Convert All Biomes is on (0..1).\n\
         all_biomes_chance = {}\n",
        config.shard_drop_chance,
        config.give_bows,
        config.delete_swords,
        config.convert_all_biomes,
        config.all_biomes_chance
    )
}

/// The resolved config values one diagnostic line names: every key in
/// `config/wstweaks.toml`, so an operator reading the game log sees the values
/// in force without opening the file.
fn config_values(config: &Config) -> String {
    format!(
        "shard_drop_chance={}, give_bows={}, delete_swords={}, \
         convert_all_biomes={}, all_biomes_chance={}",
        config.shard_drop_chance,
        config.give_bows,
        config.delete_swords,
        config.convert_all_biomes,
        config.all_biomes_chance
    )
}

/// The diagnostic for the config read `config_loading` hands over: the file
/// and every value it resolved to. The host's `console_log` prefixes the line
/// with `[wstweaks] `, so the line itself starts at `config`.
pub fn config_load_line(file: &str, config: &Config) -> String {
    format!("config {file} loaded ({})", config_values(config))
}

/// The diagnostic for a mid-session re-read of the config file: the same
/// shape as [`config_load_line`] with the values now in force.
pub fn config_reload_line(file: &str, config: &Config) -> String {
    format!("config {file} re-read ({})", config_values(config))
}

/// Whether observing `current_millis` after `previous_millis` should log a
/// re-read: only an actual change after the first sync. The first look after
/// a load syncs `None -> Some` silently (that is the load itself, already
/// logged), and an unchanged mtime is the per-event look that must stay
/// silent, so a death or spawn with no edit never logs.
pub fn should_log_config_re_read(
    previous_millis: Option<u64>,
    current_millis: Option<u64>,
) -> bool {
    previous_millis.is_some() && previous_millis != current_millis
}

/// Whether a roll in `[0, 1)` passes `chance`. Upstream uses `<=`
/// (`WSTLootModifier.java:45`), so a roll of exactly 0 passes chance 0.
pub fn shard_roll_passes(chance: f32, roll: f32) -> bool {
    roll <= chance
}

/// The fragment is added when a wither skeleton has no skull and the roll
/// passes `chance`.
pub fn fragment_for(kind: &str, drops: &[Drop], chance: f32, roll: f32) -> bool {
    needs_fragment(kind, drops) && shard_roll_passes(chance, roll)
}

/// What a blade hit does beyond the sword's own damage.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct BladeHit {
    /// How long the target burns.
    pub fire_ticks: u32,
    /// Whether the hit is lethal and guarantees a skull.
    pub behead: bool,
    /// The labelled lethal hit dealt after the target is set to 1 health:
    /// `(damage_type, amount)` — upstream's plain `minecraft:fireworks`
    /// source for 150 (`ImmolationBladeItem.java:23-24`). `None` when the
    /// hit does not behead, so no labelled hit is dealt at all.
    pub lethal_damage: Option<(&'static str, f32)>,
}

/// A blade hit ignites every mob; the skeleton family is also beheaded
/// (`ImmolationBladeItem.java:19-32`).
pub fn blade_hit(kind: &str) -> BladeHit {
    let behead = is_skeleton_family(kind);
    BladeHit {
        fire_ticks: BLADE_FIRE_SECONDS * 20,
        behead,
        lethal_damage: behead.then_some((FIREWORKS, BLADE_BEHEAD_DAMAGE)),
    }
}

/// The skull a blade kill guarantees, if the target is skeleton family.
pub fn guaranteed_skull(kind: &str) -> Option<&'static str> {
    match kind {
        WITHER_SKELETON => Some(WITHER_SKULL),
        SKELETON | STRAY | BOGGED => Some(SKELETON_SKULL),
        _ => None,
    }
}

/// Upstream's post-kill shove from three random samples in `[0, 1)`
/// (`ImmolationBladeItem.java:30-31`).
pub fn blade_shove(rx: f64, ry: f64, rz: f64) -> [f64; 3] {
    [2.0 - rx * 4.0, ry * 4.0, 2.0 - rz * 4.0]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nether_skeletons_and_strays_convert_but_nothing_else_does() {
        assert_eq!(conversion_target(NETHER, SKELETON), Some(WITHER_SKELETON));
        // Upstream converts `instanceof Skeleton`, which includes strays.
        assert_eq!(conversion_target(NETHER, STRAY), Some(WITHER_SKELETON));
        assert_eq!(conversion_target(NETHER, "minecraft:zombie"), None);
        assert_eq!(conversion_target(NETHER, WITHER_SKELETON), None);
        assert_eq!(conversion_target(NETHER, BOGGED), None);
        assert_eq!(conversion_target("minecraft:overworld", SKELETON), None);
        assert_eq!(conversion_target("minecraft:the_end", SKELETON), None);
        assert_eq!(conversion_target("minecraft:overworld", STRAY), None);
    }

    #[test]
    fn skeleton_weapons_are_cleaned_whether_damaged_or_not() {
        let damaged_sword = Drop::new(STONE_SWORD, 1, 37);
        let fresh_sword = Drop::new(STONE_SWORD, 1, 0);
        let damaged_bow = Drop::new(BOW, 1, 12);
        let fresh_bow = Drop::new(BOW, 1, 0);
        for kind in [SKELETON, WITHER_SKELETON, STRAY, BOGGED] {
            assert!(is_cleaned_drop(kind, &damaged_sword), "{kind}");
            assert!(is_cleaned_drop(kind, &fresh_sword), "{kind}");
            assert!(is_cleaned_drop(kind, &damaged_bow), "{kind}");
            assert!(is_cleaned_drop(kind, &fresh_bow), "{kind}");
            // Only stone swords and bows: other items are untouched.
            assert!(!is_cleaned_drop(kind, &Drop::new("minecraft:bone", 1, 0)));
            assert!(!is_cleaned_drop(
                kind,
                &Drop::new("minecraft:iron_sword", 1, 0)
            ));
        }
        // Other mobs keep their drops.
        assert!(!is_cleaned_drop("minecraft:zombie", &damaged_sword));
        assert!(!is_cleaned_drop("minecraft:zombie", &fresh_bow));
    }

    #[test]
    fn clean_drops_counts_and_keeps_other_items() {
        let mut drops = vec![
            Drop::new(STONE_SWORD, 1, 40),
            Drop::new(STONE_SWORD, 1, 0),
            Drop::new(BOW, 1, 5),
            Drop::new(BOW, 1, 0),
            Drop::new("minecraft:bone", 2, 0),
            Drop::new(WITHER_SKULL, 1, 0),
        ];
        assert_eq!(clean_drops(WITHER_SKELETON, &mut drops), 4);
        assert_eq!(
            drops,
            vec![
                Drop::new("minecraft:bone", 2, 0),
                Drop::new(WITHER_SKULL, 1, 0),
            ]
        );
    }

    #[test]
    fn a_non_skeleton_drop_list_is_untouched() {
        let mut drops = vec![Drop::new(BOW, 1, 0), Drop::new(STONE_SWORD, 1, 9)];
        assert_eq!(clean_drops("minecraft:zombie", &mut drops), 0);
        assert_eq!(
            drops,
            vec![Drop::new(BOW, 1, 0), Drop::new(STONE_SWORD, 1, 9)]
        );
    }

    #[test]
    fn fragment_fills_a_missing_skull() {
        // Upstream item id (`WSTObjects.java:14`), not the old port name.
        assert_eq!(SKULL_FRAGMENT, "wstweaks:fragment");
        let no_skull = vec![Drop::new("minecraft:coal", 1, 0)];
        assert!(needs_fragment(WITHER_SKELETON, &no_skull));
        let with_skull = vec![Drop::new(WITHER_SKULL, 1, 0)];
        assert!(!needs_fragment(WITHER_SKELETON, &with_skull));
        // Only wither skeletons: a normal skeleton's missing skull is not ours.
        assert!(!needs_fragment(SKELETON, &no_skull));
        assert!(!needs_fragment(STRAY, &no_skull));
    }

    #[test]
    fn shard_chance_gates_the_fragment() {
        let no_skull = vec![Drop::new("minecraft:coal", 1, 0)];
        // Default chance: a roll anywhere passes.
        assert!(fragment_for(
            WITHER_SKELETON,
            &no_skull,
            SHARD_DROP_CHANCE,
            0.999
        ));
        // A roll at or below the chance passes; above it does not (`<=`).
        assert!(fragment_for(WITHER_SKELETON, &no_skull, 0.5, 0.5));
        assert!(!fragment_for(WITHER_SKELETON, &no_skull, 0.5, 0.500_001));
        // Chance 0 still passes a roll of exactly 0 (upstream's `<=` quirk).
        assert!(fragment_for(WITHER_SKELETON, &no_skull, 0.0, 0.0));
        assert!(!fragment_for(WITHER_SKELETON, &no_skull, 0.0, 0.001));
        // A skull in the loot suppresses the fragment at any chance.
        let with_skull = vec![Drop::new(WITHER_SKULL, 1, 0)];
        assert!(!fragment_for(WITHER_SKELETON, &with_skull, 1.0, 0.0));
        // Only wither skeletons.
        assert!(!fragment_for(SKELETON, &no_skull, 1.0, 0.0));
        assert!(!fragment_for(STRAY, &no_skull, 1.0, 0.0));
    }

    #[test]
    fn config_parses_the_shard_chance_and_clamps_it() {
        assert_eq!(parse_config("").shard_drop_chance, SHARD_DROP_CHANCE);
        assert_eq!(
            parse_config("# a comment\nshard_drop_chance = 0.25\n").shard_drop_chance,
            0.25
        );
        assert_eq!(
            parse_config("shard_drop_chance = 0.0").shard_drop_chance,
            0.0
        );
        assert_eq!(
            parse_config("shard_drop_chance = 2.0").shard_drop_chance,
            1.0
        );
        assert_eq!(
            parse_config("shard_drop_chance = -3").shard_drop_chance,
            0.0
        );
        assert_eq!(
            parse_config("shard_drop_chance = nope").shard_drop_chance,
            SHARD_DROP_CHANCE
        );
        assert!(Config::default().give_bows);
        assert!(parse_config("").give_bows);
        assert!(!parse_config("give_bows = false").give_bows);
        assert!(parse_config("give_bows = true").give_bows);
        assert!(parse_config("give_bows = maybe").give_bows);
        assert!(parse_config(&format_config(&Config::default())).give_bows);
        assert!(
            !parse_config(&format_config(&Config {
                give_bows: false,
                ..Config::default()
            }))
            .give_bows
        );
        assert_eq!(
            parse_config("unknown = 1").shard_drop_chance,
            SHARD_DROP_CHANCE
        );
        let config = Config {
            shard_drop_chance: 0.35,
            give_bows: false,
            delete_swords: false,
            ..Config::default()
        };
        assert_eq!(parse_config(&format_config(&config)), config);
    }

    #[test]
    fn a_blade_hit_ignites_every_mob_and_beheads_the_skeleton_family() {
        for kind in [SKELETON, WITHER_SKELETON, STRAY, BOGGED] {
            let hit = blade_hit(kind);
            assert_eq!(hit.fire_ticks, BLADE_FIRE_SECONDS * 20, "{kind}");
            assert!(hit.behead, "{kind}");
        }
        let zombie = blade_hit("minecraft:zombie");
        assert_eq!(zombie.fire_ticks, 3000);
        assert!(!zombie.behead);
        assert_eq!(guaranteed_skull(WITHER_SKELETON), Some(WITHER_SKULL));
        assert_eq!(guaranteed_skull(SKELETON), Some(SKELETON_SKULL));
        assert_eq!(guaranteed_skull(STRAY), Some(SKELETON_SKULL));
        assert_eq!(guaranteed_skull(BOGGED), Some(SKELETON_SKULL));
        assert_eq!(guaranteed_skull("minecraft:zombie"), None);
    }

    #[test]
    fn a_blade_hit_on_the_skeleton_family_is_the_labelled_fireworks_kill() {
        // Upstream (`ImmolationBladeItem.java:23-24`): the target is set to
        // 1 health, then dealt a 150-damage `minecraft:fireworks` hit — the
        // label `WSTLootModifier.java:34` keys the guaranteed skull on.
        assert_eq!(FIREWORKS, "minecraft:fireworks");
        assert_eq!(BLADE_BEHEAD_DAMAGE, 150.0);
        for kind in [SKELETON, WITHER_SKELETON, STRAY, BOGGED] {
            let hit = blade_hit(kind);
            assert_eq!(
                hit.lethal_damage,
                Some((FIREWORKS, BLADE_BEHEAD_DAMAGE)),
                "{kind}"
            );
            // From the 1 health upstream sets first, the labelled hit kills.
            let (_, amount) = hit.lethal_damage.expect("skeleton family beheads");
            assert!(amount > 1.0, "{kind}: {amount}");
            // And the skull that kill guarantees is the family skull.
            assert!(guaranteed_skull(kind).is_some(), "{kind}");
        }
        // A non-skeleton mob is ignited but never beheaded: no labelled hit.
        assert_eq!(blade_hit("minecraft:zombie").lethal_damage, None);
        assert_eq!(blade_hit("minecraft:iron_golem").lethal_damage, None);
    }

    #[test]
    fn blade_alias_census_lists_all_three_ids_and_nothing_else() {
        // Upstream registers `blaze_blade`/`lava_blade` as registry aliases of the
        // one blade item (`WitherSkeletonTweaks.java:37-38`); the port's census is
        // the three content ids that share the blade's components and Part.
        assert_eq!(
            BLADE_ITEM_IDS,
            [
                "wstweaks:immolation_blade",
                "wstweaks:blaze_blade",
                "wstweaks:lava_blade"
            ]
        );
        for id in BLADE_ITEM_IDS {
            assert!(is_blade_item(id), "{id}");
        }
        assert_eq!(BLAZE_BLADE, "wstweaks:blaze_blade");
        assert_eq!(LAVA_BLADE, "wstweaks:lava_blade");
        assert!(!is_blade_item(SKULL_FRAGMENT));
        assert!(!is_blade_item(STONE_SWORD));
        assert!(!is_blade_item(""));
    }

    #[test]
    fn blade_stats_default_to_the_upstream_values() {
        // `WSTConfig.java:23-25`: Durability 4096 (1..=65536), Attack Damage
        // 11 (1..=4096), Attack Speed -2 (-4096..=4096).
        let stats = BladeStats::default();
        assert_eq!(stats.durability, 4096);
        assert_eq!(stats.attack_damage, 11.0);
        assert_eq!(stats.attack_speed, -2.0);
        assert_eq!(
            blade_stats_from_settings(None, None, None),
            BladeStats::default()
        );
    }

    #[test]
    fn blade_stats_read_the_three_configured_values() {
        let stats = blade_stats_from_settings(Some("50"), Some("30.0"), Some("-3.5"));
        assert_eq!(stats.durability, 50);
        assert_eq!(stats.attack_damage, 30.0);
        assert_eq!(stats.attack_speed, -3.5);
        // Range edges are accepted.
        let edges = blade_stats_from_settings(Some("1"), Some("4096"), Some("4096"));
        assert_eq!(edges.durability, 1);
        assert_eq!(edges.attack_damage, 4096.0);
        assert_eq!(edges.attack_speed, 4096.0);
        let edges = blade_stats_from_settings(Some("65536"), Some("1"), Some("-4096"));
        assert_eq!(edges.durability, 65536);
        assert_eq!(edges.attack_speed, -4096.0);
    }

    #[test]
    fn blade_stats_refuse_out_of_range_or_invalid_values() {
        // Out-of-range, non-numeric and non-finite values keep the default,
        // the same refusal `SettingSpec::read` applies to a stored range.
        for bad in ["0", "65537", "-1", "nope", "NaN", "inf", ""] {
            assert_eq!(
                blade_stats_from_settings(Some(bad), None, None).durability,
                4096,
                "{bad:?}"
            );
        }
        for bad in ["0", "0.5", "4097", "nope"] {
            assert_eq!(
                blade_stats_from_settings(None, Some(bad), None).attack_damage,
                11.0,
                "{bad:?}"
            );
        }
        for bad in ["4097", "-4097", "nope"] {
            assert_eq!(
                blade_stats_from_settings(None, None, Some(bad)).attack_speed,
                -2.0,
                "{bad:?}"
            );
        }
    }

    #[test]
    fn blade_stats_apply_to_all_three_blade_ids_and_nothing_else() {
        let stats = blade_stats_from_settings(Some("50"), None, None);
        for id in BLADE_ITEM_IDS {
            assert_eq!(blade_stats_for(id, stats), Some(stats), "{id}");
        }
        assert_eq!(blade_stats_for(SKULL_FRAGMENT, stats), None);
        assert_eq!(blade_stats_for(STONE_SWORD, stats), None);
        assert_eq!(blade_stats_for("minecraft:iron_sword", stats), None);
        assert_eq!(blade_stats_for("", stats), None);
    }

    #[test]
    fn delete_swords_defaults_true_and_parses_like_give_bows() {
        // `Delete Swords` (`WSTConfig.java:21`, default true) follows the
        // `Give Bows` parse: an invalid value keeps the default.
        assert!(Config::default().delete_swords);
        assert!(parse_config("").delete_swords);
        assert!(!parse_config("delete_swords = false").delete_swords);
        assert!(parse_config("delete_swords = true").delete_swords);
        assert!(parse_config("delete_swords = maybe").delete_swords);
        assert!(parse_config(&format_config(&Config::default())).delete_swords);
        assert!(
            !parse_config(&format_config(&Config {
                delete_swords: false,
                ..Config::default()
            }))
            .delete_swords
        );
    }

    #[test]
    fn delete_swords_false_keeps_the_fresh_bow_and_true_deletes_it() {
        // Upstream gates the on-death removal on `Delete Swords`
        // (`WSTEvents.java:52-56`): false keeps the skeleton family's fresh
        // bow (and stone sword) in its drops; true deletes both.
        let fresh_bow = Drop::new(BOW, 1, 0);
        let fresh_sword = Drop::new(STONE_SWORD, 1, 0);
        for kind in [SKELETON, WITHER_SKELETON, STRAY, BOGGED] {
            assert!(is_deleted_drop(kind, &fresh_bow, true), "{kind}");
            assert!(is_deleted_drop(kind, &fresh_sword, true), "{kind}");
            assert!(!is_deleted_drop(kind, &fresh_bow, false), "{kind}");
            assert!(!is_deleted_drop(kind, &fresh_sword, false), "{kind}");
            assert!(!is_deleted_drop(
                kind,
                &Drop::new("minecraft:bone", 1, 0),
                true
            ));
        }
        // Other mobs keep their drops under either setting.
        assert!(!is_deleted_drop("minecraft:zombie", &fresh_bow, true));
        assert!(!is_deleted_drop("minecraft:zombie", &fresh_bow, false));
    }

    #[test]
    fn all_biomes_converts_only_dark_skeletons_at_passing_rolls() {
        // `Convert All Biomes` (`WSTConfig.java:19`, default false) and
        // `All Biomes Chance` (`:20`, default 0.15): upstream converts when
        // `dimension == NETHER || allBiomes && rawBrightness < 9 &&
        // roll < chance` (`WSTEvents.java:27`), with a strict `<` roll.
        let overworld = "minecraft:overworld";
        let end = "minecraft:the_end";
        // Dark + chance 1.0 converts (skeleton and stray), in any biome.
        assert_eq!(
            conversion_target_gated(overworld, SKELETON, true, Some(0), 1.0, Some(0.999)),
            Some(WITHER_SKELETON)
        );
        assert_eq!(
            conversion_target_gated(overworld, STRAY, true, Some(8), 1.0, Some(0.0)),
            Some(WITHER_SKELETON)
        );
        assert_eq!(
            conversion_target_gated(end, SKELETON, true, Some(0), 1.0, Some(0.5)),
            Some(WITHER_SKELETON)
        );
        // Chance 0.0 never converts: the roll is strict `<`, unlike the
        // shard roll's `<=` (`WSTEvents.java:27` vs `WSTLootModifier.java:45`).
        assert_eq!(
            conversion_target_gated(overworld, SKELETON, true, Some(0), 0.0, Some(0.0)),
            None
        );
        assert!(!all_biomes_roll_passes(0.0, 0.0));
        assert!(all_biomes_roll_passes(0.5, 0.499));
        assert!(!all_biomes_roll_passes(0.5, 0.5));
        // Bright (>= 9) never converts with the key on.
        assert_eq!(
            conversion_target_gated(overworld, SKELETON, true, Some(9), 1.0, Some(0.0)),
            None
        );
        assert_eq!(
            conversion_target_gated(overworld, SKELETON, true, Some(15), 1.0, Some(0.0)),
            None
        );
        // Key off = Nether-only, exactly as today, whatever the light/roll.
        assert_eq!(
            conversion_target_gated(overworld, SKELETON, false, Some(0), 1.0, Some(0.0)),
            None
        );
        assert_eq!(
            conversion_target_gated(NETHER, SKELETON, false, None, ALL_BIOMES_CHANCE, None),
            Some(WITHER_SKELETON)
        );
        assert_eq!(
            conversion_target_gated(NETHER, STRAY, false, None, ALL_BIOMES_CHANCE, None),
            Some(WITHER_SKELETON)
        );
        // No light read (unloaded) or no roll drawn: no all-biomes conversion.
        assert_eq!(
            conversion_target_gated(overworld, SKELETON, true, None, 1.0, Some(0.0)),
            None
        );
        assert_eq!(
            conversion_target_gated(overworld, SKELETON, true, Some(0), 1.0, None),
            None
        );
        // Only skeletons and strays convert, in any dimension.
        assert_eq!(
            conversion_target_gated(overworld, BOGGED, true, Some(0), 1.0, Some(0.0)),
            None
        );
        assert_eq!(
            conversion_target_gated(overworld, WITHER_SKELETON, true, Some(0), 1.0, Some(0.0)),
            None
        );
        assert_eq!(
            conversion_target_gated(overworld, "minecraft:zombie", true, Some(0), 1.0, Some(0.0)),
            None
        );
    }

    #[test]
    fn raw_brightness_is_the_brighter_layer() {
        // Upstream asks `getRawBrightness(pos, 0)` (`WSTEvents.java:27`):
        // the brighter of block light and sky light less 0 darkening.
        assert_eq!(raw_brightness(0, 0), 0);
        assert_eq!(raw_brightness(12, 3), 12);
        assert_eq!(raw_brightness(3, 12), 12);
        assert_eq!(raw_brightness(8, 8), 8);
        // Either layer at 9+ makes the spot too bright to convert.
        for (block, sky) in [(9, 0), (0, 9), (15, 0), (0, 15)] {
            assert_eq!(
                conversion_target_gated(
                    "minecraft:overworld",
                    SKELETON,
                    true,
                    Some(raw_brightness(block, sky)),
                    1.0,
                    Some(0.0),
                ),
                None,
                "block={block} sky={sky}"
            );
        }
    }

    #[test]
    fn convert_all_biomes_keys_parse_like_the_existing_ones() {
        // Defaults: `Convert All Biomes` false, `All Biomes Chance` 0.15
        // (`WSTConfig.java:19-20`).
        assert!(!Config::default().convert_all_biomes);
        assert_eq!(Config::default().all_biomes_chance, ALL_BIOMES_CHANCE);
        assert_eq!(ALL_BIOMES_CHANCE, 0.15);
        assert!(!parse_config("").convert_all_biomes);
        assert!(parse_config("convert_all_biomes = true").convert_all_biomes);
        assert!(!parse_config("convert_all_biomes = maybe").convert_all_biomes);
        assert_eq!(parse_config("").all_biomes_chance, 0.15);
        assert_eq!(
            parse_config("all_biomes_chance = 0.5").all_biomes_chance,
            0.5
        );
        assert_eq!(
            parse_config("all_biomes_chance = 0.0").all_biomes_chance,
            0.0
        );
        // Invalid values keep the default, as `shard_drop_chance` does;
        // finite out-of-range values clamp to 0..=1 (upstream range 0..1).
        assert_eq!(
            parse_config("all_biomes_chance = nope").all_biomes_chance,
            0.15
        );
        assert_eq!(
            parse_config("all_biomes_chance = 2.0").all_biomes_chance,
            1.0
        );
        assert_eq!(
            parse_config("all_biomes_chance = -1").all_biomes_chance,
            0.0
        );
        let config = Config {
            convert_all_biomes: true,
            all_biomes_chance: 0.75,
            ..Config::default()
        };
        assert_eq!(parse_config(&format_config(&config)), config);
        assert_eq!(
            parse_config(&format_config(&Config::default())),
            Config::default()
        );
    }

    #[test]
    fn config_load_line_names_the_file_and_every_value_in_force() {
        // The load line (host-prefixed `[wstweaks] ` by `console_log`) names the
        // file it read and the resolved value of every key, defaults included.
        assert_eq!(
            config_load_line("wstweaks.toml", &Config::default()),
            "config wstweaks.toml loaded (shard_drop_chance=1, give_bows=true, \
             delete_swords=true, convert_all_biomes=false, all_biomes_chance=0.15)"
        );
        let config = Config {
            shard_drop_chance: 0.25,
            give_bows: false,
            delete_swords: false,
            convert_all_biomes: true,
            all_biomes_chance: 0.5,
        };
        assert_eq!(
            config_load_line("wstweaks.toml", &config),
            "config wstweaks.toml loaded (shard_drop_chance=0.25, give_bows=false, \
             delete_swords=false, convert_all_biomes=true, all_biomes_chance=0.5)"
        );
    }

    #[test]
    fn config_reload_line_names_the_new_values_not_the_load_ones() {
        // A mid-session edit logs a re-read line with the values now in force,
        // in the same shape as the load line apart from the verb.
        let config = Config {
            shard_drop_chance: 0.5,
            ..Config::default()
        };
        let line = config_reload_line("wstweaks.toml", &config);
        assert_eq!(
            line,
            "config wstweaks.toml re-read (shard_drop_chance=0.5, give_bows=true, \
             delete_swords=true, convert_all_biomes=false, all_biomes_chance=0.15)"
        );
        assert_ne!(line, config_load_line("wstweaks.toml", &config));
    }

    #[test]
    fn only_a_changed_mtime_after_the_first_sync_logs_a_re_read() {
        // No spam: the first world-phase look after `config_loading` syncs the
        // mtime (None -> Some) silently, and an unchanged mtime never logs.
        assert!(!should_log_config_re_read(None, None));
        assert!(!should_log_config_re_read(None, Some(100)));
        assert!(!should_log_config_re_read(Some(100), Some(100)));
        // A changed mtime (an edit, or the file vanishing) logs exactly once --
        // the caller records the new mtime, so the next look is silent again.
        assert!(should_log_config_re_read(Some(100), Some(200)));
        assert!(should_log_config_re_read(Some(100), None));
    }

    #[test]
    fn the_blade_shove_matches_upstreams_random_push() {
        assert_eq!(blade_shove(0.0, 0.0, 0.0), [2.0, 0.0, 2.0]);
        assert_eq!(blade_shove(0.5, 0.5, 0.5), [0.0, 2.0, 0.0]);
        assert_eq!(blade_shove(1.0, 1.0, 1.0), [-2.0, 4.0, -2.0]);
    }
}
