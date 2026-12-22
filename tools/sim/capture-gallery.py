#!/usr/bin/env python3
"""Capture FreeControl's bar in the local Forever simulator, without running the tests.

    python3 tools/sim/capture-gallery.py            # all cutouts
    python3 tools/sim/capture-gallery.py right left # selected cutouts

Writes tools/sim/out/gallery/<name>.png, RGBA at 4 pixels per bar unit. Keep the
whole 3456 x 1152 image: its centre is the bar anchor, including on other pages.
Filled bars need the Blizzard icons already cached in tools/.icon-cache/.
"""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
OUT = HERE / "out" / "gallery"
IMAGE = "simlab/wow-ui-sim-forever:0.1.41"
SCALE = 4
SIZE = (864 * SCALE, 288 * SCALE)  # includes the whole held set's soft shade
sys.dont_write_bytecode = True
sys.path.insert(0, str(HERE.parent))
import game_icons  # noqa: E402


# Spell IDs, including the spells cast by the items. Use the existing PNG cache only:
# game_icons.icon() and fetch() can go to the network on a cache miss.
SPELLS = {
    "Sinister Strike": 1752, "Eviscerate": 2098, "Slice and Dice": 5171, "Backstab": 53,
    "Gouge": 1776, "Kick": 1766, "Feint": 1966, "Sprint": 2983, "Evasion": 5277,
    "Vanish": 1856, "Cheap Shot": 1833, "Kidney Shot": 408, "Ambush": 8676, "Garrote": 703,
    "Rupture": 1943, "Expose Armor": 8647, "Blind": 2094, "Stealth": 1784, "Sap": 6770,
    "Distract": 1725, "Pick Pocket": 921, "Instant Poison": 8679, "Blade Flurry": 13877,
    "Adrenaline Rush": 13750, "Throw": 2764, "Healing Potion": 17534, "Thistle Tea": 9512,
    "Bandage": 18610, "Mount": 458,
}

# No trigger (D-pad only), LT, RT, both. Within each diamond: left, up, right, down.
# Each filled shot brings a different group of actions to the foreground.
PAGES = {
    1: ["Sinister Strike", "Healing Potion", "Eviscerate", "Slice and Dice",
        "Backstab", "Gouge", "Kick", "Feint", "Sprint", "Evasion", "Adrenaline Rush", "Vanish",
        "Cheap Shot", "Kidney Shot", "Ambush", "Garrote", "Rupture", "Expose Armor", "Blind", "Stealth",
        "Sap", "Distract", "Throw", "Pick Pocket", "Instant Poison", "Bandage", "Mount", "Blade Flurry"],
    2: ["Evasion", "Kidney Shot", "Vanish", "Thistle Tea",
        "Kick", "Backstab", "Blade Flurry", "Instant Poison", "Adrenaline Rush", "Feint", "Mount", "Gouge",
        "Sap", "Distract", "Expose Armor", "Blind", "Sinister Strike", "Slice and Dice", "Stealth", "Eviscerate",
        "Healing Potion", "Throw", "Pick Pocket", "Ambush", "Cheap Shot", "Sprint", "Garrote", "Rupture"],
    3: ["Mount", "Instant Poison", "Gouge", "Feint",
        "Rupture", "Ambush", "Garrote", "Cheap Shot", "Stealth", "Vanish", "Blind", "Sinister Strike",
        "Blade Flurry", "Kick", "Slice and Dice", "Healing Potion", "Eviscerate", "Backstab", "Adrenaline Rush", "Expose Armor",
        "Distract", "Sap", "Bandage", "Throw", "Sprint", "Pick Pocket", "Thistle Tea", "Evasion"],
}

# Page, held set, label style. The empty controls all show the same held set.
SHOTS = {
    "right": (1, 2, "xbox"),
    "left": (2, 1, "xbox"),
    "both": (3, 3, "xbox"),
    "neutral": (1, 0, "xbox"),
    "hold2": (2, 0, "xbox"),
    "hold3": (3, 0, "xbox"),
    "release": (1, 0, "xbox"),
    "controls": (None, 2, "xbox"),
    "playstation": (None, 2, "playstation"),
    "nintendo": (None, 2, "nintendo"),
}
FACE_SPELLS = {"hold2": "Backstab", "hold3": "Evasion", "release": "Sprint"}


def capture(work, name, matte):
    page, held, style = SHOTS[name]
    actions = PAGES.get(page, [])
    ids = ", ".join(str(SPELLS[action]) for action in actions)
    scenario = work / "scenario.lua"
    scenario.write_text(f'local page, held, style = {page or 1}, {held}, "{style}"\n'
                        f'local face = {SPELLS.get(FACE_SPELLS.get(name), "nil")}\n'
                        f'local scale, matte = {SCALE}, {matte}\n'
                        f'local spells = {{ {ids} }}\n' + (HERE / "gallery.lua").read_text())
    out = work / "out"
    command = [HERE / "lab" / "run-sim.sh", "--no-tests", "--settle", "0", "--solo", "--class", "Rogue",
               "--size", f"{SIZE[0]}x{SIZE[1]}", "--filter", "FreeControlBar", "--scenario", scenario,
               "--out", out, work / "FreeControl"]
    run = subprocess.run(command, env=dict(os.environ, SIM_IMAGE=IMAGE), stdout=subprocess.PIPE, text=True)
    # The lab reports scenario errors and missing addon textures as warnings, even on success.
    if run.returncode or "WARN" in run.stdout:
        raise RuntimeError(f"{name}: simulator failed or warned:\n{run.stdout}")
    with Image.open(out / "screenshot.png") as frame:
        if frame.size != SIZE or frame.getpixel((0, 0))[:3] != (255 * matte,) * 3:
            raise RuntimeError(f"{name}: unexpected screenshot size or background")
        return np.asarray(frame.convert("RGB"))


def cutout(black, white):
    """Invert the simulator's linear-light blend, preserving shadows and antialiased edges."""
    srgb = np.arange(256, dtype=np.float32) / 255
    linear = np.where(srgb <= 0.04045, srgb / 12.92, ((srgb + 0.055) / 1.055) ** 2.4)
    # Black gives premultiplied RGB. White adds (1 - alpha) equally to all channels.
    rgb = linear[black]
    through = linear[white] - rgb
    if np.ptp(through, axis=2).max() > 0.05:
        raise RuntimeError("The two simulator frames differ beyond the background")
    alpha = np.clip(1 - through.mean(axis=2, keepdims=True), 0, 1)
    rgb /= np.maximum(alpha, 1 / 255)
    rgb = np.where(rgb <= 0.0031308, 12.92 * rgb, 1.055 * rgb ** (1 / 2.4) - 0.055)
    rgba = np.concatenate((rgb.clip(0, 1), alpha), axis=2)
    image = Image.fromarray(np.rint(rgba * 255).astype(np.uint8))
    bounds = image.getbbox()
    if not bounds or 0 in bounds[:2] or bounds[2] == image.width or bounds[3] == image.height:
        raise RuntimeError(f"Empty or clipped capture: {bounds}")
    return image


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("shots", nargs="*", metavar="SHOT", help=", ".join(SHOTS) + " (default: all)")
    names = parser.parse_args().shots or SHOTS
    for name in names:
        if name not in SHOTS:
            parser.error(f"unknown shot {name!r}; choose from {', '.join(SHOTS)}")

    # Freeze the current working copy once for the whole series, not the last commit.
    with tempfile.TemporaryDirectory(prefix="fc-gallery-") as tmp:
        work = Path(tmp)
        addon = work / "FreeControl"
        shutil.copytree(ROOT / "FreeControl", addon)
        icons = {action for name in names for action in PAGES.get(SHOTS[name][0], [])}
        icons.update(FACE_SPELLS[name] for name in names if name in FACE_SPELLS)
        for action in sorted(icons):
            with Image.open(Path(game_icons.CACHE) / game_icons.FILES[action]) as icon:
                icon.convert("RGBA").save(addon / "Art" / f"Gallery-{SPELLS[action]}.tga")

        OUT.mkdir(parents=True, exist_ok=True)
        print(f"{OUT} ({SIZE[0]}x{SIZE[1]}, {SCALE} px/unit)", flush=True)
        for name in names:
            print(f"Capturing {name}...", flush=True)
            image = cutout(capture(work, name, 0), capture(work, name, 1))
            # The listing builder can be reading an earlier cutout while this runs.
            with tempfile.TemporaryDirectory(dir=OUT) as stage:
                path = Path(stage) / f"{name}.png"
                image.save(path)
                path.replace(OUT / path.name)
            print(f"  {name}.png: bounds {image.getbbox()}", flush=True)


if __name__ == "__main__":
    main()
