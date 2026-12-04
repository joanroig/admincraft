#!/usr/bin/env python3
"""Renders Admincraft's completion icons from the Minecraft Java client jar.

Every item gets an inventory-style icon: flat sprites for items, an
isometric view of the model for blocks. Blocks without an item form (water,
fire, ...) are rendered from their block state, mobs use their spawn egg, and
status effects use their effect sprite.

Output is PNG named after the identifier without ``minecraft:``. Flat sprites
keep their native pixel size (the app scales them without smoothing); block
renders are 64x64:

* ``<out>/<id>.png``         items and blocks
* ``<out>/entity/<id>.png``  mobs
* ``<out>/effect/<id>.png``  status effects

Requires Pillow (see requirements.txt). Output is deterministic.
"""

from __future__ import annotations

import argparse
import io
import json
import math
import sys
import zipfile
from pathlib import Path

from PIL import Image

SIZE = 64
TRIPLE = "'" * 3
SCALE = 8  # supersampling for block renders
ASSETS = "assets/minecraft/"

# Biome-dependent colours rendered with their plains values.
GRASS = 0xFF91BD59
FOLIAGE = 0xFF77AB2F

# Blocks the game colours at runtime, shown with their usual colour.
BLOCK_TINTS = {
    "water": 0xFF3F76E4,
    "bubble_column": 0xFF3F76E4,
    "redstone_wire": 0xFFBD2424,
}


def _strip(identifier: str) -> str:
    return identifier.removeprefix("minecraft:")


class Jar:
    def __init__(self, path: Path):
        self.zip = zipfile.ZipFile(path)
        self.names = set(self.zip.namelist())
        self._models: dict[str, dict] = {}
        self._textures: dict[str, Image.Image | None] = {}

    def json(self, path: str) -> dict | None:
        if path not in self.names:
            return None
        return json.loads(self.zip.read(path))

    def model(self, name: str) -> dict | None:
        """A model with its parents merged: textures, elements, generated."""
        name = _strip(name)
        if name in self._models:
            return self._models[name]
        raw = self.json(f"{ASSETS}models/{name}.json")
        if raw is None:
            return None
        merged = {"textures": {}, "elements": None, "generated": name == "builtin/generated"}
        parent = raw.get("parent")
        if parent:
            base = self.model(parent)
            if _strip(parent) == "builtin/generated":
                merged["generated"] = True
            elif base:
                merged["textures"].update(base["textures"])
                merged["elements"] = base["elements"]
                merged["generated"] = base["generated"]
        merged["textures"].update(raw.get("textures", {}))
        if "elements" in raw:
            merged["elements"] = raw["elements"]
        self._models[name] = merged
        return merged

    def texture(self, name: str) -> Image.Image | None:
        name = _strip(name)
        if name not in self._textures:
            path = f"{ASSETS}textures/{name}.png"
            image = None
            if path in self.names:
                image = Image.open(io.BytesIO(self.zip.read(path))).convert("RGBA")
                # Animated textures are vertical strips; keep the first frame.
                if image.height > image.width:
                    image = image.crop((0, 0, image.width, image.width))
            self._textures[name] = image
        return self._textures[name]


def _sprite(value):
    # Newer models may give a texture as {"sprite": ..., ...}.
    return value.get("sprite") if isinstance(value, dict) else value


def resolve(textures: dict, key: str) -> str | None:
    seen = set()
    value = _sprite(textures.get(key.lstrip("#")))
    while isinstance(value, str) and value.startswith("#") and value not in seen:
        seen.add(value)
        value = _sprite(textures.get(value[1:]))
    return value if isinstance(value, str) else None


def tint_color(tint: dict | None) -> int:
    if not tint:
        return 0xFFFFFFFF
    kind = _strip(tint.get("type", ""))
    if kind == "grass":
        return GRASS
    if kind == "constant":
        return tint["value"] & 0xFFFFFFFF
    if "default" in tint:
        return tint["default"] & 0xFFFFFFFF
    return FOLIAGE if kind == "foliage" else 0xFFFFFFFF


def tinted(image: Image.Image, argb: int, shade: float = 1.0) -> Image.Image:
    r = ((argb >> 16) & 255) / 255 * shade
    g = ((argb >> 8) & 255) / 255 * shade
    b = (argb & 255) / 255 * shade
    if r == g == b == 1.0:
        return image
    red, green, blue, alpha = image.split()
    red = red.point(lambda v: round(v * r))
    green = green.point(lambda v: round(v * g))
    blue = blue.point(lambda v: round(v * b))
    return Image.merge("RGBA", (red, green, blue, alpha))


def pick_model(definition: dict) -> tuple[str | None, list]:
    """The default model of an item definition and its tints."""
    kind = _strip(definition.get("type", ""))
    if kind == "model":
        return definition.get("model"), definition.get("tints", [])
    if kind == "special":
        return definition.get("base"), []
    if kind == "composite":
        for part in definition.get("models", []):
            found = pick_model(part)
            if found[0]:
                return found
    if kind == "condition":
        return pick_model(definition.get("on_false") or definition.get("on_true") or {})
    if kind == "select":
        return pick_model(definition.get("fallback") or definition.get("cases", [{}])[0].get("model", {}))
    if kind == "range_dispatch":
        entries = definition.get("entries") or []
        return pick_model(definition.get("fallback") or (entries[0]["model"] if entries else {}))
    return None, []


def render_sprite(jar: Jar, model: dict, tints: list) -> Image.Image | None:
    layers = []
    index = 0
    while f"layer{index}" in model["textures"]:
        texture = jar.texture(resolve(model["textures"], f"layer{index}") or "")
        if texture is not None:
            tint = tints[index] if index < len(tints) else None
            layers.append(tinted(texture, tint_color(tint)))
        index += 1
    if not layers:
        return None
    size = max(layer.width for layer in layers)
    canvas = Image.new("RGBA", (size, size))
    for layer in layers:
        canvas.alpha_composite(layer.resize((size, size), Image.NEAREST))
    return canvas


# Isometric projection of the inventory view: the north face shows on the
# left, the west face on the right, as for a furnace in the hotbar.
COS30 = math.cos(math.radians(30))


def project(x: float, y: float, z: float) -> tuple[float, float]:
    return ((z - x) * COS30, -(x + z) * 0.5 - y)


def _face_image(jar: Jar, textures: dict, face: dict, default_uv, tints: list, shade: float):
    texture = jar.texture(resolve(textures, face.get("texture", "")) or "")
    if texture is None:
        return None
    scale = texture.width / 16
    u1, v1, u2, v2 = face.get("uv", default_uv)
    box = (min(u1, u2) * scale, min(v1, v2) * scale, max(u1, u2) * scale, max(v1, v2) * scale)
    if box[2] - box[0] < 1 or box[3] - box[1] < 1:
        return None
    image = texture.crop(tuple(round(v) for v in box))
    if u1 > u2:
        image = image.transpose(Image.FLIP_LEFT_RIGHT)
    if v1 > v2:
        image = image.transpose(Image.FLIP_TOP_BOTTOM)
    rotation = face.get("rotation", 0) % 360
    if rotation:
        image = image.rotate(-rotation, expand=True)
    tint = None
    if "tintindex" in face:
        index = face["tintindex"]
        tint = tints[index] if index < len(tints) else None
    return tinted(image, tint_color(tint), shade)


def _paste_quad(canvas: Image.Image, image: Image.Image, origin, right, down, offset):
    """Maps image's top-left/top-right/bottom-left corners to screen points."""
    w, h = image.size
    ox, oy = origin
    ax, ay = (right[0] - ox) / w, (right[1] - oy) / w
    bx, by = (down[0] - ox) / h, (down[1] - oy) / h
    det = ax * by - bx * ay
    if abs(det) < 1e-9:
        return
    # Inverse affine: screen -> texture.
    ia, ib = by / det, -bx / det
    ic, id_ = -ay / det, ax / det
    dx, dy = offset
    tx = -(ia * (ox + dx) + ib * (oy + dy))
    ty = -(ic * (ox + dx) + id_ * (oy + dy))
    layer = image.transform(
        canvas.size,
        Image.AFFINE,
        (ia, ib, tx, ic, id_, ty),
        resample=Image.NEAREST,
    )
    canvas.alpha_composite(layer)


def render_block(jar: Jar, model: dict, tints: list) -> Image.Image | None:
    elements = model["elements"]
    if not elements:
        return None
    s = SCALE * 2
    size = SIZE * SCALE
    canvas = Image.new("RGBA", (size, size))
    # Centre the 16-unit cube: it spans 27.7 x 32 units.
    offset = (size / 2, size / 2 + 16 * s)

    def screen(x, y, z):
        px, py = project(x, y, z)
        return (px * s, py * s)

    ordered = sorted(
        elements,
        key=lambda e: (e["from"][0] + e["to"][0] + e["from"][2] + e["to"][2]) * -1
        + (e["from"][1] + e["to"][1]),
    )
    drawn = False
    for element in ordered:
        (x1, y1, z1), (x2, y2, z2) = element["from"], element["to"]
        faces = element.get("faces", {})
        plan = []
        if "north" in faces:  # z = z1, x grows to the left
            plan.append(("north", [16 - x2, 16 - y2, 16 - x1, 16 - y1], 0.8,
                         (x2, y2, z1), (x1, y2, z1), (x2, y1, z1)))
        if "west" in faces:  # x = x1, z grows to the right
            plan.append(("west", [z1, 16 - y2, z2, 16 - y1], 0.6,
                         (x1, y2, z1), (x1, y2, z2), (x1, y1, z1)))
        if "up" in faces:  # y = y2
            plan.append(("up", [x1, z1, x2, z2], 1.0,
                         (x1, y2, z1), (x2, y2, z1), (x1, y2, z2)))
        for name, uv, shade, origin, right, down in plan:
            image = _face_image(jar, model["textures"], faces[name], uv, tints, shade)
            if image is None:
                continue
            _paste_quad(canvas, image, screen(*origin), screen(*right), screen(*down), offset)
            drawn = True
    if not drawn:
        return None
    image = canvas.resize((SIZE, SIZE), Image.BOX)
    # A palette image is a fraction of the size and looks the same.
    return image.quantize(256, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.NONE)


def render_model(jar: Jar, name: str | None, tints: list) -> Image.Image | None:
    if not name:
        return None
    model = jar.model(name)
    if model is None:
        return None
    if model["generated"]:
        image = render_sprite(jar, model, tints)
        if image is not None:
            return image
    image = render_block(jar, model, tints)
    if image is not None:
        return image
    # Special renderers (chests, heads, banners) and fluids: their particle.
    particle = jar.texture(resolve(model["textures"], "particle") or "")
    if particle is None:
        return None
    return tinted(particle, tint_color(tints[0] if tints else None))


def block_state_model(jar: Jar, block: str) -> str | None:
    state = jar.json(f"{ASSETS}blockstates/{block}.json")
    if not state:
        return None
    variants = state.get("variants")
    if variants:
        first = variants[sorted(variants)[0]]
    else:
        parts = state.get("multipart") or [{}]
        first = parts[0].get("apply", {})
    if isinstance(first, list):
        first = first[0] if first else {}
    return first.get("model")


WRITTEN: set[Path] = set()


def save(image: Image.Image, path: Path) -> None:
    WRITTEN.add(path.resolve())
    # An unchanged icon keeps its file, so PNG encoder differences between
    # machines never show up as changes.
    if path.exists():
        with Image.open(path) as old:
            if old.size == image.size and old.convert("RGBA").tobytes() == image.convert("RGBA").tobytes():
                return
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path, format="PNG", optimize=True)


def write_index(index: Path, out_dir: Path, curated_dir: Path) -> None:
    """Lets the app pick an icon without probing for files at runtime."""

    def names(folder: Path) -> str:
        found = sorted(p.stem for p in folder.glob("*.png")) if folder.is_dir() else []
        if any("'" in name or " " in name for name in found):
            raise SystemExit(f"Unexpected icon file name in {folder}")
        return " ".join(found)

    index.parent.mkdir(parents=True, exist_ok=True)
    lines = [
        "// GENERATED by tool/minecraft_data/render_icons.py. Do not edit by hand.",
        "// ignore_for_file: lines_longer_than_80_chars",
        "",
        "/// Icons bundled per kind, space separated, without `.png`.",
    ]
    for name, folder in (
        ("curatedItemIcons", curated_dir),
        ("generatedItemIcons", out_dir),
        ("entityIcons", out_dir / "entity"),
        ("effectIcons", out_dir / "effect"),
    ):
        lines.append(f"const {name} = r{TRIPLE}{names(folder)}{TRIPLE};")
    index.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--client-jar", type=Path, required=True)
    parser.add_argument("--registries", type=Path, required=True,
                        help="generated java_registries.g.dart, for block, mob and effect ids")
    parser.add_argument("--out-dir", type=Path, default=Path("assets/minecraft_icons"))
    parser.add_argument("--curated-dir", type=Path, default=Path("assets/mcicons"),
                        help="hand-picked icons preferred over generated ones")
    parser.add_argument("--index", type=Path, default=Path("lib/data/generated/minecraft_icons.g.dart"),
                        help="Dart file listing which icons exist")
    args = parser.parse_args()

    registry_source = args.registries.read_text(encoding="utf-8")

    def ids(registry: str) -> list[str]:
        marker = f"  '{registry}': r'''"
        start = registry_source.find(marker)
        if start < 0:
            return []
        start += len(marker)
        return registry_source[start:registry_source.index("'''", start)].split()

    jar = Jar(args.client_jar)
    missing: list[str] = []

    rendered: set[str] = set()
    for item in ids("item"):
        definition = jar.json(f"{ASSETS}items/{item}.json")
        name, tints = pick_model(definition["model"]) if definition else (None, [])
        image = render_model(jar, name, tints)
        if image is None:
            missing.append(item)
            continue
        save(image, args.out_dir / f"{item}.png")
        rendered.add(item)

    for block in ids("block"):
        if block in rendered:
            continue
        tints = [{"type": "minecraft:constant", "value": BLOCK_TINTS[block]}] if block in BLOCK_TINTS else []
        image = render_model(jar, block_state_model(jar, block), tints)
        if image is not None:
            save(image, args.out_dir / f"{block}.png")

    for entity in ids("entity_type"):
        egg = args.out_dir / f"{entity}_spawn_egg.png"
        if egg.exists():
            with Image.open(egg) as image:
                save(image.copy(), args.out_dir / "entity" / f"{entity}.png")

    for effect in ids("mob_effect"):
        texture = jar.texture(f"mob_effect/{effect}")
        if texture is not None:
            save(texture, args.out_dir / "effect" / f"{effect}.png")

    # Remove icons of identifiers Minecraft no longer has.
    for stale in args.out_dir.rglob("*.png"):
        if stale.resolve() not in WRITTEN:
            stale.unlink()
    count = len(WRITTEN)
    write_index(args.index, args.out_dir, args.curated_dir)
    print(f"Rendered {count} icons; items without artwork: {len(missing)}")
    if missing:
        print("  " + " ".join(missing[:40]), file=sys.stderr)


if __name__ == "__main__":
    main()
