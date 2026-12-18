#!/usr/bin/env bash
# In-game check for the Wither Skeleton Tweaks port (slices 1 and 2).
#
# 1. Conversion: a skeleton (and a stray) summoned in the Nether must be
#    replaced by a wither skeleton; a skeleton summoned in the Overworld must
#    stay a skeleton.
# 2. Drop cleanup: a wither skeleton killed while holding a *fresh, undamaged*
#    bow must not drop that bow (upstream has no damage predicate). A zombie
#    with the identical fresh bow keeps it, which proves the equipment drop
#    and its forced chance work in this build and that only the skeleton-family
#    predicate removes the item.
# 3. Content: both carried items are giveable. The fragment drops from a
#    wither skeleton with `Shard Drop Chance=1`; after rewriting the config to
#    0 (the port re-reads a changed config file on the next death) it does not.
# 4. Immolation Blade: a blade hit sets an iron golem on fire (its health keeps
#    falling after the hit) while a wooden sword does not. A blade kill beheads
#    a skeleton (a guaranteed skeleton skull) while `/kill` does not.
# 5. Recipes (the parity rule): after the main assertions, a second offscreen
#    launch (menu clicks need a renderer; the hosted runner provides Xvfb +
#    lavapipe) crafts both carried recipes in a crafting table
#    (tools/craft_check.py): a vanilla control first, then
#    `wstweaks:immolation_blade` from 4 blaze rods, 2 nether stars and a
#    stick, then `minecraft:wither_skeleton_skull` from nine
#    `wstweaks:fragment` - asserting the result id and count, that the
#    ingredients were consumed, and that a wrong pattern leaves the result
#    empty - and takes one screenshot of the blade grid for the report's
#    read-open verdict.
#
#   tools/e2e.sh            # GAME/CTL from a launcher-built game (see below)
#
# Notes on the commands used:
#  * Horizon keeps one level in place at a time; `execute in minecraft:the_nether`
#    enters the Nether level while its command runs, so the mod's spawn hook is
#    told `minecraft:the_nether`. A freshly opened level's chunks load in the
#    background, so chunk [0,0] is force-loaded and a moment is given to it
#    before summoning (the converted mob can only spawn in a loaded chunk).
#  * The item NBT is 26.3's ItemStack codec: `equipment:{mainhand:{id,count,
#    components:{"minecraft:damage":N}}}` and `drop_chances:{mainhand:N}`;
#    `HandItems`/`HandDropChances` are the old format and are ignored.
#  * The package is compiled into the game by the launcher; without it the
#    fragment/blade ids are unknown and no conversion happens.
#
# Harness (pin 7ec3f5b recut, 2026-12-16; the 11cd443 recut was 2026-12-11): build + export the game first, then
# run this script through the slot registry:
#   ports/tools/gh-slice.sh prepare (hosted) wstweaks --rebuild
#   eval "$(ports/tools/hosted workflow env (gh-slice.sh) wstweaks)"
#   ports/tools/build-slot.sh e2e --job recut-wstweaks --port ports/wstweaks -- \
#       bash ports/wstweaks/tools/e2e.sh
# `env` exports GAME/CTL (the launcher-built pair), CONTROL_GAME (the same
# Nightly without the package) and RES. The scenario below is the retire-format
# scenario kept verbatim except for the harness edges (launch, config
# discovery, the control leg); every assertion is unchanged.
#   default:      full scenario on GAME -> PASS + EXIT:0
#   SELFTEST=1:   asserts the Nether skeleton did NOT convert -> FAIL + EXIT:1
#   CONTROL=1:    mini scenario on CONTROL_GAME (no package): the Nether
#                 skeleton stays a skeleton and the wstweaks ids are absent
#                 -> PASS + EXIT:0 (with SELFTEST=1: FAIL + EXIT:1)
#   ALIAS_SELFTEST=1: full scenario, but the blaze_blade fire assertion is
#                 inverted (expects no ignition) -> FAIL + EXIT:1 at that phase
# Blade alias ids (0.2.2): `wstweaks:blaze_blade`/`lava_blade` give into the
# inventory, and a NoAI iron golem hit with blaze_blade ignites (health keeps
# falling) like the canonical blade.
# Blade config keys (0.2.3): registered settings `durability`/`attack_damage`/
# `attack_speed` (upstream `Durability`/`Attack Damage`/`Attack Speed`,
# `WSTConfig.java:23-25`, marked [Requires Restart]) are captured by
# `DataLoadContext` at the load boundary and written through
# `modify_default_components`. The setting files live under
# `<game-dir>/horizon-mods/.horizon-mod-data/wstweaks/<key>` and must be
# written before launch.
#   CONFIGKEYS=1: writes durability=50/attack_damage=30/attack_speed=-3.5
#                 before launch, then asserts parsed max_damage 50 on all
#                 three blade ids -> PASS + EXIT:0
#   CONFIGKEYS=1 CONFIG_SELFTEST=1: expects the default 4096 instead
#                 -> FAIL + EXIT:1 at the max_damage assertion
# The default leg (no setting files) asserts max_damage 4096 on all three.
# Delete Swords (0.2.4): upstream `Delete Swords` (default true,
# `WSTConfig.java:21`) gates the on-death removal of stone swords/bows from
# skeleton-family drops (`WSTEvents.java:52-56`); the port reads
# `delete_swords` from `config/wstweaks.toml` through the Give Bows path.
#   DELETESWORDS=1: writes delete_swords=false before launch, then asserts
#                 a forced-bow wither skeleton drops its bow (zombie
#                 differential in reverse) and, flipped back to true, drops
#                 none
#   DELETESWORDS=1 DELETE_SELFTEST=1: inverts the bow-drop assertion
#                 -> FAIL + EXIT:1 there
# Convert All Biomes (0.2.5): upstream `Convert All Biomes` (default false,
# `WSTConfig.java:19`) + `All Biomes Chance` (default 0.15, `:20`) convert a
# skeleton/stray outside the Nether only when raw brightness < 9 and the
# level-stream roll is strictly below the chance (`WSTEvents.java:27`).
# The port reads both keys from config/wstweaks.toml through the Give Bows
# path and the stored block/sky light at the spawn (`LevelRef::brightness`).
#   ALLBIOMES=1: writes convert_all_biomes=true/all_biomes_chance=1.0 before
#                launch, summons a skeleton inside an enclosed dark box
#                -> OVERWORLD_DARK_CONVERTED; at chance 0.0 the same box
#                keeps it (OVERWORLD_DARK_KEPT); key off in the dark keeps
#                it too; in the open at noon (raw 15) chance 1.0 keeps it
#   ALLBIOMES=1 ALLBIOMES_SELFTEST=1: inverts the dark-conversion assertion
#                -> FAIL + EXIT:1 there
# Log surface (0.2.6): config reads/re-reads log one `[wstweaks]` line each
# through `Messages::console_log` (fidelity change 5). The load line queues in
# `config_loading` (Config phase) and drains at `server_started`; a mid-session
# edit logs its re-read line when the next spawn/death re-reads the file.
#   LOGSURFACE=1: writes distinctive values before launch, asserts the exact
#                loaded line and, after a mid-session edit + one summon, the
#                exact re-read line in the game log (parsed, quoted verbatim);
#                exactly two [wstweaks] lines total (no per-event spam)
#   LOGSURFACE=1 LOGSURFACE_SELFTEST=1: inverts the re-read assertion
#                -> FAIL + EXIT:1 there
# Blade fireworks labelling (0.2.8): upstream's beheading hit is a labelled
# 150-damage `minecraft:fireworks` hit (`ImmolationBladeItem.java:23-24`),
# and the guaranteed skull keys on that label (`WSTLootModifier.java:34`).
# The port now deals it through `EntityRef::hurt` instead of killing through
# `/kill`.
#   BLADEFIREWORKS=1: an ordinary skeleton death drops no
#                 `minecraft:skeleton_skull` (parsed 0) and a blade kill
#                 drops exactly 1 stack (parsed), the default leg's
#                 beheading assertion on its own
#   BLADEFIREWORKS=1 BLADEFIREWORKS_SELFTEST=1: inverts the labelled-kill
#                 skull assertion -> FAIL + EXIT:1 there
# The CONTROL leg also asserts its game log holds zero `[wstweaks]` lines.
set -euo pipefail

CLONE=${CLONE:-$PWD}
PORT=${PORT:-$CLONE}
# GAME/CTL/CONTROL_GAME/RES come from `hosted workflow env (gh-slice.sh) wstweaks`. CTL
# falls back to the shared pair at this pin (protocol-identical); GAME has no
# fallback, because only the launcher-built game carries this package.
CTL=${CTL:-$CLONE/ports/_shared/bin/horizon-7ec3f5b/horizon-ctl}
GAME=${GAME:-}
CONTROL_GAME=${CONTROL_GAME:-}
RES=${RES:-${HORIZON_RES:-/home/adlf/Desktop/horizon/.local/horizon-client/26.3}}
SOCK=${SOCK:-/tmp/opencode/wstweaks-e2e.sock}
LOG=${LOG:-/tmp/opencode/wstweaks-e2e.log}
# NEGATIVE=1 / SELFTEST=1 keeps the scenario but expects the Nether skeleton
# NOT to be converted: the run MUST fail at that assertion, proving it is not
# vacuous.
NEGATIVE=${NEGATIVE:-0}
SELFTEST=${SELFTEST:-0}
[ "$SELFTEST" = 1 ] && NEGATIVE=1
[ "$NEGATIVE" = 1 ] && WANT_CONVERTED=0 || WANT_CONVERTED=1
# CONTROL=1 runs the mini leg on CONTROL_GAME (the same Nightly, no package).
CONTROL=${CONTROL:-0}
# ALIAS_SELFTEST=1 inverts only the blaze_blade fire assertion below.
ALIAS_SELFTEST=${ALIAS_SELFTEST:-0}
# CONFIGKEYS=1 runs the blade-stat settings leg (settings written before
# launch); CONFIG_SELFTEST=1 inverts its max_damage assertion.
CONFIGKEYS=${CONFIGKEYS:-0}
CONFIG_SELFTEST=${CONFIG_SELFTEST:-0}
# DELETESWORDS=1 runs the Delete Swords leg (delete_swords=false written
# before launch); DELETE_SELFTEST=1 inverts its bow-drop assertion.
DELETESWORDS=${DELETESWORDS:-0}
DELETE_SELFTEST=${DELETE_SELFTEST:-0}
# ALLBIOMES=1 runs the Convert All Biomes leg (convert_all_biomes=true,
# all_biomes_chance=1.0 written before launch);
# ALLBIOMES_SELFTEST=1 inverts its dark-conversion assertion.
ALLBIOMES=${ALLBIOMES:-0}
ALLBIOMES_SELFTEST=${ALLBIOMES_SELFTEST:-0}
# LOGSURFACE=1 runs the config-logging leg (distinctive values before launch,
# mid-session edit after); LOGSURFACE_SELFTEST=1 inverts its re-read assertion.
LOGSURFACE=${LOGSURFACE:-0}
LOGSURFACE_SELFTEST=${LOGSURFACE_SELFTEST:-0}
# BLADEFIREWORKS=1 runs the labelled-hit skull leg (ordinary death vs blade
# kill); BLADEFIREWORKS_SELFTEST=1 inverts its skull-count assertion.
BLADEFIREWORKS=${BLADEFIREWORKS:-0}
BLADEFIREWORKS_SELFTEST=${BLADEFIREWORKS_SELFTEST:-0}
if [ "$CONTROL" = 1 ]; then
    [ -n "$CONTROL_GAME" ] || { echo "CONTROL=1 needs CONTROL_GAME (hosted workflow env (gh-slice.sh) sets it)" >&2; echo "EXIT:1"; exit 1; }
    GAME=$CONTROL_GAME
fi
WORLD=WsTweaksE2E
CONTROL_WORLD=WsTweaksControl

mkdir -p "$(dirname "$LOG")"
exec > >(tee "$LOG") 2>&1

[ -x "$CTL" ] || { echo "missing horizon-ctl: $CTL" >&2; exit 1; }
[ -n "$GAME" ] && [ -x "$GAME" ] || { echo "missing game: GAME='${GAME:-}' — build it first: ports/tools/gh-slice.sh prepare (hosted) wstweaks --rebuild && eval \"\$(ports/tools/hosted workflow env (gh-slice.sh) wstweaks)\"" >&2; exit 1; }
[ -d "$RES/assets" ] || { echo "missing prepared resources: $RES" >&2; exit 1; }
command -v jq >/dev/null || { echo "missing jq" >&2; exit 1; }

SCRATCH=$(mktemp -d /tmp/opencode/wstweaks-home.XXXXXX)
export HORIZON_HOME=$SCRATCH/game
export HORIZON_LAUNCHER_HOME=$SCRATCH/launcher
export XDG_DATA_HOME=$SCRATCH/data
export XDG_CONFIG_HOME=$SCRATCH/config
export HORIZON_NO_AUDIO=1
mkdir -p "$(dirname "$SOCK")"
rm -f "$SOCK"
# The game's game folder (saves, options, its own caches) defaults to the
# working directory: run from the scratch home so nothing lands in the port.
# The port's config lives in the game folder's config/.
cd "$SCRATCH"
CONFIG=$SCRATCH/game/config/wstweaks.toml
mkdir -p "$SCRATCH/game/config"
printf 'shard_drop_chance = 1.0\n' > "$CONFIG"

ctl() { "$CTL" --socket "$SOCK" "$@"; }

cleanup() {
    ctl quit >/dev/null 2>&1 || true
    sleep 2
    rm -rf "$SCRATCH" 2>/dev/null || true
}
# Print the run's real exit status: `PASS:` alone is not exit-status evidence.
finish() {
    local status=$?
    # DIAG=1: show the game log before the scratch home goes away (a failing
    # phase is easier to read with the server's own lines beside it).
    if [ "${DIAG:-0}" = 1 ] && [ -f "$HORIZON_HOME/logs/latest.log" ]; then
        echo "-- DIAG: game log, [wstweaks] lines --"
        grep -a '\[wstweaks\]' "$HORIZON_HOME/logs/latest.log" | tail -20
        echo "-- DIAG: game log tail --"
        tail -40 "$HORIZON_HOME/logs/latest.log"
    fi
    cleanup
    printf 'EXIT:%s\n' "$status" >> "$LOG"
    echo "EXIT:$status"
}
trap finish EXIT

# A fresh, undamaged bow in the main hand, dropped every time (chance 2.0).
# No `components` block at all: the cleanup must remove it without any damage
# predicate (upstream `WSTEvents.java:52-56`).
FRESH_BOW='equipment:{mainhand:{id:"minecraft:bow",count:1}},drop_chances:{mainhand:2.0f}'

expect() { # expect <token> <json>
    case "$2" in
        *"$1"*) ;;
        *) echo "FAIL: expected $1 in: $2" >&2; exit 1 ;;
    esac
}
fail() { echo "FAIL: $*" >&2; exit 1; }
# Number of dropped stacks of an item in an `entities ... item` reply.
count_items() { # count_items <json> <item id>
    printf '%s' "$1" | jq -r --arg i "$2" '[.entities[]? | select(.item.item == $i)] | length'
}
mob_id() { # mob_id <type without namespace> [radius]
    ctl entities "${2:-10}" "$1" 2>/dev/null | jq -r --arg t "minecraft:$1" \
        '[.entities[] | select(.type == $t) | .id] | first // empty' || true
}
# The nearest mob of a kind within `radius`: the harness targets what it just
# summoned, not whatever else is in a wide list.
mob_id_near() { # mob_id_near <type without namespace> <radius>
    ctl entities "$2" "$1" 2>/dev/null | jq -r --arg t "minecraft:$1" \
        '[.entities[] | select(.type == $t and .distance <= $r) | .id] | first // empty' \
        --argjson r "$2" || true
}
mob_health() { # mob_health <type without namespace>
    ctl entities 10 "$1" 2>/dev/null | jq -r --arg t "minecraft:$1" \
        '[.entities[] | select(.type == $t) | .health] | first // empty' || true
}
# Parsed max_damage / durability_left of the first stack of an item in an
# inventory reply (hotbar/main/armor slots).
stack_field() { # stack_field <json> <item id> <field>
    printf '%s' "$1" | jq -r --arg i "$2" --arg f "$3" \
        '[(.hotbar[]?), (.main[]?), (.armor[]?)] | map(select(.item == $i)) | first | .[$f] // empty'
}
health_lt() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a + 0 < b + 0) }'; }
health_eq() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a + 0 == b + 0) }'; }

launch() { # launch [WORLD]
    local world=${1:-$WORLD}
    rm -f "$SOCK"
    # A pinned seed: the world's terrain decides the ground height and what
    # spawns around the test site, and an unseeded leg is a different scenario
    # every run.
    local args=(--game "$GAME" --world "$world" --seed 20261105 --creative --headless --wait
                --game-dir "$SCRATCH/game" --resources "$RES")
    # No --dev-mod: the package is compiled into GAME (or absent, for the
    # CONTROL_GAME leg); content and code travel in the one .hmod.
    "$CTL" --socket "$SOCK" launch "${args[@]}"
    ctl wait-ready 120
}

# A second, renderer-backed launch for the menu craft: `click-slot` answers
# "no renderer yet" on the headless game, and the hosted e2e runner provides
# Xvfb + lavapipe for exactly this (the template's e2e step is named
# "offscreen under Xvfb/lavapipe"). Same world, same scratch home.
launch_rendered() {
    rm -f "$SOCK"
    "$CTL" --socket "$SOCK" launch --game "$GAME" --world "$WORLD" --seed 20261105 --creative \
        --offscreen --wait --game-dir "$SCRATCH/game" --resources "$RES"
    ctl wait-ready 180
}

# The game's registered Server config file: the launcher game writes the
# mod's default `wstweaks.toml` when the world loads (register_configs), under
# the world-determined config root, not necessarily the pre-created
# $SCRATCH/game/config path. The lazy re-read phases below rewrite the file
# the game actually reads (host.config_files()), so locate it after launch.
locate_config() {
    sleep 2
    local found
    found=$(find "$SCRATCH/game" -name 'wstweaks.toml' -type f 2>/dev/null | head -1)
    if [ -n "$found" ]; then
        CONFIG=$found
    fi
    echo "config file in force: $CONFIG"
    [ -f "$CONFIG" ] && cat "$CONFIG" || true
}

# CONTROL=1: the same Nightly without the package (CONTROL_GAME). The Nether
# skeleton must stay a skeleton, no wither skeleton may appear at the summon
# point, and both wstweaks ids must be absent from the inventory (a vanilla
# stick still lands, so the give path itself works). SELFTEST=1 inverts the
# conversion expectation and MUST fail here.
control_leg() {
    echo "== control: CONTROL_GAME without the package =="
    launch "$CONTROL_WORLD"
    locate_config
    ctl command "time set noon" >/dev/null
    ctl command "weather clear" >/dev/null
    ctl command "fill -10 63 -10 10 63 10 minecraft:stone" >/dev/null
    ctl command "fill -10 64 -10 10 72 10 minecraft:air" >/dev/null
    ctl command "kill @e[type=!player]" >/dev/null
    ctl tp 0 64 0
    sleep 1
    ctl command "execute in minecraft:the_nether run forceload add 0 0" >/dev/null
    sleep 5
    ctl command "execute in minecraft:the_nether run fill -8 63 -8 8 63 8 minecraft:stone" >/dev/null
    ctl command "execute in minecraft:the_nether run fill -8 64 -8 8 70 8 minecraft:air" >/dev/null
    ctl command "kill @e[type=!player]" >/dev/null
    ctl tp 0 64 0
    sleep 1
    ctl command "execute in minecraft:the_nether run summon minecraft:skeleton 0 64 0" >/dev/null
    sleep 1
    kept=$(ctl command "execute in minecraft:the_nether if entity @e[type=minecraft:skeleton,x=0,y=64,z=0,distance=..4] run say CONTROL_SKELETON_KEPT")
    echo "$kept"
    converted=$(ctl command "execute in minecraft:the_nether if entity @e[type=minecraft:wither_skeleton,x=0,y=64,z=0,distance=..4] run say CONTROL_CONVERTED")
    echo "$converted"
    # WANT_CONVERTED=0 is the SELFTEST/NEGATIVE inverted leg: there the
    # expectation is conversion, which the package-free game cannot meet.
    if [ "$WANT_CONVERTED" = 0 ]; then
        case "$converted" in
            *CONTROL_CONVERTED*) ;;
            *) fail "SELFTEST control: the Nether skeleton did not convert, but this leg expects it to: $converted" ;;
        esac
    else
        expect CONTROL_SKELETON_KEPT "$kept"
        case "$converted" in
            *CONTROL_CONVERTED*) fail "control game converted the skeleton, so CONTROL_GAME carries the package" ;;
        esac
    fi
    ctl give minecraft:stick 1 >/dev/null || fail "control: cannot give a vanilla stick"
    ctl give wstweaks:fragment 1 >/dev/null 2>&1 || true
    ctl give wstweaks:immolation_blade 1 >/dev/null 2>&1 || true
    blaze_reply=$(ctl give wstweaks:blaze_blade 1 2>&1 || true)
    echo "control give blaze_blade reply: $blaze_reply"
    ctl give wstweaks:lava_blade 1 >/dev/null 2>&1 || true
    sleep 1
    inv=$(ctl inventory)
    echo "$inv"
    n_frag=$(printf '%s' "$inv" | jq -r '(.counts["wstweaks:fragment"] // 0)')
    n_blade=$(printf '%s' "$inv" | jq -r '(.counts["wstweaks:immolation_blade"] // 0)')
    n_blaze=$(printf '%s' "$inv" | jq -r '(.counts["wstweaks:blaze_blade"] // 0)')
    n_lava=$(printf '%s' "$inv" | jq -r '(.counts["wstweaks:lava_blade"] // 0)')
    n_stick=$(printf '%s' "$inv" | jq -r '(.counts["minecraft:stick"] // 0)')
    echo "control inventory: fragment=$n_frag blade=$n_blade blaze_blade=$n_blaze lava_blade=$n_lava stick=$n_stick"
    [ "$n_frag" -eq 0 ] && [ "$n_blade" -eq 0 ] && [ "$n_blaze" -eq 0 ] && [ "$n_lava" -eq 0 ] || fail "the control game has a wstweaks item, so it is not package-free"
    [ "$n_stick" -ge 1 ] || fail "the control game cannot even give a vanilla item: the check is not a valid control"
    # Control probe: without the package the named summoned skeleton keeps
    # its CustomName verbatim, so the main leg's lost name is the port's.
    echo "== control probe: named Nether skeleton keeps its CustomName without the package =="
    ctl command "execute in minecraft:the_nether run summon minecraft:skeleton 3 64 0 {CustomName:'\"WsProbe\"',PersistenceRequired:1b}" >/dev/null
    sleep 1
    probe_name=$(ctl command 'execute in minecraft:the_nether run data get entity @e[type=minecraft:skeleton,x=3,y=64,z=0,distance=..2,limit=1] CustomName')
    echo "control probe CustomName reply: $probe_name"
    expect WsProbe "$probe_name"
    ctl command "execute in minecraft:the_nether run kill @e[type=minecraft:skeleton]"
    # Log surface (0.2.6): the package-free game's log holds no [wstweaks] line.
    echo "== control: game log holds zero [wstweaks] lines =="
    clog="$SCRATCH/game/logs/latest.log"
    [ -f "$clog" ] || fail "control game log missing: $clog"
    n_wst=$(grep -a -c '\[wstweaks\]' "$clog" || true)
    echo "control [wstweaks] log lines: $n_wst (want 0)"
    [ "$n_wst" = 0 ] || fail "the package-free control game logged $n_wst [wstweaks] lines, so it is not package-free: $(grep -a '\[wstweaks\]' "$clog" | head -3)"
    ctl quit >/dev/null 2>&1 || true
    sleep 2
    trap - EXIT
    rm -rf "$SCRATCH" 2>/dev/null || true
    echo "PASS: wstweaks control (no package): Nether skeleton unconverted, wstweaks items absent"
    echo "EXIT:0"
    exit 0
}

# CONFIGKEYS=1: blade stat settings leg. The three setting files are written
# before launch (the load boundary captures them; `WSTConfig.java:23-25`
# marks these keys [Requires Restart] upstream, and the hook does not replay
# on world open). All three blade ids must then report parsed max_damage 50.
configkeys_leg() {
    echo "== configkeys: blade stat settings written before launch =="
    local sd="$SCRATCH/game/horizon-mods/.horizon-mod-data/wstweaks"
    mkdir -p "$sd"
    printf '50' > "$sd/durability"
    printf '30.0' > "$sd/attack_damage"
    printf -- '-3.5' > "$sd/attack_speed"
    echo "setting files: durability=$(cat "$sd/durability") attack_damage=$(cat "$sd/attack_damage") attack_speed=$(cat "$sd/attack_speed")"
    launch "$WORLD"
    ctl command "time set noon" >/dev/null
    ctl give wstweaks:immolation_blade 1 >/dev/null || fail "configkeys: cannot give immolation_blade"
    ctl give wstweaks:blaze_blade 1 >/dev/null || fail "configkeys: cannot give blaze_blade"
    ctl give wstweaks:lava_blade 1 >/dev/null || fail "configkeys: cannot give lava_blade"
    ctl give minecraft:wooden_sword 1 >/dev/null || fail "configkeys: cannot give the control sword"
    sleep 1
    inv=$(ctl inventory)
    echo "$inv"
    local want=50
    [ "$CONFIG_SELFTEST" = 1 ] && want=4096
    local id md dl
    for id in wstweaks:immolation_blade wstweaks:blaze_blade wstweaks:lava_blade; do
        md=$(stack_field "$inv" "$id" max_damage)
        dl=$(stack_field "$inv" "$id" durability_left)
        echo "configkeys $id: max_damage=$md durability_left=$dl (want $want)"
        [ "$md" = "$want" ] || fail "configkeys: $id max_damage is '$md', want '$want' (durability_left='$dl')"
        [ "$dl" = "$want" ] || fail "configkeys: $id durability_left is '$dl', want '$want'"
    done
    # Control: a wooden sword keeps its own vanilla max_damage (59), so the
    # 50 above is the mod's write, not a parsing artefact.
    md=$(stack_field "$inv" minecraft:wooden_sword max_damage)
    echo "configkeys control wooden_sword: max_damage=$md (want 59)"
    [ "$md" = "59" ] || fail "configkeys: control wooden_sword max_damage is '$md', want 59"
    # Attack damage/speed readback if the surface exposes the stack's
    # components; otherwise record the measured limit (parsed inventory
    # carries no attribute_modifiers).
    ctl select wstweaks:immolation_blade >/dev/null || fail "configkeys: cannot select the blade"
    sleep 1
    sel=$(ctl command "data get entity @s SelectedItem" || true)
    echo "configkeys SelectedItem data: $sel"
    case "$sel" in
        *attribute_modifiers*)
            case "$sel" in
                *attack_damage*30*) ;;
                *) fail "configkeys: SelectedItem carries attribute_modifiers but no attack_damage 30: $sel" ;;
            esac
            case "$sel" in
                *attack_speed*-3.5*) ;;
                *) fail "configkeys: SelectedItem carries attribute_modifiers but no attack_speed -3.5: $sel" ;;
            esac
            echo "configkeys attack readback: attack_damage 30 and attack_speed -3.5 parsed from SelectedItem"
            ;;
        *)
            echo "configkeys attack readback: MEASURED LIMIT - SelectedItem reply carries no attribute_modifiers (stacks are saved as their difference from the defaults); attack_damage/attack_speed writes are proven by the unit rules and the shared component-map write, durability is the in-game parsed assertion"
            ;;
    esac
    ctl quit >/dev/null 2>&1 || true
    sleep 2
    trap - EXIT
    rm -rf "$SCRATCH" 2>/dev/null || true
    echo "PASS: wstweaks configkeys (durability=50 -> parsed max_damage 50 on all three blade ids, wooden sword control 59)"
    echo "EXIT:0"
    exit 0
}

# DELETESWORDS=1: Delete Swords leg. Upstream gates the on-death removal of
# stone swords/bows from skeleton-family drops on `Delete Swords` (default
# true; `WSTConfig.java:21`, `WSTEvents.java:52-56`). The port reads
# `delete_swords` from config/wstweaks.toml through the Give Bows path
# (register_configs/config_loading + the world-phase re-read), so the value
# is written before launch and re-read when the file changes. With false a
# wither skeleton holding a fresh forced bow drops it (the zombie control
# differential in reverse); flipped back to true it drops none.
deleteswords_leg() {
    echo "== deleteswords: delete_swords=false written before launch =="
    printf 'shard_drop_chance = 1.0\ngive_bows = true\ndelete_swords = false\n' > "$CONFIG"
    echo "config before launch:"; cat "$CONFIG"
    launch "$WORLD"
    locate_config
    # The located file is the one the game reads; write the same value there
    # so the read-back below does not depend on which file `find` picked.
    printf 'shard_drop_chance = 1.0\ngive_bows = true\ndelete_swords = false\n' > "$CONFIG"
    sleep 2
    ctl command "time set noon" >/dev/null
    ctl command "weather clear" >/dev/null
    ctl command "fill -10 63 -10 10 63 10 minecraft:stone" >/dev/null
    ctl command "fill -10 64 -10 10 72 10 minecraft:air" >/dev/null
    ctl command "kill @e[type=!player]" >/dev/null
    ctl tp 0 64 0
    sleep 1
    ctl command "execute in minecraft:the_nether run forceload add 0 0" >/dev/null
    sleep 5
    ctl command "execute in minecraft:the_nether run fill -8 63 -8 8 63 8 minecraft:stone" >/dev/null
    ctl command "execute in minecraft:the_nether run fill -8 64 -8 8 70 8 minecraft:air" >/dev/null
    ctl command "kill @e[type=!player]" >/dev/null
    ctl tp 0 64 0
    sleep 1

    # The converted mob itself: a Nether skeleton becomes a wither skeleton
    # holding the fresh bow Give Bows puts in its hand.
    echo "== deleteswords: converted wither skeleton holds its fresh bow =="
    ctl command "execute in minecraft:the_nether run summon minecraft:skeleton 0 64 0" >/dev/null
    sleep 1
    out=$(ctl command "execute in minecraft:the_nether if entity @e[type=minecraft:wither_skeleton,x=0,y=64,z=0,distance=..4] run say NETHER_CONVERTED")
    echo "$out"
    expect NETHER_CONVERTED "$out"
    equipment=$(ctl command 'execute in minecraft:the_nether run data get entity @e[type=minecraft:wither_skeleton,x=0,y=64,z=0,distance=..4,limit=1] equipment')
    echo "converted equipment: $equipment"
    case "$equipment" in
        *minecraft:bow*) ;;
        *) fail "the converted skeleton has no bow: $equipment" ;;
    esac
    ctl command "execute in minecraft:the_nether run kill @e[type=minecraft:wither_skeleton]" >/dev/null
    sleep 1

    # Zombie differential (baseline): the identical fresh forced bow is kept.
    echo "== deleteswords: zombie control keeps the identical fresh bow =="
    ctl command "kill @e[type=minecraft:item]" >/dev/null
    sleep 1
    ctl command "summon minecraft:zombie 5 64 0 {$FRESH_BOW,NoAI:1b}" >/dev/null
    sleep 1
    ctl command "kill @e[type=minecraft:zombie]" >/dev/null
    sleep 2
    control=$(ctl entities 12 item)
    echo "-- zombie control items:"; echo "$control"
    n_zombie_bow=$(count_items "$control" minecraft:bow)
    echo "zombie bow stacks: $n_zombie_bow (want >= 1)"
    [ "$n_zombie_bow" -ge 1 ] || fail "zombie control dropped no bow, so the equipment drop path is broken here"

    # The assertion under test: with delete_swords=false the wither skeleton
    # (the converted kind) keeps its fresh forced bow in its drops.
    echo "== deleteswords: delete_swords=false -> wither skeleton drops its fresh bow =="
    ctl command "kill @e[type=minecraft:item]" >/dev/null
    sleep 1
    ctl command "summon minecraft:wither_skeleton 4 64 0 {$FRESH_BOW,NoAI:1b}" >/dev/null
    sleep 1
    ctl command "kill @e[type=minecraft:wither_skeleton]" >/dev/null
    sleep 2
    items=$(ctl entities 12 item)
    echo "-- wither items at delete_swords=false:"; echo "$items"
    n_bow=$(count_items "$items" minecraft:bow)
    echo "wither bow stacks at delete_swords=false: $n_bow (want >= 1)"
    if [ "$DELETE_SELFTEST" = 1 ]; then
        if [ "$n_bow" -ge 1 ]; then
            fail "DELETE_SELFTEST: the wither skeleton DID drop its fresh bow ($n_bow stacks) at delete_swords=false, but this leg expects it not to"
        fi
        fail "DELETE_SELFTEST: the wither skeleton dropped no bow either way ($n_bow stacks)"
    fi
    [ "$n_bow" -ge 1 ] || fail "delete_swords=false did not keep the fresh bow: no minecraft:bow in $items"

    # Flipped back to the default true (the re-read path), the same forced
    # bow is deleted again: parsed bow stacks 0.
    echo "== deleteswords: delete_swords=true -> wither skeleton drops no bow =="
    printf 'shard_drop_chance = 1.0\ngive_bows = true\ndelete_swords = true\n' > "$CONFIG"
    sleep 2
    ctl command "kill @e[type=minecraft:item]" >/dev/null
    sleep 1
    ctl command "summon minecraft:wither_skeleton 4 64 0 {$FRESH_BOW,NoAI:1b}" >/dev/null
    sleep 1
    ctl command "kill @e[type=minecraft:wither_skeleton]" >/dev/null
    sleep 2
    items=$(ctl entities 12 item)
    echo "-- wither items at delete_swords=true:"; echo "$items"
    n_bow_true=$(count_items "$items" minecraft:bow)
    echo "wither bow stacks at delete_swords=true: $n_bow_true (want 0)"
    [ "$n_bow_true" -eq 0 ] || fail "delete_swords=true still dropped a bow: $items"
    ctl quit >/dev/null 2>&1 || true
    sleep 2
    trap - EXIT
    rm -rf "$SCRATCH" 2>/dev/null || true
    echo "PASS: wstweaks deleteswords (delete_swords=false keeps the fresh bow, zombie differential in reverse; true deletes it)"
    echo "EXIT:0"
    exit 0
}

# ALLBIOMES=1: Convert All Biomes leg. With convert_all_biomes=true and
# all_biomes_chance=1.0 (written before launch, read through the Give Bows
# config path in mob_spawned), a skeleton summoned inside an enclosed dark
# box in the Overworld converts (raw brightness < 9: no sky through the
# roof stone, no block light inside). At chance 0.0 it stays a skeleton;
# with the key off it stays one in the dark too; in the open at noon
# (raw brightness 15) chance 1.0 still keeps it, pinning the brightness
# gate. ALLBIOMES_SELFTEST=1 inverts the dark-conversion assertion.
allbiomes_leg() {
    echo "== allbiomes: convert_all_biomes=true all_biomes_chance=1.0 written before launch =="
    printf 'shard_drop_chance = 1.0\ngive_bows = true\ndelete_swords = true\nconvert_all_biomes = true\nall_biomes_chance = 1.0\n' > "$CONFIG"
    echo "config before launch:"; cat "$CONFIG"
    launch "$WORLD"
    locate_config
    printf 'shard_drop_chance = 1.0\ngive_bows = true\ndelete_swords = true\nconvert_all_biomes = true\nall_biomes_chance = 1.0\n' > "$CONFIG"
    sleep 2
    ctl command "time set noon" >/dev/null
    ctl command "weather clear" >/dev/null
    ctl command "fill -10 63 -10 10 63 10 minecraft:stone" >/dev/null
    ctl command "fill -10 64 -10 10 72 10 minecraft:air" >/dev/null
    ctl command "kill @e[type=!player]" >/dev/null
    # The enclosed dark box: stone walls and roof at y=64..67 around a
    # 3x3x3 air interior (x,z in -1..1, y=64..66), no light sources.
    echo "== allbiomes: build the enclosed dark box =="
    ctl command "fill -2 64 -2 2 66 -2 minecraft:stone" >/dev/null
    ctl command "fill -2 64 2 2 66 2 minecraft:stone" >/dev/null
    ctl command "fill -2 64 -1 -2 66 1 minecraft:stone" >/dev/null
    ctl command "fill 2 64 -1 2 66 1 minecraft:stone" >/dev/null
    ctl command "fill -2 67 -2 2 67 2 minecraft:stone" >/dev/null
    ctl tp 0 64 0
    sleep 6

    # Dark + chance 1.0: the Overworld skeleton converts.
    echo "== allbiomes: dark Overworld skeleton at chance 1.0 =="
    ctl command "summon minecraft:skeleton 0 64 0" >/dev/null
    sleep 2
    converted=$(ctl command "execute if entity @e[type=minecraft:wither_skeleton,x=0,y=64,z=0,distance=..4] run say OVERWORLD_DARK_CONVERTED")
    echo "$converted"
    kept=$(ctl command "execute if entity @e[type=minecraft:skeleton,x=0,y=64,z=0,distance=..4] run say OVERWORLD_DARK_STILL_SKELETON")
    echo "$kept"
    if [ "$ALLBIOMES_SELFTEST" = 1 ]; then
        case "$converted" in
            *OVERWORLD_DARK_CONVERTED*)
                fail "ALLBIOMES_SELFTEST: the dark Overworld skeleton DID convert at chance 1.0, but this leg expects it not to"
                ;;
        esac
        fail "ALLBIOMES_SELFTEST: the dark Overworld skeleton did not convert either way: $converted"
    fi
    expect OVERWORLD_DARK_CONVERTED "$converted"
    case "$kept" in
        *OVERWORLD_DARK_STILL_SKELETON*) fail "both a wither skeleton and the original skeleton are at the summon point: $kept" ;;
    esac
    equipment=$(ctl command 'data get entity @e[type=minecraft:wither_skeleton,x=0,y=64,z=0,distance=..4,limit=1] equipment')
    echo "dark-converted equipment: $equipment"
    case "$equipment" in
        *minecraft:bow*) ;;
        *) fail "the dark-converted skeleton has no bow: $equipment" ;;
    esac
    ctl command "kill @e[type=minecraft:wither_skeleton]" >/dev/null
    sleep 1

    # Dark + chance 0.0 (config rewritten; the port re-reads it on the next
    # spawn): the same skeleton stays a skeleton. The roll is a strict `<`
    # upstream, so 0.0 never passes.
    echo "== allbiomes: dark Overworld skeleton at chance 0.0 =="
    printf 'shard_drop_chance = 1.0\ngive_bows = true\ndelete_swords = true\nconvert_all_biomes = true\nall_biomes_chance = 0.0\n' > "$CONFIG"
    sleep 2
    ctl command "summon minecraft:skeleton 0 64 0" >/dev/null
    sleep 2
    kept=$(ctl command "execute if entity @e[type=minecraft:skeleton,x=0,y=64,z=0,distance=..4] run say OVERWORLD_DARK_KEPT")
    echo "$kept"
    expect OVERWORLD_DARK_KEPT "$kept"
    converted=$(ctl command "execute if entity @e[type=minecraft:wither_skeleton,x=0,y=64,z=0,distance=..4] run say OVERWORLD_DARK_CONVERTED_AT_ZERO")
    echo "$converted"
    case "$converted" in
        *OVERWORLD_DARK_CONVERTED_AT_ZERO*) fail "the dark skeleton converted at chance 0.0: $converted" ;;
    esac
    ctl command "kill @e[type=minecraft:skeleton]" >/dev/null
    sleep 1

    # Key off in the dark: Nether-only conversion, as before this slice.
    echo "== allbiomes: dark Overworld skeleton with the key off =="
    printf 'shard_drop_chance = 1.0\ngive_bows = true\ndelete_swords = true\nconvert_all_biomes = false\nall_biomes_chance = 1.0\n' > "$CONFIG"
    sleep 2
    ctl command "summon minecraft:skeleton 0 64 0" >/dev/null
    sleep 2
    kept=$(ctl command "execute if entity @e[type=minecraft:skeleton,x=0,y=64,z=0,distance=..4] run say OVERWORLD_DARK_KEYOFF_KEPT")
    echo "$kept"
    expect OVERWORLD_DARK_KEYOFF_KEPT "$kept"
    ctl command "kill @e[type=minecraft:skeleton]" >/dev/null
    sleep 1

    # Bright control: key on at chance 1.0, but in the open at noon the raw
    # brightness is 15 (>= 9), so the skeleton stays.
    echo "== allbiomes: bright Overworld skeleton at chance 1.0 (open air, noon) =="
    printf 'shard_drop_chance = 1.0\ngive_bows = true\ndelete_swords = true\nconvert_all_biomes = true\nall_biomes_chance = 1.0\n' > "$CONFIG"
    sleep 2
    ctl tp 6 64 0
    sleep 1
    ctl command "summon minecraft:skeleton 6 64 0" >/dev/null
    sleep 2
    kept=$(ctl command "execute if entity @e[type=minecraft:skeleton,x=6,y=64,z=0,distance=..4] run say OVERWORLD_BRIGHT_KEPT")
    echo "$kept"
    expect OVERWORLD_BRIGHT_KEPT "$kept"
    converted=$(ctl command "execute if entity @e[type=minecraft:wither_skeleton,x=6,y=64,z=0,distance=..4] run say OVERWORLD_BRIGHT_CONVERTED")
    echo "$converted"
    case "$converted" in
        *OVERWORLD_BRIGHT_CONVERTED*) fail "the bright skeleton converted at raw brightness >= 9: $converted" ;;
    esac
    ctl quit >/dev/null 2>&1 || true
    sleep 2
    trap - EXIT
    rm -rf "$SCRATCH" 2>/dev/null || true
    echo "PASS: wstweaks allbiomes (dark Overworld skeleton converts at chance 1.0, kept at 0.0 and with the key off, bright kept)"
    echo "EXIT:0"
    exit 0
}

# LOGSURFACE=1: config logging leg. Distinctive values are written before
# launch; the load line must appear in the game log (drained at
# server_started) naming exactly those values. A mid-session edit plus one
# summon (mob_spawned re-reads the config) must add exactly one re-read line
# naming the new values, and nothing else may log: two [wstweaks] lines total.
logsurface_leg() {
    echo "== logsurface: distinctive config values written before launch =="
    printf 'shard_drop_chance = 0.25\ngive_bows = false\ndelete_swords = false\nconvert_all_biomes = true\nall_biomes_chance = 0.5\n' > "$CONFIG"
    echo "config before launch:"; cat "$CONFIG"
    launch "$WORLD"
    locate_config
    # Deliberately no rewrite of the located file here (unlike the other legs):
    # a rewrite would itself be a mid-session edit and log a re-read line.
    sleep 2
    ctl command "time set noon" >/dev/null
    ctl command "weather clear" >/dev/null
    ctl command "fill -10 63 -10 10 63 10 minecraft:stone" >/dev/null
    ctl command "fill -10 64 -10 10 72 10 minecraft:air" >/dev/null
    ctl command "kill @e[type=!player]" >/dev/null
    ctl tp 0 64 0
    sleep 1

    GAMELOG="$SCRATCH/game/logs/latest.log"
    [ -f "$GAMELOG" ] || fail "logsurface: game log missing: $GAMELOG"
    echo "-- [wstweaks] game-log lines after boot:"
    grep -a '\[wstweaks\]' "$GAMELOG" || true
    load_line='config wstweaks.toml loaded (shard_drop_chance=0.25, give_bows=false, delete_swords=false, convert_all_biomes=true, all_biomes_chance=0.5)'
    n_load=$(grep -a -c -F "$load_line" "$GAMELOG" || true)
    echo "logsurface load lines: $n_load (want 1)"
    [ "$n_load" = 1 ] || fail "logsurface: want exactly 1 load line naming the launched values, got $n_load"

    # Mid-session edit (shard_drop_chance 0.25 -> 0.5), then one summon: the
    # spawn's config re-read is the moment the new values are logged.
    echo "== logsurface: mid-session edit shard_drop_chance=0.5, then one summon =="
    # Atomic write (tmp + rename): a truncating `>` bumps the mtime twice
    # (truncate, then write) and an ambient spawn between the two logged a
    # duplicate re-read (measured in the first selftest run: 2 identical
    # lines in one second). One rename, one mtime, one line.
    printf 'shard_drop_chance = 0.5\ngive_bows = false\ndelete_swords = false\nconvert_all_biomes = true\nall_biomes_chance = 0.5\n' > "$CONFIG.logsurface-tmp"
    mv "$CONFIG.logsurface-tmp" "$CONFIG"
    sleep 2
    ctl command "summon minecraft:skeleton 3 64 0" >/dev/null
    sleep 2

    echo "-- [wstweaks] game-log lines after the edit + summon:"
    grep -a '\[wstweaks\]' "$GAMELOG" || true
    reload_line='config wstweaks.toml re-read (shard_drop_chance=0.5, give_bows=false, delete_swords=false, convert_all_biomes=true, all_biomes_chance=0.5)'
    n_reload=$(grep -a -c -F "$reload_line" "$GAMELOG" || true)
    n_total=$(grep -a -c '\[wstweaks\]' "$GAMELOG" || true)
    echo "logsurface re-read lines: $n_reload (want 1); total [wstweaks] lines: $n_total (want 2)"
    if [ "$LOGSURFACE_SELFTEST" = 1 ]; then
        if [ "$n_reload" -ge 1 ]; then
            fail "LOGSURFACE_SELFTEST: the re-read line DID appear ($n_reload), but this leg expects it not to"
        fi
        fail "LOGSURFACE_SELFTEST: the re-read line did not appear either way ($n_reload)"
    fi
    [ "$n_reload" = 1 ] || fail "logsurface: want exactly 1 re-read line naming the edited values, got $n_reload"
    [ "$n_total" = 2 ] || fail "logsurface: want exactly 2 [wstweaks] log lines total (load + re-read, no per-event spam), got $n_total"
    load_ln=$(grep -a -n -F "$load_line" "$GAMELOG" | head -1 | cut -d: -f1)
    reload_ln=$(grep -a -n -F "$reload_line" "$GAMELOG" | head -1 | cut -d: -f1)
    echo "logsurface log line numbers: load=$load_ln re-read=$reload_ln (want load < re-read)"
    [ "$load_ln" -lt "$reload_ln" ] || fail "logsurface: the load line ($load_ln) is not before the re-read line ($reload_ln)"
    ctl quit >/dev/null 2>&1 || true
    sleep 2
    trap - EXIT
    rm -rf "$SCRATCH" 2>/dev/null || true
    echo "PASS: wstweaks logsurface (boot load line + mid-session re-read line in the game log, exactly 2 [wstweaks] lines)"
    echo "EXIT:0"
    exit 0
}

# BLADEFIREWORKS=1: the labelled-hit skull leg. Upstream's blade beheading
# is a 150-damage `minecraft:fireworks` hit at 1 health
# (`ImmolationBladeItem.java:23-24`) and the guaranteed skull keys on that
# label (`WSTLootModifier.java:34,38-40`: a skeleton skull for any
# AbstractSkeleton besides the exact wither skeleton). The differential is
# the same mob killed ordinarily: parsed skeleton_skull stacks 0. The blade
# kill must drop exactly 1 stack (parsed), not merely at least one.
bladefireworks_leg() {
    echo "== bladefireworks: arena =="
    launch "$WORLD"
    locate_config
    ctl command "time set noon" >/dev/null
    ctl command "weather clear" >/dev/null
    ctl command "difficulty normal" >/dev/null
    ctl command "fill -10 63 -10 10 63 10 minecraft:stone" >/dev/null
    ctl command "fill -10 64 -10 10 72 10 minecraft:air" >/dev/null
    ctl command "kill @e[type=!player]" >/dev/null
    ctl tp 0 64 0
    sleep 1

    echo "== bladefireworks: ordinary skeleton death drops no skull (differential) =="
    ctl command "summon minecraft:skeleton 2 64 0 {NoAI:1b}" >/dev/null
    sleep 1
    ctl command "kill @e[type=minecraft:skeleton]" >/dev/null
    sleep 2
    items=$(ctl entities 10 item)
    echo "-- ordinary skeleton death items:"; echo "$items"
    n_ordinary=$(count_items "$items" minecraft:skeleton_skull)
    echo "ordinary death skeleton_skull stacks: $n_ordinary (want 0)"
    [ "$n_ordinary" -eq 0 ] || fail "an ordinary skeleton death dropped a skeleton skull: $items"

    echo "== bladefireworks: blade kill drops exactly minecraft:skeleton_skull x1 =="
    ctl command "kill @e[type=minecraft:item]" >/dev/null
    sleep 1
    ctl command "summon minecraft:skeleton 2 64 0 {NoAI:1b}" >/dev/null
    sleep 1
    skeleton=$(mob_id_near skeleton 3)
    [ -n "$skeleton" ] || fail "no skeleton at the summon point for the labelled blade kill"
    ctl give wstweaks:immolation_blade 1 >/dev/null || fail "cannot give the blade"
    sleep 1
    ctl select wstweaks:immolation_blade >/dev/null || fail "cannot select the blade"
    echo "bladefireworks target: id=$skeleton"
    ctl attack "$skeleton" >/dev/null || fail "the blade swing missed the skeleton"
    echo "bladefireworks held after the swing: $(ctl inventory | jq -c '{selected, held}')"
    echo "skeletons after the swing: $(ctl entities 10 skeleton | jq -c '[.entities[] | {id, health, distance}]')"
    # Step away at once: a skull scattered to the player's feet is picked
    # up during the wait and the ground query then reads 0 (measured, one
    # run in four: bone/arrow on the ground, no skull, no inventory read).
    # From 8 blocks away the drops stay on the ground; the query radius
    # below covers the summon point from there, and the inventory count
    # is printed so a pickup would still be visible in the log.
    ctl tp 0 64 8 >/dev/null || fail "cannot step away after the swing"
    sleep 5
    items=$(ctl entities 16 item)
    echo "-- blade-killed skeleton items:"; echo "$items"
    inv_skull=$(ctl inventory | jq -r '(.counts["minecraft:skeleton_skull"] // 0)')
    echo "inventory skeleton_skull count after the wait: $inv_skull (want 0)"
    n_skull=$(count_items "$items" minecraft:skeleton_skull)
    echo "blade kill skeleton_skull stacks: $n_skull (want exactly 1)"
    if [ "$BLADEFIREWORKS_SELFTEST" = 1 ]; then
        if [ "$n_skull" -eq 1 ]; then
            fail "BLADEFIREWORKS_SELFTEST: the blade kill DID drop exactly 1 minecraft:skeleton_skull stack, but this leg expects it not to"
        fi
        fail "BLADEFIREWORKS_SELFTEST: the blade kill did not drop exactly 1 skeleton_skull either way ($n_skull stacks)"
    fi
    [ "$n_skull" -eq 1 ] || fail "the labelled blade kill did not drop exactly 1 minecraft:skeleton_skull ($n_skull stacks): $items"
    ctl quit >/dev/null 2>&1 || true
    sleep 2
    trap - EXIT
    rm -rf "$SCRATCH" 2>/dev/null || true
    echo "PASS: wstweaks bladefireworks (ordinary death skeleton_skull stacks 0, labelled blade kill exactly 1)"
    echo "EXIT:0"
    exit 0
}

echo "== launch (world WsTweaksE2E, game $GAME) =="
if [ "$CONTROL" = 1 ]; then control_leg; fi
if [ "$CONFIGKEYS" = 1 ]; then configkeys_leg; fi
if [ "$DELETESWORDS" = 1 ]; then deleteswords_leg; fi
if [ "$ALLBIOMES" = 1 ]; then allbiomes_leg; fi
if [ "$LOGSURFACE" = 1 ]; then logsurface_leg; fi
if [ "$BLADEFIREWORKS" = 1 ]; then bladefireworks_leg; fi
launch
locate_config
ctl command "time set noon"
ctl command "weather clear"
ctl command "difficulty normal"
# The scenario builds its own arena: a 21x21 stone floor at y=63 with clear air
# above, so the site does not depend on what the seed put at (0, 64, 0). Without
# it the ground height (and so the drop items' y) moved between runs.
echo "== site: floor at y=63, clear air above =="
ctl command "fill -10 63 -10 10 63 10 minecraft:stone"
ctl command "fill -10 64 -10 10 72 10 minecraft:air"
ctl command "kill @e[type=!player]"
ctl tp 0 64 0
sleep 1

echo "== nether: force-load the spawn chunk and build the same floor =="
ctl command "execute in minecraft:the_nether run forceload add 0 0"
sleep 5
ctl command "execute in minecraft:the_nether run fill -8 63 -8 8 63 8 minecraft:stone"
ctl command "execute in minecraft:the_nether run fill -8 64 -8 8 70 8 minecraft:air"
ctl command "kill @e[type=!player]"
ctl tp 0 64 0
sleep 1

echo "== conversion: Nether skeleton -> wither skeleton =="
ctl command "execute in minecraft:the_nether run summon minecraft:skeleton 0 64 0"
sleep 1
out=$(ctl command "execute in minecraft:the_nether if entity @e[type=minecraft:wither_skeleton,x=0,y=64,z=0,distance=..4] run say NETHER_CONVERTED")
echo "$out"
if [ "$WANT_CONVERTED" = 1 ]; then
    expect NETHER_CONVERTED "$out"
else
    case "$out" in
        *NETHER_CONVERTED*) fail "NEGATIVE: the Nether skeleton converted, but this leg expects it not to (selftest, must fail)" ;;
    esac
    echo "NEGATIVE leg reached the conversion assertion as designed"
fi
# `Give Bows` (default true): the replacement holds a fresh bow
# (`WSTEvents.java:39-42`), read from the entity's saved equipment.
equipment=$(ctl command 'execute in minecraft:the_nether run data get entity @e[type=minecraft:wither_skeleton,x=0,y=64,z=0,distance=..4,limit=1] equipment')
echo "converted equipment: $equipment"
case "$equipment" in
    *minecraft:bow*) ;;
    *) fail "the converted skeleton has no bow: $equipment" ;;
esac

echo "== conversion: Nether stray -> wither skeleton =="
# Remove the skeleton's replacement first: a wither skeleton left at (0,64,0)
# would satisfy the check below even if the stray never converted.
ctl command "execute in minecraft:the_nether run kill @e[type=minecraft:wither_skeleton]"
sleep 1
ctl command "execute in minecraft:the_nether run summon minecraft:stray 0 64 0"
sleep 1
left=$(ctl command "execute in minecraft:the_nether if entity @e[type=minecraft:stray,x=0,y=64,z=0,distance=..4] run say STRAY_LEFT_BEHIND")
case "$left" in
    *STRAY_LEFT_BEHIND*) echo "FAIL: Nether stray was not converted: $left" >&2; exit 1 ;;
esac
out=$(ctl command "execute in minecraft:the_nether if entity @e[type=minecraft:wither_skeleton,x=0,y=64,z=0,distance=..4] run say STRAY_CONVERTED")
echo "$out"
expect STRAY_CONVERTED "$out"
ctl command "execute in minecraft:the_nether run kill @e[type=minecraft:wither_skeleton]"
sleep 1

echo "== control: Overworld skeleton stays a skeleton =="
ctl command "summon minecraft:skeleton 3 64 0"
sleep 1
out=$(ctl command "execute if entity @e[type=minecraft:skeleton,x=3,y=64,z=0,distance=..4] run say OVERWORLD_KEPT")
echo "$out"
expect OVERWORLD_KEPT "$out"
ctl command "kill @e[type=minecraft:skeleton]"

echo "== content: both items are giveable =="
ctl give wstweaks:fragment 1 >/dev/null || fail "cannot give wstweaks:fragment"
ctl give wstweaks:immolation_blade 1 >/dev/null || fail "cannot give wstweaks:immolation_blade"
ctl give wstweaks:blaze_blade 1 >/dev/null || fail "cannot give wstweaks:blaze_blade"
ctl give wstweaks:lava_blade 1 >/dev/null || fail "cannot give wstweaks:lava_blade"
ctl give minecraft:wooden_sword 1 >/dev/null || fail "cannot give the control sword"
sleep 1
inv=$(ctl inventory)
echo "$inv"
fragments=$(printf '%s' "$inv" | jq -r '(.counts["wstweaks:fragment"] // 0)')
blades=$(printf '%s' "$inv" | jq -r '(.counts["wstweaks:immolation_blade"] // 0)')
blaze=$(printf '%s' "$inv" | jq -r '(.counts["wstweaks:blaze_blade"] // 0)')
lava=$(printf '%s' "$inv" | jq -r '(.counts["wstweaks:lava_blade"] // 0)')
[ "$fragments" -ge 1 ] || fail "wstweaks:fragment is missing from the inventory"
[ "$blades" -ge 1 ] || fail "wstweaks:immolation_blade is missing from the inventory"
[ "$blaze" -ge 1 ] || fail "wstweaks:blaze_blade is missing from the inventory"
[ "$lava" -ge 1 ] || fail "wstweaks:lava_blade is missing from the inventory"
echo "inventory: fragment=$fragments blade=$blades blaze_blade=$blaze lava_blade=$lava"
# Blade stat keys, default leg: no setting files were written, so every blade
# id reports the upstream default max_damage 4096 in the parsed inventory.
for bid in wstweaks:immolation_blade wstweaks:blaze_blade wstweaks:lava_blade; do
    bmd=$(stack_field "$inv" "$bid" max_damage)
    bdl=$(stack_field "$inv" "$bid" durability_left)
    echo "default blade $bid: max_damage=$bmd durability_left=$bdl (want 4096)"
    [ "$bmd" = "4096" ] || fail "default config: $bid max_damage is '$bmd', want 4096"
done

echo "== drop cleanup: fresh undamaged bow is not dropped =="
# Control: a zombie (not skeleton family) keeps the identical fresh bow, so
# the equipment drop and its forced chance are known to work in this build.
# `NoAI` keeps the control and the test mobs where they were summoned, in
# reach of the query.
ctl command "summon minecraft:zombie 5 64 0 {$FRESH_BOW,NoAI:1b}"
sleep 1
ctl command "kill @e[type=minecraft:zombie]"
sleep 2
control=$(ctl entities 12 item)
echo "-- zombie control items:"; echo "$control"
expect minecraft:bow "$control"

ctl command "kill @e[type=minecraft:item]"
sleep 1

# Three wither skeletons with the same fresh bow: the port removes each bow
# from the rolled drops, so the ground must hold bones/coal (or nothing) but
# never a bow.
for x in 4 5 6; do
    ctl command "summon minecraft:wither_skeleton $x 64 0 {$FRESH_BOW,NoAI:1b}"
done
sleep 1
ctl command "kill @e[type=minecraft:wither_skeleton]"
sleep 2
echo "-- dropped items near (no minecraft:bow expected):"
items=$(ctl entities 8 item)
echo "$items"
wide=$(ctl entities 12 item)
[ "$wide" = "$items" ] || echo "(radius 12) $wide"
case "$items$wide" in
    *minecraft:bow*) echo "FAIL: a cleaned fresh bow was dropped: $wide" >&2; exit 1 ;;
esac

echo "== fragment: Shard Drop Chance=1 drops one =="
ctl command "kill @e[type=minecraft:item]"
for x in 4 5 6; do
    ctl command "summon minecraft:wither_skeleton $x 64 0 {NoAI:1b}"
done
sleep 1
ctl command "kill @e[type=minecraft:wither_skeleton]"
sleep 2
items=$(ctl entities 12 item)
echo "$items"
chance_one=$(count_items "$items" wstweaks:fragment)
echo "fragments at chance 1: $chance_one"
[ "$chance_one" -ge 1 ] || fail "no fragment dropped at Shard Drop Chance=1"

echo "== fragment: Shard Drop Chance=0 drops none =="
printf 'shard_drop_chance = 0.0\n' > "$CONFIG"
sleep 2
ctl command "kill @e[type=minecraft:item]"
for x in 4 5 6; do
    ctl command "summon minecraft:wither_skeleton $x 64 0 {NoAI:1b}"
done
sleep 1
ctl command "kill @e[type=minecraft:wither_skeleton]"
sleep 2
items=$(ctl entities 12 item)
echo "$items"
chance_zero=$(count_items "$items" wstweaks:fragment)
echo "fragments at chance 0: $chance_zero"
[ "$chance_zero" -eq 0 ] || fail "a fragment dropped at Shard Drop Chance=0"

echo "== conversion: Give Bows=false leaves the converted mob bare =="
printf 'shard_drop_chance = 1.0\ngive_bows = false\n' > "$CONFIG"
sleep 2
ctl command "execute in minecraft:the_nether run kill @e[type=minecraft:wither_skeleton]"
sleep 1
ctl command "execute in minecraft:the_nether run summon minecraft:skeleton 0 64 0"
sleep 2
bare=$(ctl command "execute in minecraft:the_nether if entity @e[type=minecraft:wither_skeleton,x=0,y=64,z=0,distance=..4] run say CONVERTED_BARE")
echo "$bare"
expect CONVERTED_BARE "$bare"
equipment=$(ctl command 'execute in minecraft:the_nether run data get entity @e[type=minecraft:wither_skeleton,x=0,y=64,z=0,distance=..4,limit=1] equipment')
echo "bare equipment: $equipment"
case "$equipment" in
    *minecraft:bow*) fail "Give Bows=false still equipped a bow: $equipment" ;;
esac
ctl command "execute in minecraft:the_nether run kill @e[type=minecraft:wither_skeleton]"
printf 'shard_drop_chance = 1.0\n' > "$CONFIG"
sleep 2

echo "== spawn-stage probe: named Nether skeleton (CustomName discriminator) =="
# Verbatim probe from the spawn-stage slice: a finalize-stage conversion
# would keep the summoned mob's CustomName/PersistenceRequired; the current
# mob_spawned discard-and-respawn cannot. The replies are quoted verbatim
# and the outcome recorded either way (blocked surface re-gated at 7ec3f5b: absent).
ctl command "execute in minecraft:the_nether run summon minecraft:skeleton 0 64 0 {CustomName:'\"WsProbe\"',PersistenceRequired:1b}"
sleep 1
probe_converted=$(ctl command "execute in minecraft:the_nether if entity @e[type=minecraft:wither_skeleton,x=0,y=64,z=0,distance=..4] run say PROBE_CONVERTED")
echo "$probe_converted"
expect PROBE_CONVERTED "$probe_converted"
probe_name=$(ctl command 'execute in minecraft:the_nether run data get entity @e[type=minecraft:wither_skeleton,x=0,y=64,z=0,distance=..4,limit=1] CustomName')
echo "probe CustomName reply: $probe_name"
probe_persist=$(ctl command 'execute in minecraft:the_nether run data get entity @e[type=minecraft:wither_skeleton,x=0,y=64,z=0,distance=..4,limit=1] PersistenceRequired')
echo "probe PersistenceRequired reply: $probe_persist"
case "$probe_name" in
    *WsProbe*) fail "CustomName survived conversion: $probe_name (a finalize-stage type surface exists and this slice is unblocked)" ;;
esac
echo "probe outcome: converted, CustomName did NOT survive (discard-and-respawn; blocked(UnspawnedMobEdits::set_kind))"
ctl command "execute in minecraft:the_nether run kill @e[type=minecraft:wither_skeleton]"
sleep 1

echo "== blade: sets an iron golem on fire, a wooden sword does not =="
ctl command "kill @e[type=minecraft:wither_skeleton]"
ctl command "kill @e[type=minecraft:skeleton]"
ctl command "kill @e[type=minecraft:zombie]"
ctl command "kill @e[type=minecraft:iron_golem]"
ctl command "kill @e[type=minecraft:item]"
# The player is on the ground (~y=56), so put a platform at y=63 and stand on
# it at y=64: the test mobs are summoned at y=64 and must be in attack reach.
ctl fill -6 63 -6 8 63 8 minecraft:stone
ctl tp 0 64 0
ctl command "summon minecraft:iron_golem 2 64 0 {NoAI:1b}"
sleep 1
golem=$(mob_id iron_golem)
[ -n "$golem" ] || fail "no iron golem to hit with the blade"
ctl select wstweaks:immolation_blade >/dev/null || fail "cannot select the blade"
before=$(mob_health iron_golem)
[ -n "$before" ] || fail "no health reading for the blade golem"
ctl attack "$golem" >/dev/null || fail "the blade swing missed the golem"
sleep 1
after_hit=$(mob_health iron_golem)
sleep 4
after_fire=$(mob_health iron_golem)
echo "blade golem health: $before -> $after_hit -> $after_fire"
health_lt "$after_hit" "$before" || fail "the blade hit did not damage the golem"
health_lt "$after_fire" "$after_hit" || fail "the blade did not set the golem on fire"

ctl command "kill @e[type=minecraft:iron_golem]"
ctl command "kill @e[type=minecraft:item]"
ctl command "summon minecraft:iron_golem 2 64 0 {NoAI:1b}"
sleep 1
golem=$(mob_id iron_golem)
[ -n "$golem" ] || fail "no iron golem for the wooden-sword control"
ctl select minecraft:wooden_sword >/dev/null || fail "cannot select the wooden sword"
before=$(mob_health iron_golem)
[ -n "$before" ] || fail "no health reading for the wooden-sword golem"
ctl attack "$golem" >/dev/null || fail "the wooden-sword swing missed the golem"
sleep 1
after_hit=$(mob_health iron_golem)
sleep 4
after_fire=$(mob_health iron_golem)
echo "wooden-sword golem health: $before -> $after_hit -> $after_fire"
health_lt "$after_hit" "$before" || fail "the wooden sword did not damage the golem"
health_eq "$after_fire" "$after_hit" || fail "the wooden sword set the golem on fire"

echo "== blade alias: wstweaks:blaze_blade ignites a NoAI iron golem =="
ctl command "kill @e[type=minecraft:iron_golem]"
ctl command "kill @e[type=minecraft:item]"
ctl command "summon minecraft:iron_golem 2 64 0 {NoAI:1b}"
sleep 1
golem=$(mob_id iron_golem)
[ -n "$golem" ] || fail "no iron golem to hit with the alias blade"
ctl select wstweaks:blaze_blade >/dev/null || fail "cannot select wstweaks:blaze_blade"
before=$(mob_health iron_golem)
[ -n "$before" ] || fail "no health reading for the blaze_blade golem"
ctl attack "$golem" >/dev/null || fail "the blaze_blade swing missed the golem"
sleep 1
after_hit=$(mob_health iron_golem)
sleep 4
after_fire=$(mob_health iron_golem)
echo "blaze_blade golem health: $before -> $after_hit -> $after_fire"
if [ "$ALIAS_SELFTEST" = 1 ] || [ "$SELFTEST" = 1 ]; then
    if health_lt "$after_fire" "$after_hit"; then
        fail "ALIAS_SELFTEST: blaze_blade DID ignite the golem ($before -> $after_hit -> $after_fire), but this leg expects it not to"
    fi
    fail "ALIAS_SELFTEST: blaze_blade did not ignite the golem either way ($before -> $after_hit -> $after_fire)"
else
    health_lt "$after_hit" "$before" || fail "the blaze_blade hit did not damage the golem"
    health_lt "$after_fire" "$after_hit" || fail "the blaze_blade did not set the golem on fire"
fi

echo "== blade: a blade kill guarantees a skeleton skull =="
# Control: an ordinary death of the same mob drops no skeleton skull (vanilla
# skeletons only drop one from a charged creeper).
ctl command "kill @e[type=minecraft:iron_golem]"
ctl command "kill @e[type=minecraft:skeleton]"
ctl command "kill @e[type=minecraft:item]"
ctl command "summon minecraft:skeleton 2 64 0 {NoAI:1b}"
sleep 1
ctl command "kill @e[type=minecraft:skeleton]"
sleep 2
items=$(ctl entities 10 item)
echo "-- ordinary skeleton death items:"; echo "$items"
[ "$(count_items "$items" minecraft:skeleton_skull)" -eq 0 ] \
    || fail "an ordinary skeleton death dropped a skeleton skull"

ctl command "kill @e[type=minecraft:item]"
ctl command "summon minecraft:skeleton 2 64 0 {NoAI:1b}"
sleep 1
skeleton=$(mob_id_near skeleton 3)
[ -n "$skeleton" ] || fail "no skeleton at the summon point for the blade beheading"
ctl select wstweaks:immolation_blade >/dev/null || fail "cannot select the blade"
echo "blade phase target: id=$skeleton"
ctl attack "$skeleton" >/dev/null || fail "the blade swing missed the skeleton"
echo "blade phase held after the swing: $(ctl inventory | jq -c '{selected, held}')"
echo "skeletons after the swing: $(ctl entities 10 skeleton | jq -c '[.entities[] | {id, health, distance}]')"
# The blade sets health 1 and kills; give the death/loot tick (and, if the
# instant kill lost a race, the fire) time to land before reading the drops.
sleep 5
items=$(ctl entities 10 item)
echo "-- blade-killed skeleton items:"; echo "$items"
n_blade_skull=$(count_items "$items" minecraft:skeleton_skull)
echo "blade kill skeleton_skull stacks: $n_blade_skull (want exactly 1)"
[ "$n_blade_skull" -eq 1 ] \
    || fail "the blade kill did not drop exactly 1 skeleton skull ($n_blade_skull stacks)"

echo "== recipes: offscreen craft proof (menu clicks need a renderer) =="
ctl quit >/dev/null 2>&1 || true
sleep 5
launch_rendered
ctl command "setblock -8 64 -8 minecraft:crafting_table" >/dev/null
ctl tp -8.5 64 -6.5
sleep 1
SHOTS=${SHOT_DIR:-/tmp/opencode/wstweaks-shots}
mkdir -p "$SHOTS"
timeout 900 python3 "$PORT/tools/craft_check.py" "$SOCK" "$CTL" -8 64 -8 "$SHOTS/recipes-craft.png" \
    || fail "the carried recipes did not craft"
ctl quit >/dev/null 2>&1 || true
sleep 2

ctl quit >/dev/null 2>&1 || true
sleep 2
trap - EXIT
rm -rf "$SCRATCH" 2>/dev/null || true
echo "done: nether skeleton + stray converted, overworld skeleton kept, items giveable, fragment chance 1 -> drop / chance 0 -> none, blade burns but wooden sword does not, blaze_blade alias ignites, blade kill beheads a skeleton, both carried recipes crafted"
echo "PASS: wstweaks recut 7ec3f5b (conversion with a fresh bow and Give Bows=false bare, cleanup, fragment chance 1/0, blade fire differential, blaze_blade alias fire, blade beheading, carried recipes crafted)"
echo "EXIT:0"
