"""Compile the style atlases in art/styles into DeskCat animation frames.

uv run --with pillow,numpy,opencv-python-headless art/build_styles.py
"""

from argparse import ArgumentParser
from pathlib import Path

import cv2
import numpy as np
from PIL import Image


ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "art/styles"
GUIDES = ROOT / "Resources/cat"
OUTPUT = ROOT / "Resources/cat-styles"
SIZE = 384  # Same square crop and 3% foot margin as the original 608px frames.
CRAYON_STYLES = ("tangerine", "ink", "moss", "cobalt", "peach")
STYLES = ("realistic", "animated", "scout", *CRAYON_STYLES)
MAIN = (
    "sit_0", "walk_15", "sleep_0", "groom_0",
    "run_0", "run_1", "run_2", "run_3",
    "turn_0", "turn_1", "rise_0", "stretch_2",
    "fall_0", "held_0", "land_0", "swat_0",
)
MOTION = (
    "walk_0", "walk_8", "walk_16", "walk_24",
    "walk_32", "walk_40", "walk_48", "walk_56",
    "groom_1", "groom_2", "groom_3", "stalk_0",
    "stretch_0", "stretch_1", "stretch_3", "stretch_4",
)
EXPRESSIONS = tuple(f"sit_{i}" for i in range(11)) + (None,) * 5
CRAYON = (
    "sit_0", "sit_1", "sit_2", "sit_3", "sit_5", "sit_7",
    "sit_8", "sit_10", "groom_0", "groom_1", "groom_2", "groom_3",
    "walk_0", "walk_10", "walk_20", "walk_30", "walk_40", "walk_50",
    "run_0", "run_1", "run_2", "run_3", "turn_0", "turn_1",
    "fall_0", "held_0", "land_0", "rise_0", "sleep_0", "swat_0",
    "stretch_0", "stretch_1", "stretch_2", "stretch_3", "stretch_4", "stalk_0",
)


def bounds(rgba, threshold=125):
    box = rgba.getchannel("A").point(lambda a: 255 if a >= threshold else 0).getbbox()
    if box is None:
        raise ValueError("Missing sprite silhouette")
    return box


def read_tiles(path, names, columns=4):
    sheet = Image.open(path).convert("RGBA")
    width, height = sheet.size
    rows = len(names) // columns
    for index, name in enumerate(names):
        if name is None:
            continue
        row, col = divmod(index, columns)
        tile = sheet.crop((round(col * width / columns), round(row * height / rows),
                           round((col + 1) * width / columns), round((row + 1) * height / rows)))
        rgba = np.array(tile)
        alpha = rgba[..., 3]
        _, labels, stats, _ = cv2.connectedComponentsWithStats((alpha >= 125).astype(np.uint8))
        if len(stats) < 2:
            raise ValueError(f"{path.name} has no drawing in cell {index + 1}")
        largest = 1 + stats[1:, cv2.CC_STAT_AREA].argmax()
        distance = cv2.distanceTransform((labels != largest).astype(np.uint8), cv2.DIST_L2, 3)
        # Keep the antialiased edge and remove the faint matte beyond the fur or outline.
        alpha[:] = np.where(alpha >= 12, alpha * np.clip((3.8 - distance) / 2.3, 0, 1), 0)
        rgba[alpha == 0] = 0
        yield name, Image.fromarray(rgba)


def register(tile, guide, preserve_aspect=False):
    """Place each drawing on the original frame's foot line and horizontal anchor."""
    x0, y0, x1, y1 = bounds(tile)
    a, b, c, d = bounds(guide)
    sx, sy = (c - a) / (x1 - x0), (d - b) / (y1 - y0)
    if preserve_aspect:
        # Keep the original thumbnail's round or narrow silhouette within the sprite canvas.
        center = (a + c) / 2
        drawable_width = 2 * (min(center, guide.width - center) - 5)
        sx = sy = min(sy, drawable_width / (x1 - x0))
        a = center - (x1 - x0) * sx / 2
    tile = tile.resize((round(tile.width * sx), round(tile.height * sy)), Image.Resampling.LANCZOS)
    frame = Image.new("RGBA", guide.size)
    frame.paste(tile, (round(a - x0 * sx), round(d - y1 * sy)))
    return frame


def premultiplied(image):
    rgba = np.asarray(image).astype(np.float32) / 255
    rgba[..., :3] *= rgba[..., 3:]
    return rgba


def rgba_image(pixels):
    rgba = pixels.copy()
    rgba[..., :3] /= np.maximum(rgba[..., 3:], 1 / 255)
    return Image.fromarray(np.rint(np.clip(rgba, 0, 1) * 255).astype(np.uint8))


def guide_luma(image):
    gray = cv2.cvtColor(np.asarray(image), cv2.COLOR_RGBA2GRAY).astype(np.float32)
    alpha = np.asarray(image)[..., 3] / 255
    return (gray * alpha + 220 * (1 - alpha)).astype(np.uint8)


def deform(pixels, original, target, flow):
    """Follow the movement in the existing animation using the new drawing as texture."""
    delta = flow.calc(target, original, None)
    return remap(pixels, delta)


def remap(pixels, delta):
    return cv2.remap(pixels, GRID_X + delta[..., 0], GRID_Y + delta[..., 1], cv2.INTER_LINEAR)


def blend_walk(a, b, t, inked):
    rgba = (1 - t) * a + t * b
    if inked:
        # Taper faint duplicate outlines where an illustrated paw changes which leg covers it.
        coverage = rgba[..., 3:]
        sharpened = np.clip((coverage - 0.48) * 3.2, 0, 1)
        strength = 4 * t * (1 - t)
        rgba *= (1 - strength) + strength * sharpened / np.maximum(coverage, 1 / 255)
    return rgba_image(rgba)


def scale_sleep(frames):
    """Keep the same foot line while matching the volume of a seated character."""
    left, _, right, floor = bounds(frames["sleep_0"])
    sit_left, _, sit_right, _ = bounds(frames["sit_0"])
    center = (left + right) / 2
    scale = max(1.28, (sit_right - sit_left) * 0.96 / (right - left))
    origin = round(center * (1 - scale)), floor - round(floor * scale)
    for i in range(16):
        name = f"sleep_{i}"
        frame = frames[name]
        result = Image.new("RGBA", frame.size)
        enlarged = frame.resize((round(frame.width * scale), round(frame.height * scale)), Image.Resampling.LANCZOS)
        result.paste(enlarged, origin)
        frames[name] = result


def emit_style(style, guides, lumas, flow):
    crayon = style in CRAYON_STYLES
    if crayon:
        tiles = dict(read_tiles(SOURCES / f"{style}.png", CRAYON, columns=6))
    else:
        main = dict(read_tiles(SOURCES / f"{style}-main.png", MAIN))
        motion = dict(read_tiles(SOURCES / f"{style}-motion.png", MOTION))
        expressions = dict(read_tiles(SOURCES / f"{style}-expressions.png", EXPRESSIONS))
        tiles = main | motion | expressions
    frames = {name: register(tile, guides[name], preserve_aspect=crayon) for name, tile in tiles.items()}
    if crayon:
        frames.update(sit_4=frames["sit_3"], sit_6=frames["sit_0"], sit_9=frames["sit_0"])

    for sheet, count in (("sleep", 16), ("held", 12), ("stalk", 8)):
        key = f"{sheet}_0"
        pixels = premultiplied(frames[key])
        for i in range(1, count):
            name = f"{sheet}_{i}"
            frames[name] = rgba_image(deform(pixels, lumas[key], lumas[name], flow))
    scale_sleep(frames)

    walk_keys = [*range(0, 60, 10 if crayon else 8), 60]
    for left, right in zip(walk_keys, walk_keys[1:]):
        start, end = frames[f"walk_{left}"], frames[f"walk_{right % 60}"]
        a, b = premultiplied(start), premultiplied(end)
        luma_a, luma_b = guide_luma(start), guide_luma(end)
        forward = flow.calc(luma_a, luma_b, None)
        backward = flow.calc(luma_b, luma_a, None)
        for i in range(left + 1, right):
            t = (i - left) / (right - left)
            u = 1 - t
            change_a = -u * t * forward + t * t * backward
            change_b = u * u * forward - t * u * backward
            frames[f"walk_{i}"] = blend_walk(remap(a, change_a), remap(b, change_b), t, style != "realistic")

    if set(frames) != set(guides):
        raise ValueError(f"{style}: missing or unexpected frames {sorted(set(frames) ^ set(guides))}")
    directory = OUTPUT / style
    directory.mkdir(parents=True, exist_ok=True)
    for name, frame in frames.items():
        frame.save(directory / f"{name}.png", optimize=True)
    print(f"{style}: {len(frames)} frames")


GRID_Y, GRID_X = np.mgrid[:SIZE, :SIZE].astype(np.float32)

if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("style", choices=STYLES, nargs="?", help="build one style instead of all styles")
    args = parser.parse_args()
    cv2.setNumThreads(2)
    guides = {path.stem: Image.open(path).convert("RGBA").resize((SIZE, SIZE), Image.Resampling.LANCZOS)
              for path in GUIDES.glob("*.png")}
    lumas = {name: guide_luma(image) for name, image in guides.items()}
    flow = cv2.DISOpticalFlow.create(cv2.DISOpticalFlow_PRESET_MEDIUM)
    for style in (args.style,) if args.style else STYLES:
        emit_style(style, guides, lumas, flow)
