#!/usr/bin/env python3
"""Craft wstweaks' carried recipes in a crafting table and assert the result.

Called by tools/e2e.sh from an offscreen (renderer-backed) game - the menu
click path answers "no renderer yet" in a headless one. Uses the harness's
crafting grid (`ctl menu`: slots 100-108 row-major at a crafting table, result
200), gives the ingredients, and asserts:

0. a vanilla recipe first (2 oak planks -> 4 sticks), so a failure below is the
   mod recipe and not the harness;
1. `wstweaks:immolation_blade` from 4 blaze rods, 2 nether stars and a stick
   (upstream `data/wstweaks/recipe/immolation_blade.json`: pattern " LS"/"LSL"/
   "TL "), result id and count 1, taken to the inventory, ingredients consumed;
2. `minecraft:wither_skeleton_skull` from nine `wstweaks:fragment`
   (`wither_skeleton_skull.json`: a full 3x3), same assertions;
3. a wrong pattern (the blade ingredients one cell off) leaves the result
   empty - the differential that shows the assertions read the recipe.

An optional last argument is a screenshot path: the frame is taken while the
blade result is in the crafting grid, for the report's read-open verdict.

Exits 1 with the observed result on the first mismatch.
"""
import json
import subprocess
import sys


def main():
    sock, ctl, x, y, z = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
    shot = sys.argv[6] if len(sys.argv) > 6 else ""

    def run(*args):
        try:
            out = subprocess.run(
                [ctl, "--socket", sock, *args],
                text=True,
                capture_output=True,
                timeout=120,
            )
        except subprocess.TimeoutExpired:
            raise SystemExit(f"ctl {' '.join(args)}: no reply within 120 s")
        try:
            return json.loads(out.stdout)
        except json.JSONDecodeError:
            raise SystemExit(f"ctl {' '.join(args)}: {out.stdout}{out.stderr}")

    def wait(ticks=4):
        run("wait", str(ticks))

    def slots():
        menu = run("menu")
        if "slots" not in menu:
            raise SystemExit(f"no menu is open: {menu}")
        return menu["slots"]

    def find(item):
        for slot in slots():
            stack = slot.get("stack") or {}
            if stack.get("item") == item:
                return slot["slot"]
        raise SystemExit(f"missing ingredient {item} in the inventory")

    def open_table():
        run("look-at-block", x, y, z)
        wait()
        run("interact", x, y, z)
        wait(5)

    def result():
        """The result slot's stack, or None."""
        stack = [s for s in slots() if s["slot"] == 200]
        if not stack or not (stack[0].get("stack") or {}).get("item"):
            return None
        return stack[0]["stack"]

    def take_result():
        run("click-slot", "200")
        wait(5)
        # The click may leave the result on the cursor; deposit it in the first
        # free inventory slot (a no-op when the harness moved it already).
        free = [s for s in slots() if 9 <= s["slot"] < 36 and not s.get("stack")]
        if free:
            run("click-slot", str(free[0]["slot"]))
            wait(5)

    def place(item, mode, targets):
        print(f"place {item} ({mode}) into {targets}", flush=True)
        slot = find(item)
        run("click-slot", str(slot))
        wait(1)
        for target in targets:
            if mode == "right":
                run("click-slot", str(target), "right")
            else:
                run("click-slot", str(target))
            wait(1)
        run("click-slot", str(slot))
        wait(2)

    def counts():
        return run("inventory")["counts"]

    def setup(items):
        print(f"case: {items}", flush=True)
        try:
            run("close")
        except SystemExit:
            pass
        wait(3)
        run("command", "clear @s")
        for item, count in items:
            run("give", item, str(count))
        wait(3)
        open_table()

    def expect(name, got, item, count):
        print(f"{name} ->", json.dumps(got))
        if not got or got.get("item") != item or got.get("count") != count:
            raise SystemExit(f"FAIL: {name}: wanted {item} x{count}, got {json.dumps(got)}")

    def expect_empty(name, got):
        print(f"{name} ->", json.dumps(got))
        if got is not None:
            raise SystemExit(f"FAIL: {name}: the wrong pattern crafted {got['item']}")

    try:
        setup([("minecraft:oak_planks", 2)])
        place("minecraft:oak_planks", "right", ["100", "103"])
        expect("vanilla 2 planks", result(), "minecraft:stick", 4)
        take_result()

        setup([
            ("minecraft:blaze_rod", 4),
            ("minecraft:nether_star", 2),
            ("minecraft:stick", 1),
        ])
        place("minecraft:blaze_rod", "right", ["101", "103", "105", "107"])
        place("minecraft:nether_star", "right", ["102", "104"])
        place("minecraft:stick", "left", ["106"])
        expect("blade", result(), "wstweaks:immolation_blade", 1)
        if shot:
            reply = run("screenshot", shot)
            print(f"screenshot {shot}: {json.dumps(reply)}", flush=True)
        take_result()
        after = counts()
        if not after.get("wstweaks:immolation_blade"):
            raise SystemExit("FAIL: blade: the crafted blade did not reach the inventory")
        for used in ("minecraft:blaze_rod", "minecraft:nether_star", "minecraft:stick"):
            if after.get(used):
                raise SystemExit(f"FAIL: blade: {used} was not consumed ({after[used]} left)")

        setup([("wstweaks:fragment", 9)])
        place("wstweaks:fragment", "right", [str(slot) for slot in range(100, 109)])
        expect("skull", result(), "minecraft:wither_skeleton_skull", 1)
        take_result()
        after = counts()
        if not after.get("minecraft:wither_skeleton_skull"):
            raise SystemExit("FAIL: skull: the crafted skull did not reach the inventory")
        if after.get("wstweaks:fragment"):
            raise SystemExit(f"FAIL: skull: fragments were not consumed ({after['wstweaks:fragment']} left)")

        setup([
            ("minecraft:blaze_rod", 4),
            ("minecraft:nether_star", 2),
            ("minecraft:stick", 1),
        ])
        place("minecraft:blaze_rod", "right", ["100", "103", "105", "107"])
        place("minecraft:nether_star", "right", ["102", "104"])
        place("minecraft:stick", "left", ["106"])
        expect_empty("wrong pattern", result())
        print("recipe PASS: vanilla crafts, blade and skull crafted with their ingredients consumed, and the wrong pattern is empty")
    finally:
        try:
            run("close")
            wait(3)
        except SystemExit:
            pass


if __name__ == "__main__":
    main()
