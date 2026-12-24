"""Build Neura's walk-cycle atlas and arms-down portrait from her T-pose art.

    python3 tools/build_neura_walk_cycle.py --source /path/to/tpose.png

The source is the original 1100 x 1500 `neura_fullbody.png`, recoverable from
git history at commit 4a6db8d. Needs numpy, opencv-python-headless and Pillow
at artwork build time only. Nothing here ships in the app.

The painting is cut into cape, legs, body and arms. Each part is a small mesh
moved by a front-view gait: joints swing in depth and are projected through a
camera that looks slightly down, so a forward foot sits lower and larger.
"""

import argparse
import hashlib
import json
import math
from pathlib import Path

import cv2
import numpy as np
from PIL import Image

SOURCE = (1100, 1500)
SOURCE_SHA256 = '1a158ac9691f5305d537a0df1d0f4181f338994f93b5a212036080318d98cc95'
CROP = (286, 172, 528, 1152)  # x, y, width, height in source pixels
FRAMES, COLUMNS = 24, 8
FRAME = (264, 576)
CYCLE_MS = 1200
MIDLINE = 548.5
PITCH = math.radians(13)
STEP = 12  # mesh spacing in source pixels


def smooth(a, b, x):
    t = np.clip((np.asarray(x, float) - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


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


def draw(canvas, layer, box, warp):
    """Rasterise one mesh: `warp` maps source points to canvas points."""
    x0, y0, x1, y1 = box
    xs = np.linspace(x0, x1, max(2, round((x1 - x0) / STEP) + 1))
    ys = np.linspace(y0, y1, max(2, round((y1 - y0) / STEP) + 1))
    gx, gy = np.meshgrid(xs, ys)
    px, py, light = warp(gx, gy)
    h, w = canvas.shape[:2]
    mx = np.full((h, w), -10, np.float32)
    my = np.full((h, w), -10, np.float32)
    ml = np.ones((h, w), np.float32)
    src = np.stack([gx, gy, np.broadcast_to(light, gx.shape)], -1)
    dst = np.stack([px - CROP[0], py - CROP[1]], -1)
    for j in range(len(ys) - 1):
        for i in range(len(xs) - 1):
            q = [(j, i), (j, i + 1), (j + 1, i + 1), (j + 1, i)]
            for tri in ((q[0], q[1], q[2]), (q[0], q[2], q[3])):
                d = np.array([dst[t] for t in tri])
                s = np.array([src[t] for t in tri])
                e1, e2 = d[1] - d[0], d[2] - d[0]
                det = e1[0] * e2[1] - e1[1] * e2[0]
                if det < 1e-6:  # folded away from the viewer
                    continue
                lx, ly = np.floor(d.min(0)).astype(int)
                hx, hy = np.ceil(d.max(0)).astype(int) + 1
                lx, ly, hx, hy = max(lx, 0), max(ly, 0), min(hx, w), min(hy, h)
                if lx >= hx or ly >= hy:
                    continue
                X, Y = np.meshgrid(np.arange(lx, hx), np.arange(ly, hy))
                u = ((X - d[0, 0]) * e2[1] - (Y - d[0, 1]) * e2[0]) / det
                v = ((Y - d[0, 1]) * e1[0] - (X - d[0, 0]) * e1[1]) / det
                hit = (u >= -1e-6) & (v >= -1e-6) & (u + v <= 1 + 1e-6)
                val = s[0] + u[..., None] * (s[1] - s[0]) + v[..., None] * (s[2] - s[0])
                for plane, k in ((mx, 0), (my, 1), (ml, 2)):
                    plane[ly:hy, lx:hx][hit] = val[..., k][hit]
    part = cv2.remap(layer, mx, my, cv2.INTER_LINEAR,
                     borderMode=cv2.BORDER_CONSTANT, borderValue=(0, 0, 0, 0))
    part[..., :3] = np.minimum(part[..., :3] * ml[..., None], part[..., 3:])
    canvas[:] = part + canvas * (1 - part[..., 3:])


def bump(t, centre, width):
    d = (t - centre + 0.5) % 1 - 0.5
    return math.exp(-(d / width) ** 2)


def leg_angles(t, amount):
    """Hip, knee and foot angles; t = 0 is heel strike, 0.6 is toe-off."""
    hip = 3 + 21 * math.cos(2 * math.pi * t)
    knee = 5 + 11 * bump(t, 0.14, 0.09) + 54 * bump(t, 0.73, 0.13)
    foot = 12 * bump(t, 0.0, 0.08) - 42 * bump(t, 0.62, 0.10)
    return [math.radians(a * amount) for a in (hip, knee, foot)]


def drop(angle):
    return math.cos(angle) * math.cos(PITCH) + math.sin(angle) * math.sin(PITCH)


HIP, KNEE, ANKLE, SOLE = 720.0, 935.0, 1190.0, 1306.0


def pose_frame(layers, t, amount):
    cape, legs, body, arms = layers
    canvas = np.zeros((CROP[3], CROP[2], 4), np.float32)
    phases = [t % 1, (t + 0.5) % 1]
    angles = [leg_angles(p, amount) for p in phases]
    wave = 2 * math.pi * t

    # The planted foot carries her: the longer leg sets the pelvis height.
    def reach(a):
        hip, knee, _ = a
        return 215 * math.cos(hip) + 255 * math.cos(hip - knee)

    bob = 0.7 * (470 - max(reach(a) for a in angles))
    # Weight moves over the planted leg (image-left is planted near t = 0.3).
    sway = -9 * amount * math.sin(wave)
    roll = math.radians(1.7) * amount * math.sin(wave)
    chest = -math.radians(1.5) * amount * math.sin(wave)

    def torso(x, y):
        """Pelvis tilts with the step; chest counters it; head stays level."""
        up = smooth(690, 520, y)
        turn = roll * (1 - up) + chest * up * smooth(330, 420, y)
        lean = sway * (1 - 0.55 * smooth(720, 420, y))
        return (x + lean - (y - 700) * turn * 0.35,
                y + bob + (x - MIDLINE) * turn)

    def cape_warp(x, y):
        hang = smooth(470, 1240, y)
        lag = wave - 1.1 * hang
        dx = amount * hang * (-13 * np.sin(lag)
                              + 5 * np.sin(2 * wave + (x - MIDLINE) / 60))
        dy = amount * hang * 5 * np.sin(2 * wave - 1.0 + (x - MIDLINE) / 90)
        tx, ty = torso(x, np.minimum(y, 560))
        return tx + dx, ty + np.maximum(y - 560, 0) + dy, 1.0

    draw(canvas, cape, (296, 460, 802, 1256), cape_warp)

    def leg_warp(side):
        hip, knee, foot = angles[side]
        sign = -1 if side == 0 else 1
        thigh, shin = drop(hip), drop(hip - knee)
        toe = float(np.clip(math.cos(PITCH) - 0.55 * math.sin(foot), 0.78, 1.32))
        z_knee = 215 * math.sin(hip)
        z_ankle = z_knee + 255 * math.sin(hip - knee)

        def warp(x, y):
            tx, ty = torso(x, y)
            cx = MIDLINE + sign * 45.5
            below = (np.clip(y, HIP, KNEE) - HIP) * thigh
            below = below + (np.clip(y, KNEE, ANKLE) - KNEE) * shin
            below = below + np.maximum(y - ANKLE, 0) * toe
            z = np.interp(y, [HIP, KNEE, ANKLE, SOLE],
                          [0, z_knee, z_ankle, z_ankle + 20])
            hx, hy = torso(cx, HIP)
            down = smooth(HIP, SOLE, y)
            # Feet track towards her centre line and stay put as she sways.
            centre = hx + down * (-sign * 11 * amount - sway)
            size = 1 + 0.00055 * z
            w = smooth(675, 790, y)
            px = tx * (1 - w) + (centre + (x - cx) * size) * w
            py = ty * (1 - w) + (hy + below + np.minimum(y - HIP, 0)) * w
            return px, py, 1 + w * np.clip(0.0011 * z, -0.2, 0.05)
        return warp, z_ankle

    warps = [leg_warp(0), leg_warp(1)]
    for side in sorted((0, 1), key=lambda s: warps[s][1]):
        box = (446, 636, 552, 1312) if side == 0 else (545, 636, 651, 1312)
        draw(canvas, legs[side], box, warps[side][0])

    def arm_warp(side):
        sign = -1 if side == 0 else 1
        swing = -math.cos(2 * math.pi * (phases[side] - 0.03))
        upper = math.radians((2 + 19 * swing) * amount)
        fore = upper + math.radians(9 + (13 + 11 * swing) * amount)
        out = math.radians(9)
        # Centre line sampled along the arm from shoulder (0) to fingertip.
        s = np.arange(0, 400.0)
        bend = smooth(0, 44, s) * (math.pi / 2 - out - math.radians(8))
        heading = math.radians(8) * smooth(0, 44, s) + bend
        drop_in = 0.10 * smooth(110, 250, s)  # forearm eases inwards
        heading = heading + drop_in
        depth = np.interp(s, [40, 120, 165, 400], [upper, upper, fore, fore])
        scale = np.where(s < 40, 1.0, [drop(a) for a in depth])
        scale = 1 + (scale - 1) * smooth(25, 60, s)
        lx = np.cumsum(np.cos(heading))
        ly = np.cumsum(np.sin(heading) * scale)
        lz = np.cumsum(np.sin(depth) * smooth(25, 60, s))

        def warp(x, y):
            along = np.clip((x - (MIDLINE + sign * 58.5)) * sign, 0, 399)
            # The painted arm slopes gently down towards the hand.
            axis = 437 + 0.135 * along
            v = y - axis
            # A painted T-pose deltoid is too bulky once the arm hangs.
            v = np.where(v < 0, v * (1 - 0.24 * smooth(0, 25, along)
                                     * smooth(105, 50, along)), v)
            a = np.interp(along, s, heading)
            z = np.interp(along, s, lz)
            size = 1 + 0.0007 * z
            ox, oy = torso(MIDLINE + sign * 58.5, 437.0)
            px = ox + sign * (np.interp(along, s, lx) - v * np.sin(a) * size)
            py = oy + np.interp(along, s, ly) + v * np.cos(a) * size
            return px, py, 1 + np.clip(0.0009 * z, -0.12, 0.04)
        return warp

    for side in (0, 1):
        box = (112, 384, 490, 504) if side == 0 else (607, 384, 985, 504)
        draw(canvas, arms[side], box, arm_warp(side))
    draw(canvas, body, (444, 184, 653, 744),
         lambda x, y: (*torso(x, y), 1.0))
    return canvas


def to_image(canvas, size=None):
    if size:
        canvas = cv2.resize(canvas, size, interpolation=cv2.INTER_AREA)
    a = canvas[..., 3:]
    rgb = np.where(a > 1e-4, canvas[..., :3] / np.maximum(a, 1e-4), 0)
    out = np.dstack([rgb, a])
    return Image.fromarray((np.clip(out, 0, 1) * 255 + 0.5).astype(np.uint8), 'RGBA')


def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, required=True)
    parser.add_argument('--output', type=Path, default=Path('assets/images'))
    parser.add_argument('--preview', type=Path)
    args = parser.parse_args()
    if sha256(args.source) != SOURCE_SHA256:
        raise SystemExit('Expected the original T-pose artwork (see the docstring).')
    layers = cut_layers(np.array(Image.open(args.source).convert('RGBA')))

    atlas = Image.new('RGBA', (COLUMNS * FRAME[0], FRAMES // COLUMNS * FRAME[1]))
    bounds = []
    for i in range(FRAMES):
        frame = to_image(pose_frame(layers, i / FRAMES, 1.0), FRAME)
        box = frame.getchannel('A').getbbox()
        if not (0 < box[0] < box[2] < FRAME[0] and 0 < box[1] < box[3] < FRAME[1]):
            raise ValueError(f'Clipped frame {i}: {box}')
        bounds.append(box)
        atlas.paste(frame, (i % COLUMNS * FRAME[0], i // COLUMNS * FRAME[1]))
    standing = Image.new('RGBA', SOURCE)
    standing.paste(to_image(pose_frame(layers, 0.0, 0.0)), CROP[:2])

    args.output.mkdir(parents=True, exist_ok=True)
    atlas_path = args.output / 'neura_walk_cycle.webp'
    body_path = args.output / 'neura_fullbody.png'
    atlas.save(atlas_path, quality=90, alpha_quality=100, method=6)
    standing.save(body_path, optimize=True)
    (args.output / 'neura_walk_cycle.json').write_text(json.dumps({
        'source_sha256': SOURCE_SHA256,
        'source_size': SOURCE,
        'crop': CROP,
        'frame_count': FRAMES,
        'columns': COLUMNS,
        'frame_size': FRAME,
        'cycle_ms': CYCLE_MS,
        'atlas_size': atlas.size,
        'atlas_decoded_rgba_bytes': atlas.width * atlas.height * 4,
        'frame_alpha_bounds': bounds,
        'atlas_sha256': sha256(atlas_path),
        'standing_sha256': sha256(body_path),
    }, indent=2) + '\n')
    if args.preview:
        cards = []
        for i in range(FRAMES):
            x, y = i % COLUMNS * FRAME[0], i // COLUMNS * FRAME[1]
            card = Image.new('RGBA', (FRAME[0] + 40, FRAME[1] + 20), '#14122a')
            card.alpha_composite(atlas.crop((x, y, x + FRAME[0], y + FRAME[1])), (20, 10))
            cards.append(card.convert('RGB'))
        args.preview.parent.mkdir(parents=True, exist_ok=True)
        cards[0].save(args.preview, save_all=True, append_images=cards[1:],
                      duration=CYCLE_MS // FRAMES, loop=0)
    print(atlas_path.stat().st_size, body_path.stat().st_size, atlas.size)


if __name__ == '__main__':
    main()
