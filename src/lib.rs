//! Wither Skeleton Tweaks for Horizon.
//!
//! Ported from Wither Skeleton Tweaks 10.1.1 (mod id `wstweaks`, MIT) for Minecraft Java
//! 1.21.1 NeoForge; `notes.md` records the behaviour, the gaps and the evidence, and
//! `ports/_shared/upstream/wstweaks/FINDINGS.md` the upstream comparison.
//!
//! The pure rules live in [`runtime`] and are unit-tested by `cargo test`; this file is the
//! glue only — the one `impl Hooks`, the Immolation Blade's [`ItemPart`] and the item keys
//! the rules compare. Five moments (six hook methods):
//!
//! - `register_configs` + `config_loading`: `config/wstweaks.toml` (`Shard Drop Chance`,
//!   `Give Bows`, `Delete Swords`, `Convert All Biomes`, `All Biomes Chance`), written with
//!   its defaults when it is missing; the read and each mtime re-read log one
//!   `[wstweaks]` line (the load line drains at `server_started`).
//! - `modify_default_components`: the blade stats (`Durability`, `Attack Damage`,
//!   `Attack Speed`) from the load's captured settings, written into the three
//!   blade ids' default components before they are published.
//! - `mob_spawned`: a skeleton or stray that spawned in the Nether becomes a wither skeleton;
//!   with `Convert All Biomes` on, a dark one anywhere does too, on a passing chance roll.
//! - `loot_drops`: skeleton weapons are removed, a blade kill guarantees its skull, and a
//!   wither skeleton without a skull drops the fragment.
//! - the blade item's `hurt_enemy`: ignite for 150 s and behead the skeleton family.
//!
//! The carried content (`assets/`, `data/`) is in this same package: the fragment and the
//! Immolation Blade are registered beside the code, so there is no split half to load.
pub mod config;
pub mod runtime;

use std::sync::Mutex;
use std::sync::OnceLock;

use mod_api::{
    self, ConfigKind, ConfigLoadingEvent, DataLoadContext, EntityRef, EntityTypeKey, EquipmentSlot,
    Hooks, Host, HostSide, HurtEnemyEvent, ItemKey, ItemPart, ItemStack, LightLayer,
    LootDropsEvent, MobSpawnedEvent, ModifyDefaultComponentsEvent, RandomSource,
    RegisterConfigsEvent, Registrar, RegistrationContext, ServerHost, ServerStartedEvent,
    SpawnReason,
};

/// How far a just-spawned mob may be from `mob_spawned`'s position and still be the one it
/// names: a metre of slack, squared. The callback's position is the spawn point and a
/// just-spawned mob has not moved yet.
const SPAWN_SLACK_SQUARED: f64 = 1.0;

/// A blade kill stays marked for the guaranteed skull for this long: the pin's own
/// remembered player credit is 100 ticks.
const BLADE_MARK_TICKS: i64 = 100;

/// This mod's id, which the manifest and the config file both use.
const MOD_ID: &str = "wstweaks";

/// The keys the runtime's rules compare, resolved once at registration.
///
/// The runtime names items by id (`minecraft:bow`), while the API identifies them by
/// `ItemKey`; this is the translation table, and it is why [`named_id`] can answer for the
/// three ids the rules test and for nothing else.
struct Ids {
    skeleton: EntityTypeKey,
    stray: EntityTypeKey,
    blades: [ItemKey; 3],
    fragment: ItemKey,
    stone_sword: ItemKey,
    bow: ItemKey,
    wither_skull: ItemKey,
    skeleton_skull: ItemKey,
}

static IDS: OnceLock<Ids> = OnceLock::new();

/// The mobs a blade kill has beheaded, so `loot_drops` can add the guaranteed skull when the
/// loot rolls after the hit (a delayed death's damage source is the fire, not the blade).
static BLADE_KILLS: Mutex<Vec<(u32, i64)>> = Mutex::new(Vec::new());

#[derive(Default)]
struct Mod;

/// The Immolation Blade's own behaviour: attached to all three blade ids
/// (`wstweaks:immolation_blade` and its aliases `blaze_blade`/`lava_blade`) as a Part,
/// so the game calls it only for those items (the retired bundle's global `hurt_enemy` helper
/// had to check the stack itself).
struct Blade;

#[mod_api::horizon_mod]
impl Hooks for Mod {
    /// Resolve the ids the rules compare and attach the blade's Part. The content items are
    /// declared by this same package, and a requested key is validated after all
    /// declarations, so a missing item refuses the mod instead of failing silently.
    fn register(&self, r: &mut dyn Registrar, _context: &RegistrationContext) {
        let ids = Ids {
            skeleton: r.entity_type_key(runtime::SKELETON),
            stray: r.entity_type_key(runtime::STRAY),
            blades: [
                r.item_key(runtime::IMMOLATION_BLADE),
                r.item_key(runtime::BLAZE_BLADE),
                r.item_key(runtime::LAVA_BLADE),
            ],
            fragment: r.item_key(runtime::SKULL_FRAGMENT),
            stone_sword: r.item_key(runtime::STONE_SWORD),
            bow: r.item_key(runtime::BOW),
            wither_skull: r.item_key(runtime::WITHER_SKULL),
            skeleton_skull: r.item_key(runtime::SKELETON_SKULL),
        };
        // The blade Part answers for all three blade ids: upstream's two alias
        // ids are distinct content items here, each carrying the blade's
        // components, so each key gets its own attachment.
        for key in ids.blades {
            r.item_part(key, Blade);
        }
        let _ = IDS.set(ids);
    }

    /// Register `config/wstweaks.toml` as this mod's server config: the game writes
    /// `default` there when the file is missing (NeoForge's `registerConfig`), once per world.
    fn register_configs(&self, _host: HostSide, event: &mut RegisterConfigsEvent<'_>) {
        let default = runtime::format_config(&runtime::Config::default());
        event.configs.push(
            mod_api::Config::new(MOD_ID, ConfigKind::Server, &default).file(config::CONFIG_FILE),
        );
    }

    /// The game read a config: ours it is `wstweaks`, parse it. Every mod hears every config,
    /// so the id is checked; `Client` and `Common` load once, `Server` before each world.
    /// The load's diagnostic line queues here (`config::loaded`): this hook runs in
    /// the Config phase, where the World-only `console_log` may not run.
    fn config_loading(&self, _host: HostSide, event: &mut ConfigLoadingEvent<'_>) {
        if event.config.mod_id == MOD_ID {
            config::loaded(&event.config.text);
        }
    }

    /// The worlds are open and the first tick has not run: the one boot moment in
    /// the World phase, where the queued config-load line is written to the log
    /// (`config::current` drains it). A boot with no mob event in between still
    /// logs the values in force.
    fn server_started(&self, host: &mut dyn ServerHost, _event: &mut ServerStartedEvent) {
        let _ = config::current(&*host);
    }

    /// The game's default components for an item are about to be published:
    /// for the three blade ids, write the configured blade stats into the
    /// default map (`Durability` → `minecraft:max_damage`, `Attack Damage` /
    /// `Attack Speed` → the two `minecraft:attribute_modifiers` amounts;
    /// upstream `WSTConfig.java:23-25`, `[Requires Restart]`). The values are
    /// the load's captured settings, read once here; every other item keeps
    /// its published defaults untouched.
    fn modify_default_components(
        &self,
        context: &dyn DataLoadContext,
        event: &mut ModifyDefaultComponentsEvent<'_>,
    ) {
        let durability = context.setting(MOD_ID, "durability");
        let attack_damage = context.setting(MOD_ID, "attack_damage");
        let attack_speed = context.setting(MOD_ID, "attack_speed");
        let stats = runtime::blade_stats_from_settings(
            durability.as_deref(),
            attack_damage.as_deref(),
            attack_speed.as_deref(),
        );
        if let Some(stats) = runtime::blade_stats_for(event.item, stats) {
            apply_blade_stats(event.components, stats);
        }
    }

    /// A mob joined the world. Upstream converts during `FinalizeSpawnEvent`, which cannot
    /// change a mob's type here (the lend is read-only and edits only equipment, attributes,
    /// tags and the name), so the mob this callback names is removed without a death and the
    /// wither skeleton is spawned in its place with `Conversion` as the reason.
    fn mob_spawned(&self, host: &mut dyn ServerHost, event: &mut MobSpawnedEvent<'_>) {
        let Some(ids) = IDS.get() else {
            return;
        };
        let Some(level) = host.level(event.dimension) else {
            return;
        };
        let pos = event.pos;
        // The config is read before the conversion rolls, through the same
        // `config_loading` + world-phase re-read path as `Give Bows`: a value
        // written before launch (or rewritten since) is in force here.
        let cfg = config::current(host);
        let mut target = runtime::conversion_target(event.dimension, event.kind);
        if target.is_none()
            && cfg.convert_all_biomes
            && matches!(event.kind, runtime::SKELETON | runtime::STRAY)
        {
            // Upstream's short-circuit order (`WSTEvents.java:27`): the light
            // is read only with the key on, and the roll is drawn only in
            // the dark, from the level's own random stream — the same
            // `with_random` discipline as the shard roll in `loot_drops`,
            // so the draw sequence matches a Java mod's on that stream.
            let block_pos = [
                pos[0].floor() as i32,
                pos[1].floor() as i32,
                pos[2].floor() as i32,
            ];
            let raw = match (
                level.brightness(host, LightLayer::Block, block_pos),
                level.brightness(host, LightLayer::Sky, block_pos),
            ) {
                (Some(block), Some(sky)) => Some(runtime::raw_brightness(block, sky)),
                _ => None,
            };
            let roll = if raw.is_some_and(|raw| raw < runtime::ALL_BIOMES_BRIGHTNESS_LIMIT) {
                level.with_random(host, |random| random.next_float())
            } else {
                None
            };
            target = runtime::conversion_target_gated(
                event.dimension,
                event.kind,
                cfg.convert_all_biomes,
                raw,
                cfg.all_biomes_chance,
                roll,
            );
        }
        let Some(target) = target else {
            return;
        };
        let min = [pos[0] - 1.0, pos[1] - 1.0, pos[2] - 1.0];
        let max = [pos[0] + 1.0, pos[1] + 1.0, pos[2] + 1.0];
        let Some(candidates) = level.entities_in(host, min, max) else {
            return;
        };
        let Some(spawned) = nearest(candidates, ids, host, pos) else {
            return;
        };
        // `Entity.discard`: no death, no loot, no experience — the skeleton that would
        // have dropped nothing is replaced, not killed.
        if !spawned.discard(host) {
            return;
        }
        let Some(replacement) = level.spawn_mob(host, target, pos, SpawnReason::Conversion) else {
            return;
        };
        if !cfg.give_bows {
            return;
        }
        if let Some(living) = host.living(replacement)
            && let Some(bow) = ItemStack::new(ids.bow, 1)
        {
            let _ = living.set_equipment(host, EquipmentSlot::MainHand, Some(bow));
        }
    }

    /// Drops are being rolled (a mob died or a block broke): the mod's say on the list. Only
    /// a mob's drops are touched — `context.entity` names it; a block break names none.
    fn loot_drops(&self, host: &mut dyn ServerHost, event: &mut LootDropsEvent<'_>) {
        let Some(ids) = IDS.get() else {
            return;
        };
        let Some((entity, kind)) = event.context.entity else {
            return;
        };
        let drops = &mut *event.drops;
        // Stone swords and bows, damaged or not, removed only when
        // `Delete Swords` is on (default true; `WSTEvents.java:52-56`). The
        // config is read here, in the world phase, through the same
        // `config_loading` + re-read path as `Give Bows`/`Shard Drop Chance`,
        // so a value written before launch (or rewritten since) is in force
        // before this death's loot rolls.
        let delete_swords = config::current(host).delete_swords;
        if delete_swords {
            drops.retain(|stack| match named_id(ids, stack.item()) {
                Some(id) => !runtime::is_deleted_drop(kind, &drop_view(id, stack), delete_swords),
                None => true,
            });
        }
        // The guaranteed skull: the mark covers a death after the hit, the live weapon and
        // upstream's fireworks rule cover the hit itself.
        let level = host.level(event.context.dimension);
        let marked = level
            .and_then(|level| level.game_time(host))
            .is_some_and(|now| take_blade_kill(entity, now));
        let beheaded =
            marked || blade_in_hand(ids, event.context, host) || fireworks_kill(event.context);
        if beheaded
            && let Some(skull) = runtime::guaranteed_skull(kind)
            && let Some(key) = skull_key(ids, skull)
            && !drops.iter().any(|stack| stack.item() == key)
            && let Some(stack) = ItemStack::new(key, 1)
        {
            drops.push(stack);
        }
        // The fragment: a wither skeleton that dropped no skull, on a passing `<=` roll.
        let Some(roll) =
            level.and_then(|level| level.with_random(host, |random| random.next_float()))
        else {
            return;
        };
        let present: Vec<runtime::Drop> = drops
            .iter()
            .filter_map(|stack| named_id(ids, stack.item()).map(|id| drop_view(id, stack)))
            .collect();
        let chance = config::current(host).shard_drop_chance;
        if runtime::fragment_for(kind, &present, chance, roll)
            && !drops.iter().any(|stack| stack.item() == ids.fragment)
            && let Some(stack) = ItemStack::new(ids.fragment, 1)
        {
            drops.push(stack);
        }
    }
}

#[mod_api::horizon_part]
impl ItemPart for Blade {
    /// A player's hit landed on `event.entity` while holding the blade: ignite it for 150 s
    /// and, for the skeleton family, set it to one health, deal upstream's labelled
    /// 150-damage `minecraft:fireworks` hit (plain source, no causing/direct entity;
    /// `ImmolationBladeItem.java:23-24`) and shove it (`:25-28`). The loot rolls with
    /// that damage source, so the guaranteed skull flows through upstream's own
    /// fireworks rule in `loot_drops`; the mark and the `/kill` path remain only as
    /// a fallback for a refused labelled hurt.
    fn hurt_enemy(&self, host: &mut dyn ServerHost, event: &mut HurtEnemyEvent<'_>) {
        let Some(entity) = host.entity(event.entity) else {
            return;
        };
        let hit = runtime::blade_hit(event.kind);
        entity.set_remaining_fire_ticks(host, hit.fire_ticks as i32);
        if !hit.behead {
            return;
        }
        let level = entity.level(host);
        if let Some(now) = level.and_then(|level| level.game_time(host)) {
            mark_blade_kill(event.entity, now);
        }
        if let Some(living) = host.living(entity) {
            let _ = living.set_health(host, 1.0);
        }
        // Upstream's labelled beheading hit (`ImmolationBladeItem.java:24`):
        // `Entity.hurt` with a plain `minecraft:fireworks` source — no direct
        // or causing entity, exactly as upstream's `new DamageSource(holder)`
        // carries none — for 150, dealt at the 1 health set above. The death's
        // loot rolls with `damage_source.damage_type == minecraft:fireworks`,
        // which is what `fireworks_kill` keys the guaranteed skull on.
        let labelled_taken = hit.lethal_damage.is_some_and(|(damage_type, amount)| {
            entity.hurt(host, damage_type, amount, None, None) == Some(true)
        });
        if !labelled_taken {
            // Fallback only: the labelled hurt was refused (a stale handle,
            // an unregistered type, or a kind that cannot be hurt), so keep
            // the verified kill path — `/kill`'s loot rolls through
            // `loot_drops`, which the mark has prepared to hand it the skull.
            let dimension = host.dimension().to_owned();
            let _ = host.kill_mob(&dimension, event.entity);
        }
        // The shove's three rolls are drawn after the hit, as upstream draws
        // them after `target.hurt(...)` (`ImmolationBladeItem.java:25-28`).
        let shove = level.and_then(|level| {
            level.with_random(host, |random| {
                runtime::blade_shove(
                    f64::from(random.next_float()),
                    f64::from(random.next_float()),
                    f64::from(random.next_float()),
                )
            })
        });
        if let Some(shove) = shove {
            // A kill can leave the handle stale; a refused shove is cosmetic only.
            let _ = entity.push(host, shove);
        }
    }
}

/// The id a rule may compare this key as, or `None` for an item the rules do not name.
fn named_id(ids: &Ids, key: ItemKey) -> Option<&'static str> {
    if key == ids.stone_sword {
        Some(runtime::STONE_SWORD)
    } else if key == ids.bow {
        Some(runtime::BOW)
    } else if key == ids.wither_skull {
        Some(runtime::WITHER_SKULL)
    } else {
        None
    }
}

fn skull_key(ids: &Ids, skull: &str) -> Option<ItemKey> {
    match skull {
        runtime::WITHER_SKULL => Some(ids.wither_skull),
        runtime::SKELETON_SKULL => Some(ids.skeleton_skull),
        _ => None,
    }
}

/// Writes the blade stats into one blade item's default component map: the
/// durability as `minecraft:max_damage`, and damage/speed as the amounts of
/// the two attribute modifiers the content declares (a missing modifier is
/// appended in the content's shape, so the write also holds if the carried
/// item ever loses one).
fn apply_blade_stats(
    components: &mut mod_api::serde_json::Map<String, mod_api::serde_json::Value>,
    stats: runtime::BladeStats,
) {
    components.insert(
        "minecraft:max_damage".into(),
        mod_api::serde_json::json!(stats.durability),
    );
    let modifiers = components
        .entry("minecraft:attribute_modifiers")
        .or_insert_with(|| mod_api::serde_json::json!([]));
    let Some(modifiers) = modifiers.as_array_mut() else {
        return;
    };
    set_modifier_amount(
        modifiers,
        "minecraft:attack_damage",
        "minecraft:base_attack_damage",
        stats.attack_damage,
    );
    set_modifier_amount(
        modifiers,
        "minecraft:attack_speed",
        "minecraft:base_attack_speed",
        stats.attack_speed,
    );
}

/// Sets one attribute modifier's `amount` in a default-component modifier
/// list, appending the modifier in the content's shape when it is absent.
fn set_modifier_amount(
    modifiers: &mut Vec<mod_api::serde_json::Value>,
    kind: &str,
    id: &str,
    amount: f32,
) {
    for modifier in modifiers.iter_mut() {
        if modifier.get("type") == Some(&mod_api::serde_json::json!(kind))
            && modifier.get("id") == Some(&mod_api::serde_json::json!(id))
        {
            modifier["amount"] = mod_api::serde_json::json!(amount);
            return;
        }
    }
    modifiers.push(mod_api::serde_json::json!({
        "type": kind,
        "amount": amount,
        "id": id,
        "operation": "add_value",
        "slot": "mainhand",
    }));
}

/// The runtime's view of a dropped stack.
fn drop_view(id: &str, stack: &ItemStack) -> runtime::Drop {
    runtime::Drop {
        item: id.to_owned(),
        count: stack.count(),
        damage: stack.damage(),
    }
}

/// The skeleton or stray this callback names: the closest one at the spawn point, inside the
/// slack. Another mob at the same spot is not the one.
fn nearest(
    candidates: Vec<EntityRef>,
    ids: &Ids,
    host: &dyn Host,
    pos: [f64; 3],
) -> Option<EntityRef> {
    let mut best: Option<(f64, EntityRef)> = None;
    for entity in candidates {
        let Some(kind) = entity.kind(host) else {
            continue;
        };
        if kind != ids.skeleton && kind != ids.stray {
            continue;
        }
        let Some(distance) = entity.distance_to_sqr(host, pos) else {
            continue;
        };
        if distance > SPAWN_SLACK_SQUARED {
            continue;
        }
        if best.is_none_or(|(closest, _)| distance < closest) {
            best = Some((distance, entity));
        }
    }
    best.map(|(_, entity)| entity)
}

/// Whether the recorded weapon of this death is the blade (a melee kill while it is held).
fn blade_in_hand(ids: &Ids, context: &mod_api::LootDrops<'_>, host: &dyn Host) -> bool {
    context
        .weapon_item(host)
        .is_some_and(|stack| ids.blades.contains(&stack.item()))
}

/// Upstream's other guaranteed skull: a `minecraft:fireworks` kill (`WSTLootModifier.java:33`).
fn fireworks_kill(context: &mod_api::LootDrops<'_>) -> bool {
    context
        .damage_source
        .is_some_and(|source| source.damage_type == runtime::FIREWORKS)
}

fn mark_blade_kill(id: u32, now: i64) {
    let mut marks = BLADE_KILLS
        .lock()
        .expect("the wstweaks blade-mark lock is held for one short write");
    marks.retain(|(_, at)| now - *at <= BLADE_MARK_TICKS);
    marks.push((id, now));
}

fn take_blade_kill(id: u32, now: i64) -> bool {
    let mut marks = BLADE_KILLS
        .lock()
        .expect("the wstweaks blade-mark lock is held for one short write");
    let Some(index) = marks
        .iter()
        .position(|(marked, at)| *marked == id && now - *at <= BLADE_MARK_TICKS)
    else {
        return false;
    };
    marks.remove(index);
    true
}
