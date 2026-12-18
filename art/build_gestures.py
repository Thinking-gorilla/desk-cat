"""Compile the new action poses after art/build_styles.py has built the base frames.

uv run --with pillow,numpy,opencv-python-headless art/build_gestures.py
"""

import numpy as np
from PIL import Image

from build_styles import GRID_X, GRID_Y, OUTPUT, SOURCES, bounds, premultiplied, read_tiles, register, remap, rgba_image


GROUPS = {
    "original": ("realistic", "animated", "scout", "tangerine"),
    "storybook": ("ink", "moss", "cobalt", "peach"),
}
POSES = ("side", "belly", "sniff", "peek", "chase", "pivot")


def move_region(frame, x, y, width, depth, dx, dy):
    """Move just one part of the head with a soft falloff towards the body."""
    distance = ((GRID_X - x) / width) ** 2 + ((GRID_Y - y) / depth) ** 2
    weight = np.clip(1 - distance, 0, 1) ** 2
    delta = np.stack((weight * -dx, weight * -dy), -1).astype(np.float32)
    return rgba_image(remap(premultiplied(frame), delta))


def ear_frames(sit):
    _, top, _, base = bounds(sit)
    height = base - top
    alpha = np.asarray(sit)[..., 3]
    _, xs = np.where(alpha[top:round(top + height * 0.115)] >= 125)
    tip_x = np.percentile(xs, 86)
    return [move_region(sit, tip_x, top + height * 0.045, height * 0.20, height * 0.22,
                        height * sway, height * sway * 0.45) for sway in (0, 0.028, 0.059)]


def compile_style(style, tiles):
    directory = OUTPUT / style

    def guide(name):
        with Image.open(directory / f"{name}.png") as im:
            return im.convert("RGBA")

    sit = guide("sit_0")
    bed = guide("sleep_0")
    standing = guide("turn_0")
    side = register(tiles["side"], bed, preserve_aspect=True)
    belly = register(tiles["belly"], bed, preserve_aspect=True)
    rolling = register(tiles["belly"].rotate(-11, Image.Resampling.BICUBIC, expand=True), bed, preserve_aspect=True)
    sniff = register(tiles["sniff"], sit, preserve_aspect=True)
    a, b, c, d = bounds(sniff)
    height = d - b
    sniffing = [move_region(sniff, c - (c - a) * 0.18, b + height * 0.28,
                            height * 0.32, height * 0.36, height * lift * 0.5, -height * lift)
                for lift in (0, 0.018, 0.035, 0.055)]
    peek = register(tiles["peek"], guide("land_0"), preserve_aspect=True)
    a, b, c, d = bounds(peek)
    height = d - b
    raised_head = move_region(peek, c - (c - a) * 0.12, b + height * 0.72,
                              height * 0.55, height * 0.65, -height * 0.06, -height * 0.13)
    chase = [register(tiles[name], standing, preserve_aspect=True) for name in ("chase", "pivot")]
    sheets = {"ear": ear_frames(sit), "sniff": sniffing, "roll": [side, rolling, belly],
              "chase": chase, "peek": [raised_head, peek]}
    for sheet, frames in sheets.items():
        for index, frame in enumerate(frames):
            frame.save(directory / f"{sheet}_{index}.png", optimize=True)
    print(f"{style}: {sum(map(len, sheets.values()))} action frames")


if __name__ == "__main__":
    for group, styles in GROUPS.items():
        names = [f"{style}-{pose}" for style in styles for pose in POSES]
        tiles = dict(read_tiles(SOURCES / f"gestures-{group}.png", names, columns=len(POSES)))
        for style in styles:
            compile_style(style, {pose: tiles[f"{style}-{pose}"] for pose in POSES})
