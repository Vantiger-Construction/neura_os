"""Cut Neura's original painting into the parts atlas her live rig moves.

    python3 tools/build_neura_rig.py --source /path/to/tpose.png

The source is the original 1100 x 1500 T-pose `neura_fullbody.png`, recoverable
from git history at commit 4a6db8d. Needs numpy, opencv-python-headless and
Pillow at artwork build time only. Nothing here ships in the app.

The rectangles below must match `lib/avatar/rig/neura_rig.dart`.
"""

import argparse
import hashlib
import json
from pathlib import Path

import cv2
import numpy as np
from PIL import Image

SOURCE = (1100, 1500)
SOURCE_SHA256 = '1a158ac9691f5305d537a0df1d0f4181f338994f93b5a212036080318d98cc95'
MIDLINE = 548.5
ATLAS = (1024, 1128)

# name: (source x, y, width, height, atlas x, y)
PARTS = {
    'cape': (296, 460, 506, 796, 0, 0),
    'leg0': (446, 636, 106, 676, 510, 0),
    'leg1': (545, 636, 106, 676, 620, 0),
    'body': (444, 184, 209, 560, 730, 0),
    'arm0': (112, 384, 378, 120, 510, 680),
    'arm1': (607, 384, 378, 120, 510, 804),
}
FACE_SCALE = 4
EYES = (514, 308, 72, 20)
MOUTH = (530, 342, 40, 22)
EYE_TILES = ['half', 'closed', 'left', 'right', 'up']
EYE_SLOTS = [(4, 800), (4, 880), (360, 940), (730, 580), (660, 940)]
MOUTH_TILES = ['pressed', 'small', 'open', 'wide', 'round', 'teeth']


def polygon(points, feather=1.2):
    mask = np.zeros((SOURCE[1], SOURCE[0]), np.uint8)
    cv2.fillPoly(mask, [np.array(points, np.int32)], 255, cv2.LINE_AA)
    return cv2.GaussianBlur(mask, (0, 0), feather).astype(np.float32) / 255


def mirrored(points):
    return [(2 * MIDLINE - x, y) for x, y in points]


# Outline of the image-left leg; the other leg is its mirror image.
LEG = [(452, 640), (453, 700), (453, 740), (456, 780), (462, 820), (468, 860),
       (474, 890), (474, 945), (473, 980), (466, 1010), (464, 1045),
       (468, 1080), (475, 1120), (480, 1165), (480, 1200), (480, 1240),
       (475, 1290), (476, 1308), (521, 1308), (521, 1260), (520, 1200),
       (514, 1160), (518, 1100), (523, 1060), (524, 1010), (527, 970),
       (532, 940), (532, 890), (534, 850), (538, 800), (543, 750),
       (548, 734), (549, 640)]
BODY = [(480, 180), (480, 395), (476, 404), (476, 470), (482, 500),
        (483, 540), (488, 575), (487, 598), (478, 625), (467, 660),
        (456, 700), (500, 716), (548, 738)]
ARM = [(110, 380), (498, 380), (498, 480), (470, 468), (450, 466),
       (400, 471), (340, 486), (110, 505)]


def cut_layers(rgba):
    colour = rgba[..., :3].astype(np.float32) / 255
    alpha = rgba[..., 3].astype(np.float32) / 255

    def layer(mask):
        a = alpha * mask
        return np.dstack([colour * a[..., None], a])

    body_mask = polygon(BODY + mirrored(BODY)[::-1])
    legs = [layer(polygon(LEG)), layer(polygon(mirrored(LEG)))]
    arms = [layer(polygon(ARM)), layer(polygon(mirrored(ARM)))]
    body = layer(body_mask)

    # Cape: remove everything in front of it, then rebuild what was hidden by
    # interpolating across each row and restoring the back panel's outline.
    front = np.zeros(alpha.shape, np.uint8)
    for pts in (LEG, mirrored(LEG), BODY + mirrored(BODY)[::-1]):
        cv2.fillPoly(front, [np.array(pts, np.int32)], 255)
    front = cv2.dilate(front, np.ones((9, 9), np.uint8)) > 0
    cape_rgb, cape_a = colour.copy(), alpha.copy()
    for y in range(466, 1250):
        hidden = front[y]
        known = np.where(~hidden & (alpha[y] > 0.98))[0]
        if len(known) < 2:
            cape_a[y, hidden] = 0
            continue
        xs = np.where(hidden)[0]
        for c in range(3):
            cape_rgb[y, xs, c] = np.interp(xs, known, colour[y, known, c])
        from_middle = abs(xs - MIDLINE)
        # A slit opens on each side below y = 1036 and tapers to a point.
        slit = 90 - np.clip((y - 1036) * 0.12, 0, 9)
        hem = np.interp(from_middle, [0, 26, 68, 83], [1207, 1225, 1222, 1205])
        cape_a[y, xs] = ((y < 1036) | (from_middle < slit)) & (y < hem)
    # Soften the row-wise fill vertically so it reads as cloth.
    soft = cv2.GaussianBlur(cape_rgb, (0, 0), sigmaX=1.5, sigmaY=9)
    blend = cv2.GaussianBlur(front.astype(np.float32), (0, 0), 2)[..., None]
    cape_rgb = cape_rgb * (1 - blend) + soft * blend
    # Drop the slivers of sleeve and boot that border the cut-outs.
    rows, cols = np.mgrid[0:SOURCE[1], 0:SOURCE[0]]
    from_middle = abs(cols - MIDLINE)
    cape_a[:466] = 0
    cape_a[(rows < 530) & (from_middle > 107 + (rows - 466) * 0.12)] = 0
    cape_a[(rows > 1226) & (from_middle < 90)] = 0
    cape_a = np.where(cape_a < 1, cv2.GaussianBlur(cape_a, (0, 0), 0.8), cape_a)
    # Her shade falls on the cloth behind her legs.
    shade = cv2.GaussianBlur(front.astype(np.float32), (0, 0), 16)
    cape_rgb = cape_rgb * (1 - 0.20 * shade[..., None])
    cape = np.dstack([cape_rgb * cape_a[..., None], cape_a])
    return cape, legs, body, arms


def face_tile(colour, rect, paint):
    """A 4x enlargement of part of her face with `paint` applied on top."""
    x, y, w, h = rect
    base = colour[y:y + h, x:x + w]
    tile = cv2.resize(base, None, fx=FACE_SCALE, fy=FACE_SCALE,
                      interpolation=cv2.INTER_CUBIC)
    tile = np.clip(paint(np.clip(tile, 0, 1).copy()), 0, 1)
    # Feather the border so the tile melts into the painting around it.
    alpha = np.zeros(tile.shape[:2], np.float32)
    alpha[5:-5, 5:-5] = 1
    alpha = cv2.GaussianBlur(alpha, (0, 0), 2.2)
    return np.dstack([tile * alpha[..., None], alpha])


def blob(shape, centre, radii, feather=1.0, top=False, bottom=False):
    yy, xx = np.mgrid[0:shape[0], 0:shape[1]].astype(np.float32)
    dx, dy = (xx - centre[0]) / radii[0], (yy - centre[1]) / radii[1]
    r = np.sqrt(dx * dx + dy * dy)
    mask = np.clip((1 - r) * min(radii) / feather + 0.5, 0, 1)
    if top:
        mask = mask * (yy <= centre[1])
    if bottom:
        mask = mask * (yy >= centre[1])
    return mask[..., None]


def mix(image, colour, mask):
    return image * (1 - mask) + np.array(colour, np.float32) / 255 * mask


# Eye centres in the enlarged EYES tile, and their half sizes.
EYE_CENTRES = [((529.6 - 514) * 4, (318 - 308) * 4), ((571.0 - 514) * 4, (318 - 308) * 4)]
EYE_RADII = (9.0 * 4, 4.1 * 4)


def eyes(kind):
    def paint(tile):
        h, w = tile.shape[:2]
        yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
        for cx, cy in EYE_CENTRES:
            rx, ry = EYE_RADII
            eye = blob(tile.shape, (cx, cy), (rx, ry), 2.0)
            if kind in ('half', 'closed'):
                fall = 0.95 if kind == 'closed' else 0.05
                # The lid is a parabola that has dropped `fall` of the way.
                across = np.clip((xx - cx) / rx, -1, 1)
                rim = cy + ry * fall * (1 - across ** 2) + (1 - fall) * ry * -0.1
                cover = blob(tile.shape, (cx, cy - 1), (rx + 5, ry + 4), 3.0)
                lid = cover * np.clip((rim - yy) / 1.5 + 0.5, 0, 1)[..., None]
                shade = np.clip((yy - (cy - ry)) / (2 * ry), 0, 1)[..., None]
                skin = (np.array([222, 160, 146]) * (1 - shade)
                        + np.array([238, 184, 170]) * shade) / 255
                tile = tile * (1 - lid) + skin * lid
                lash = np.exp(-((yy - rim) / 2.3) ** 2) * (abs(xx - cx) < rx + 1)
                lash = cv2.GaussianBlur(lash.astype(np.float32), (0, 0), 0.8)
                tile = mix(tile, (62, 38, 52), np.clip(lash, 0, 1)[..., None] * 0.95)
                if kind == 'closed':
                    below = blob(tile.shape, (cx, cy + ry + 1), (rx, 4), 2.0, bottom=True)
                    tile = mix(tile, (236, 184, 170), below * 0.8)
            else:
                look = {'left': (-9, 0), 'right': (9, 0), 'up': (6, -4)}[kind]
                inner = blob(tile.shape, (cx, cy + 1), (rx - 7, ry - 4), 3.0)
                tile = mix(tile, (222, 212, 220), inner)
                iris = blob(tile.shape, (cx + look[0], cy + look[1]), (14, 15), 1.5)
                tile = mix(tile, (74, 68, 102), iris * inner)
                pupil = blob(tile.shape, (cx + look[0], cy + look[1]), (6, 6.5), 1.5)
                tile = mix(tile, (34, 28, 52), pupil * inner)
                glint = blob(tile.shape, (cx + look[0] - 4, cy + look[1] - 4), (3, 3), 1.0)
                tile = mix(tile, (250, 248, 255), glint * inner * 0.9)
                upper = np.exp(-((yy - (cy - (ry - 3) * np.sqrt(np.clip(
                    1 - ((xx - cx) / rx) ** 2, 0, 1)))) / 3.2) ** 2)
                upper = upper * (abs(xx - cx) < rx)
                tile = mix(tile, (56, 36, 50), np.clip(upper, 0, 1)[..., None] * 0.9)
        return tile
    return paint


def mouth(kind):
    # half width, half opening, lip thickness, teeth
    half, gap, lip, teeth = {
        'pressed': (50, 0.0, 6, False),
        'small': (46, 6, 9, True),
        'open': (45, 13, 10, True),
        'wide': (50, 20, 10, True),
        'round': (27, 13, 11, False),
        'teeth': (46, 6, 7, True),
    }[kind]

    def paint(tile):
        h, w = tile.shape[:2]
        cx, cy = (549.7 - 530) * 4, (351.0 - 342) * 4
        # Paint skin over the original closed lips first.
        old = blob(tile.shape, (cx, cy + 3), (64, 24), 9.0)
        rows = np.linspace(0, 1, h)[:, None, None]
        skin = (np.array([240, 190, 176]) * (1 - rows)
                + np.array([234, 184, 166]) * rows) / 255
        tile = tile * (1 - old) + skin * old
        outer = blob(tile.shape, (cx, cy + gap * 0.35), (half + 6, gap + lip), 2.0)
        upper = blob(tile.shape, (cx, cy + gap * 0.35), (half + 6, gap + lip), 2.0, top=True)
        tile = mix(tile, (216, 72, 104), outer)
        tile = mix(tile, (188, 40, 80), upper)
        if gap == 0:
            yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
            line = np.exp(-((yy - cy) / 1.8) ** 2) * (abs(xx - cx) < half + 4)
            return mix(tile, (120, 18, 48), line[..., None])
        inside = blob(tile.shape, (cx, cy + gap * 0.35), (half - 4, gap), 1.5)
        tile = mix(tile, (72, 18, 40), inside)
        if teeth:
            depth = gap * (1.1 if kind == 'teeth' else 0.55)
            row = blob(tile.shape, (cx, cy + gap * 0.35 - gap), (half - 12, depth), 1.5)
            tile = mix(tile, (250, 243, 240), row * inside)
        if gap > 10:
            tongue = blob(tile.shape, (cx, cy + gap * 1.35), (half * 0.6, gap * 0.6), 2.0)
            tile = mix(tile, (206, 92, 110), tongue * inside * 0.9)
        shine = blob(tile.shape, (cx, cy + gap * 1.35 + lip * 0.45), (half * 0.45, 2.2), 2.0)
        return mix(tile, (246, 170, 186), shine * 0.6)
    return paint


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, required=True)
    parser.add_argument('--output', type=Path, default=Path('assets/images'))
    args = parser.parse_args()
    digest = hashlib.sha256(args.source.read_bytes()).hexdigest()
    if digest != SOURCE_SHA256:
        raise SystemExit('Expected the original T-pose artwork (see the docstring).')
    rgba = np.array(Image.open(args.source).convert('RGBA'))

    # Two unpainted black gaps beside her ears become hair.
    gaps = np.zeros(rgba.shape[:2], np.uint8)
    for x0, y0, x1, y1 in ((506, 326, 520, 352), (582, 324, 590, 338)):
        gaps[y0:y1, x0:x1] = (rgba[y0:y1, x0:x1, :3].max(-1) < 40) * 255
    gaps = cv2.dilate(gaps, np.ones((3, 3), np.uint8))
    rgba[..., :3] = cv2.inpaint(rgba[..., :3].copy(), gaps, 4, cv2.INPAINT_TELEA)

    cape, legs, body, arms = cut_layers(rgba)
    layers = {'cape': cape, 'leg0': legs[0], 'leg1': legs[1], 'body': body,
              'arm0': arms[0], 'arm1': arms[1]}
    atlas = np.zeros((ATLAS[1], ATLAS[0], 4), np.float32)
    for name, (x, y, w, h, ax, ay) in PARTS.items():
        atlas[ay:ay + h, ax:ax + w] = layers[name][y:y + h, x:x + w]
    colour = rgba[..., :3].astype(np.float32) / 255
    for i, kind in enumerate(EYE_TILES):
        tile = face_tile(colour, EYES, eyes(kind))
        x, y = EYE_SLOTS[i]
        atlas[y:y + 80, x:x + 288] = tile
    for i, kind in enumerate(MOUTH_TILES):
        x, y = 4 + i * 168, 1036
        atlas[y:y + 88, x:x + 160] = face_tile(colour, MOUTH, mouth(kind))

    a = atlas[..., 3:]
    rgb = np.where(a > 1e-4, atlas[..., :3] / np.maximum(a, 1e-4), 0)
    image = Image.fromarray(
        (np.clip(np.dstack([rgb, a]), 0, 1) * 255 + 0.5).astype(np.uint8), 'RGBA')
    path = args.output / 'neura_rig.webp'
    image.save(path, quality=92, alpha_quality=100, method=6)
    (args.output / 'neura_rig.json').write_text(json.dumps({
        'source_sha256': SOURCE_SHA256,
        'atlas_size': ATLAS,
        'atlas_decoded_rgba_bytes': ATLAS[0] * ATLAS[1] * 4,
        'atlas_sha256': hashlib.sha256(path.read_bytes()).hexdigest(),
        'parts': PARTS,
        'eye_tiles': dict(zip(EYE_TILES, EYE_SLOTS)),
        'mouth_tiles': MOUTH_TILES,
    }, indent=2) + '\n')
    print(path.stat().st_size)


if __name__ == '__main__':
    main()
