"""Build the avatar texture bundles that have no original dope payload.

The updated injector lists extra texture rows:

    textura 5                 -> texture_bob_esponja
    textura 1 passe + segundo -> texture_mickey
    freestyle                 -> texture_freestyle

No upstream bundle is reachable for these rows (the old dope server only
hosted sielzada/mordecai/spider/alienx and is now offline, and the newer
injector resolves its payloads from an authenticated backend). This script
recolours the UV maps of dope's Alien-X Avatar-66 bundle into themed palettes
so every row has a real, loadable bundle that can be packaged by
`tools/build_textures.py`:

    tools/dope_payloads/bob_esponja
    tools/dope_payloads/mickey
    tools/dope_payloads/freestyle

Run:  python tools/build_missing_textures.py
Dependencies: UnityPy, numpy, Pillow (same as the historical Kaneki/Baji
texture builders).
"""

import gc
import io
import shutil
import sys
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
import UnityPy  # noqa: E402

HERE = Path(__file__).resolve().parent
PAYLOADS = HERE / "dope_payloads"
BASE = PAYLOADS / "alienx"

HEAD = "Male_Head_Sc_DJmale_Awakening_D"
HAIR = "Male_Hairroot_Sc_Djmale_Awakening_D"
HEADPHONE = "Male_Sc_Djmale_Awakening_headphone_D"
BODY = "male_body_cos_desert_d"
TEXTURES = (HEAD, HAIR, HEADPHONE, BODY)


def to_image(array):
    return Image.fromarray(np.clip(array, 0, 255).astype(np.uint8))


def mask_rect(size, box, feather=0):
    w, h = size
    layer = Image.new("L", (w, h), 0)
    ImageDraw.Draw(layer).rectangle(box, fill=255)
    if feather:
        layer = layer.filter(ImageFilter.GaussianBlur(feather))
    return np.array(layer).astype(np.float32) / 255.0


def mask_poly(size, points, feather=0):
    w, h = size
    layer = Image.new("L", (w, h), 0)
    ImageDraw.Draw(layer).polygon(points, fill=255)
    if feather:
        layer = layer.filter(ImageFilter.GaussianBlur(feather))
    return np.array(layer).astype(np.float32) / 255.0


def mask_ellipse(size, box, feather=0):
    w, h = size
    layer = Image.new("L", (w, h), 0)
    ImageDraw.Draw(layer).ellipse(box, fill=255)
    if feather:
        layer = layer.filter(ImageFilter.GaussianBlur(feather))
    return np.array(layer).astype(np.float32) / 255.0


def mix(rgb, layer, mask):
    return rgb * (1 - mask[:, :, None]) + layer * mask[:, :, None]


def add_pores(rgb, mask, seed, count, rmin, rmax, shade=(0.60, 0.48, 0.16)):
    """Sprinkle soft, darker sponge pores only inside `mask`."""
    h, w = rgb.shape[:2]
    ys, xs = np.where(mask > 0.2)
    if len(xs) == 0:
        return rgb
    rng = np.random.default_rng(seed)
    layer = Image.new("L", (w, h), 0)
    draw = ImageDraw.Draw(layer)
    x0, x1, y0, y1 = int(xs.min()), int(xs.max()), int(ys.min()), int(ys.max())
    for _ in range(count):
        cx = int(rng.integers(x0, x1 + 1))
        cy = int(rng.integers(y0, y1 + 1))
        if mask[cy, cx] <= 0.25:
            continue
        rx = int(rng.integers(rmin, rmax + 1))
        ry = int(rng.integers(rmin, rmax + 1))
        draw.ellipse((cx - rx, cy - ry, cx + rx, cy + ry), fill=190)
    pores = np.array(layer.filter(ImageFilter.GaussianBlur(1.2))).astype(np.float32) / 255.0
    pores *= mask
    dark = np.stack([
        rgb[:, :, 0] * shade[0],
        rgb[:, :, 1] * shade[1],
        rgb[:, :, 2] * shade[2],
    ], axis=2)
    return rgb * (1 - pores[:, :, None]) + dark * pores[:, :, None]


def recolor_body(img, palette):
    """Recolour the body UV map (front/back torso, arms, legs, hands, feet)."""
    a = img.copy()
    rgb = a[:, :, :3].copy()
    lum = rgb.mean(axis=2)
    h, w = lum.shape
    size = (w, h)

    black = np.stack([lum * 0.10 + 12, lum * 0.10 + 12, lum * 0.11 + 16], axis=2)
    white = np.stack([lum * 0.22 + 204, lum * 0.22 + 204, lum * 0.22 + 208], axis=2)

    if palette == "bob":
        yellow = np.stack([lum * 0.32 + 240, lum * 0.42 + 190, lum * 0.18 + 26], axis=2)
        brown = np.stack([lum * 0.28 + 105, lum * 0.22 + 68, lum * 0.12 + 22], axis=2)
        rgb = yellow

        shirt = np.maximum(
            mask_poly(size, [(8, 0), (155, 0), (150, 128), (12, 128)], 2),
            mask_rect(size, (158, 0, 360, 135), 2),
        )
        pants = np.maximum(
            mask_poly(size, [(12, 128), (150, 128), (156, 246), (8, 246)], 2),
            mask_rect(size, (158, 135, 360, 246), 2),
        )
        legs = mask_rect(size, (158, 246, 378, 512), 2)
        socks = legs * mask_rect(size, (0, 445, 512, 485), 1)
        shoes = legs * mask_rect(size, (0, 485, 512, 512), 1)
        side = mask_rect(size, (378, 232, 512, 388), 2)

        rgb = mix(rgb, white, shirt)
        rgb = mix(rgb, brown, np.maximum(pants, np.maximum(legs, side)))
        rgb = mix(rgb, white, socks)
        rgb = mix(rgb, np.full_like(rgb, 24) + lum[:, :, None] * 0.06, shoes)

        belt = np.maximum(
            mask_rect(size, (10, 124, 154, 134), 1),
            mask_rect(size, (158, 130, 360, 140), 1),
        )
        rgb = mix(rgb, np.full_like(rgb, 24), belt)

        tie = mask_poly(
            size,
            [(66, 28), (92, 28), (84, 58), (98, 120), (79, 140), (60, 120), (74, 58)],
            1,
        )
        tie_layer = np.stack([lum * 0.15 + 170, lum * 0.05 + 22, lum * 0.05 + 26], axis=2)
        rgb = mix(rgb, tie_layer, tie * mask_rect(size, (0, 0, 512, 132)))

        for stripe_y in (452, 464):
            stripe = mask_rect(size, (160, stripe_y, 376, stripe_y + 4), 0.5) * legs
            rgb = mix(rgb, np.array([170.0, 28.0, 28.0], dtype=np.float32), stripe)

        yellow_mask = np.clip(1 - np.maximum.reduce([shirt, pants, legs, side]), 0, 1)
        rgb = add_pores(rgb, yellow_mask, 11, 160, 3, 9)

    elif palette == "mickey":
        red = np.stack([lum * 0.18 + 150, lum * 0.05 + 16, lum * 0.06 + 20], axis=2)
        yellow = np.stack([lum * 0.22 + 220, lum * 0.24 + 165, lum * 0.08 + 20], axis=2)
        rgb = black

        shorts = np.maximum.reduce([
            mask_poly(size, [(10, 112), (152, 112), (158, 252), (6, 252)], 3),
            mask_rect(size, (158, 112, 360, 252), 3),
            mask_rect(size, (156, 248, 380, 382), 3),
        ])
        rgb = mix(rgb, red, shorts)
        rgb = mix(rgb, black, mask_rect(size, (156, 380, 380, 512), 3))

        gloves = np.maximum(
            mask_rect(size, (92, 302, 190, 402), 4),
            mask_rect(size, (402, 132, 512, 232), 4),
        )
        rgb = mix(rgb, white, gloves)

        foot = mask_ellipse(size, (2, 250, 86, 398), 4)
        rgb = mix(rgb, yellow, foot)

        for cx, cy in ((62, 165), (108, 165)):
            button = mask_ellipse(size, (cx - 13, cy - 22, cx + 13, cy + 22), 2)
            rgb = mix(rgb, white, button)

        for cx, cy in ((205, 170), (285, 185), (235, 225)):
            dot = mask_ellipse(size, (cx - 9, cy - 9, cx + 9, cy + 9), 1.5)
            rgb = mix(rgb, white, dot * 0.8)

    elif palette == "freestyle":
        # Neon streetwear: cyan base, orange jacket, violet trousers and lime
        # accents. The UV islands mirror the bob/mickey outfit masks so the
        # result remains a full, coherent skin instead of random colouring.
        cyan = np.stack([lum * 0.22 + 24, lum * 0.45 + 138, lum * 0.52 + 176], axis=2)
        orange = np.stack([lum * 0.30 + 232, lum * 0.38 + 126, lum * 0.10 + 18], axis=2)
        violet = np.stack([lum * 0.24 + 62, lum * 0.16 + 24, lum * 0.32 + 118], axis=2)
        deep_violet = np.stack([lum * 0.14 + 26, lum * 0.10 + 12, lum * 0.22 + 58], axis=2)
        lime = np.stack([lum * 0.22 + 190, lum * 0.30 + 220, lum * 0.12 + 48], axis=2)
        hot_pink = np.stack([lum * 0.20 + 220, lum * 0.10 + 32, lum * 0.24 + 112], axis=2)
        rgb = cyan

        shirt = np.maximum(
            mask_poly(size, [(8, 0), (155, 0), (150, 128), (12, 128)], 2),
            mask_rect(size, (158, 0, 360, 135), 2),
        )
        pants = np.maximum(
            mask_poly(size, [(12, 128), (150, 128), (156, 246), (8, 246)], 2),
            mask_rect(size, (158, 135, 360, 246), 2),
        )
        legs = mask_rect(size, (158, 246, 378, 512), 2)
        socks = legs * mask_rect(size, (0, 445, 512, 485), 1)
        shoes = legs * mask_rect(size, (0, 485, 512, 512), 1)
        side = mask_rect(size, (378, 232, 512, 388), 2)

        rgb = mix(rgb, orange, shirt)
        rgb = mix(rgb, violet, np.maximum(pants, np.maximum(legs, side)))
        rgb = mix(rgb, white, socks)
        rgb = mix(rgb, deep_violet, shoes)

        belt = np.maximum(
            mask_rect(size, (10, 124, 154, 134), 1),
            mask_rect(size, (158, 130, 360, 140), 1),
        )
        rgb = mix(rgb, deep_violet, belt)

        # Cup-shaped emblem on the chest and a neon zip strip down the jacket.
        chest_emblem = mask_ellipse(size, (52, 44, 104, 96), 1.5)
        rgb = mix(rgb, hot_pink, chest_emblem)
        chest_star = mask_poly(
            size,
            [(78, 48), (86, 66), (104, 70), (90, 82), (94, 100), (78, 90),
             (62, 100), (66, 82), (52, 70), (70, 66)],
            0.8,
        )
        rgb = mix(rgb, lime, chest_star)
        zip_strip = np.maximum(
            mask_rect(size, (216, 0, 224, 134), 0.6),
            mask_rect(size, (22, 4, 28, 124), 0.6),
        )
        rgb = mix(rgb, lime, zip_strip)

        # Diagonal neon leg stripes and cyan shoes soles.
        for stripe_y in (438, 470):
            stripe = mask_rect(size, (158, stripe_y, 378, stripe_y + 5), 0.5) * legs
            rgb = mix(rgb, hot_pink, stripe)
        soles = legs * mask_rect(size, (0, 500, 512, 509), 0.5)
        rgb = mix(rgb, cyan, soles)

        # Graffiti-style dots on the trousers.
        for cx, cy in ((205, 170), (285, 185), (235, 225)):
            dot = mask_ellipse(size, (cx - 10, cy - 10, cx + 10, cy + 10), 1.5)
            rgb = mix(rgb, lime, dot * 0.85)

        paint_mask = np.clip(1 - np.maximum.reduce([shirt, pants, legs, side]), 0, 1)
        rgb = add_pores(rgb, paint_mask, 31, 80, 2, 6, shade=(0.55, 0.55, 0.60))

    else:
        raise ValueError(palette)

    a[:, :, :3] = rgb
    return a


def recolor_head(img, palette):
    a = img.copy()
    rgb = a[:, :, :3].copy()
    lum = rgb.mean(axis=2)
    h, w = lum.shape
    size = (w, h)
    yy, xx = np.ogrid[:h, :w]

    main = mask_rect(size, (0, 0, 512, 375), 12)
    skin = (lum > 88) & (rgb[:, :, 0] > rgb[:, :, 2] * 0.88) & (main > 0.1)
    beard_zone = mask_ellipse(size, (105, 185, 405, 370), 8)
    beard_dark = (lum < 115) & (beard_zone > 0.1) & (rgb[:, :, 0] > rgb[:, :, 1] * 0.85)

    if palette == "bob":
        yellow = np.stack([lum * 0.32 + 240, lum * 0.42 + 190, lum * 0.18 + 26], axis=2)
        total = np.clip(
            np.maximum(skin.astype(np.float32) * main, beard_dark.astype(np.float32) * beard_zone),
            0,
            1,
        )
        rgb = mix(rgb, yellow, total)

        brows = (lum < 95) & (yy > 128) & (yy < 198) & (xx > 120) & (xx < 390)
        brow_color = np.array([32.0, 22.0, 16.0], dtype=np.float32) + lum[:, :, None] * 0.12
        rgb = np.where(brows[:, :, None], brow_color, rgb)
        rgb = add_pores(rgb, total, 7, 75, 4, 11)

        iris_color = (0.35, 0.85, 0.95)
    elif palette == "mickey":
        black = np.stack([lum * 0.12 + 12, lum * 0.12 + 12, lum * 0.13 + 16], axis=2)
        face = mask_ellipse(size, (112, 88, 404, 376), 14)
        outside = (1 - face) * mask_rect(size, (0, 0, 512, 380), 6)
        rgb = mix(rgb, black, skin.astype(np.float32) * outside)
        rgb = mix(rgb, black, beard_dark.astype(np.float32) * beard_zone * 0.9)

        skin_face = skin.astype(np.float32) * face * (1 - beard_zone * 0.6)
        pale = np.stack([lum * 0.55 + 112, lum * 0.50 + 96, lum * 0.45 + 86], axis=2)
        rgb = mix(rgb, pale, skin_face * 0.25)

        lips = (
            (yy > 250)
            & (yy < 325)
            & (xx > 195)
            & (xx < 320)
            & (rgb[:, :, 0] > rgb[:, :, 1] * 1.25)
        )
        rgb[lips] = np.stack([
            rgb[lips][:, 0] * 0.7 + 75,
            rgb[lips][:, 1] * 0.3 + 12,
            rgb[lips][:, 2] * 0.3 + 15,
        ], axis=1)

        iris_color = (0.20, 0.18, 0.20)
    elif palette == "freestyle":
        cyan = np.stack([lum * 0.28 + 28, lum * 0.46 + 140, lum * 0.52 + 178], axis=2)
        violet = np.stack([lum * 0.18 + 36, lum * 0.14 + 20, lum * 0.30 + 82], axis=2)
        total = np.clip(
            np.maximum(skin.astype(np.float32) * main, beard_dark.astype(np.float32) * beard_zone),
            0,
            1,
        )
        rgb = mix(rgb, cyan, total)
        rgb = mix(rgb, violet, total * 0.35 * mask_rect(size, (0, 280, 512, 380), 8))

        # Neon face paint stripe across the eyes and a pink brow accent.
        stripe = (
            (yy > 118)
            & (yy < 142)
            & (xx > 92)
            & (xx < 420)
            & (np.abs((xx - 256) / 164.0) + np.abs((yy - 130) / 26.0) < 1.0)
        )
        rgb[stripe] = rgb[stripe] * 0.15 + np.array([236.0, 64.0, 162.0], dtype=np.float32) * 0.85
        brows = (lum < 95) & (yy > 128) & (yy < 198) & (xx > 120) & (xx < 390)
        brow_color = np.array([24.0, 18.0, 72.0], dtype=np.float32) + lum[:, :, None] * 0.12
        rgb = np.where(brows[:, :, None], brow_color, rgb)
        rgb = add_pores(rgb, total, 17, 48, 2, 7, shade=(0.55, 0.55, 0.65))

        iris_color = (0.85, 0.95, 0.20)
    else:
        raise ValueError(palette)

    for cx, cy in ((47, 452), (464, 452)):
        dist = np.sqrt((xx - cx) ** 2 + (yy - cy) ** 2)
        iris = (dist < 24) & (lum < 160) & (lum > 25)
        base = lum[iris]
        rgb[iris] = np.stack([
            base * iris_color[0] + (16 if palette in ("mickey", "freestyle") else 0),
            base * iris_color[1] + (14 if palette in ("mickey", "freestyle") else 25),
            base * iris_color[2] + (18 if palette == "mickey" else (72 if palette == "freestyle" else 45)),
        ], axis=1)

    a[:, :, :3] = rgb
    return a


def recolor_hair(img, palette):
    a = img.copy()
    rgb = a[:, :, :3].copy()
    lum = rgb.mean(axis=2)
    h, w = lum.shape
    size = (w, h)
    mask = np.clip(mask_rect(size, (0, 0, w, int(h * 0.57)), 3), 0, 1)
    if palette == "bob":
        yellow = np.stack([lum * 0.35 + 235, lum * 0.45 + 186, lum * 0.22 + 24], axis=2)
        rgb = mix(rgb, yellow, mask)
        rgb = add_pores(rgb, mask, 23, 60, 2, 6)
    elif palette == "mickey":
        black = np.stack([lum * 0.10 + 12, lum * 0.10 + 12, lum * 0.11 + 16], axis=2)
        rgb = mix(rgb, black, mask)
    elif palette == "freestyle":
        purple = np.stack([lum * 0.34 + 150, lum * 0.18 + 24, lum * 0.44 + 190], axis=2)
        rgb = mix(rgb, purple, mask)
        yy, xx = np.ogrid[:h, :w]
        streaks = (((xx + yy) // 34) % 3 == 0).astype(np.float32) * mask
        cyan = np.stack([lum * 0.24 + 24, lum * 0.50 + 168, lum * 0.52 + 196], axis=2)
        rgb = mix(rgb, cyan, np.clip(streaks, 0, 1) * 0.8)
    else:
        raise ValueError(palette)
    a[:, :, :3] = rgb
    return a


def build_one(name, source_images, temp_dir):
    env = UnityPy.load(str(temp_dir / "alienx.bundle"))
    changed = []

    for obj in env.objects:
        if obj.type.name != "Texture2D":
            continue
        data = obj.read()
        texture_name = getattr(data, "m_Name", "")
        if texture_name not in source_images:
            continue
        image = to_image(source_images[texture_name])
        target_size = (data.m_Width, data.m_Height)
        if image.size != target_size:
            image = image.resize(target_size, Image.LANCZOS)
        data.set_image(image)
        data.save()
        changed.append(texture_name)

    if len(changed) != len(TEXTURES):
        raise SystemExit(f"{name}: expected {len(TEXTURES)} texture replacements, got {changed}")

    out_dir = temp_dir / name
    out_dir.mkdir(parents=True, exist_ok=True)
    env.save(pack="original", out_path=str(out_dir))
    produced = [p for p in out_dir.iterdir() if p.is_file()]
    if len(produced) != 1:
        raise SystemExit(f"{name}: expected one bundle, got {produced}")
    blob = produced[0].read_bytes()
    del env
    gc.collect()
    return blob


def verify_bundle(blob, name, original_images, temp_dir):
    path = temp_dir / f"{name}.verify"
    path.write_bytes(blob)
    env = UnityPy.load(str(path))
    found = {}
    for obj in env.objects:
        if obj.type.name != "Texture2D":
            continue
        data = obj.read()
        texture_name = getattr(data, "m_Name", "")
        if texture_name in TEXTURES:
            found[texture_name] = np.array(data.image.convert("RGBA")).astype(np.float32)
    if set(found) != set(TEXTURES):
        raise SystemExit(f"{name}: verification textures missing: {set(TEXTURES) - set(found)}")
    for texture_name in TEXTURES:
        if np.array_equal(found[texture_name], original_images[texture_name]):
            raise SystemExit(f"{name}: {texture_name} was not recoloured")
    del env
    gc.collect()
    print(f"verified {name}: {len(blob)} B")


def main():
    if not BASE.exists():
        raise SystemExit(f"missing base payload: {BASE}")
    temp_dir = Path(tempfile.mkdtemp(prefix="dope_missing_tex_"))
    try:
        (temp_dir / "alienx.bundle").write_bytes(BASE.read_bytes())
        env = UnityPy.load(str(temp_dir / "alienx.bundle"))
        originals = {}
        for obj in env.objects:
            if obj.type.name != "Texture2D":
                continue
            data = obj.read()
            texture_name = getattr(data, "m_Name", "")
            if texture_name in TEXTURES:
                originals[texture_name] = np.array(data.image.convert("RGBA")).astype(np.float32)
        del env
        gc.collect()
        if set(originals) != set(TEXTURES):
            raise SystemExit(f"base textures missing: {set(TEXTURES) - set(originals)}")

        for name, palette in (
            ("bob_esponja", "bob"),
            ("mickey", "mickey"),
            ("freestyle", "freestyle"),
        ):
            head = recolor_head(originals[HEAD].copy(), palette)
            hair = recolor_hair(originals[HAIR].copy(), palette)
            body = recolor_body(originals[BODY].copy(), palette)
            # The headphone map is replaced by the themed hair map (resized
            # per-texture in build_one), matching the Kaneki/Baji builders.
            images = {HEAD: head, HAIR: hair, HEADPHONE: hair, BODY: body}
            blob = build_one(name, images, temp_dir)
            dst = PAYLOADS / name
            dst.write_bytes(blob)
            print(f"built {dst.name}: {len(blob)} B")

        for name in ("bob_esponja", "mickey", "freestyle"):
            verify_bundle((PAYLOADS / name).read_bytes(), name, originals, temp_dir)
    finally:
        shutil.rmtree(temp_dir, ignore_errors=True)


if __name__ == "__main__":
    main()
