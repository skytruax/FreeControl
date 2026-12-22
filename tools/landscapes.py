"""Procedural landscapes. All distances are in pixels on the same 16:9 canvas."""

from math import cos, pi, sin
from random import Random

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageOps

W, H = 1920, 1080
Y, X = np.ogrid[:H, :W]
x, y = X.astype('f'), Y.astype('f')

# Zenith, sky, mist, cloud light, distant rock, shadow, spark; luminary (x, y, radius).
_SCENES = [
    ('060731 192baf 46eaff ff99f6 39379b 101544 ffa42b', (289, 358, 144)),  # Moonkeep
    ('300f42 cb4050 ffa449 fffda1 9b3851 391331 ffca64', (1550, 489, 163)),  # Red sands
    ('021725 0d7969 b2f880 fffcb2 167269 052833 e6ff63', (1360, 258, 0)),  # Highleaf
    ('020b27 10508c 9eefff 64ffc7 265694 091837 88faff', (1512, 249, 44)),  # Ice strait
    ('160d53 a94ed5 ffa2ac fff690 7940b2 26184d ffc654', (1550, 326, 76)),  # Sky isles
    ('100b25 762038 ff6032 ffb455 932036 250f26 ff6020', (1560, 389, 0)),  # Cinder sea
    ('042f66 179abc ffcd7c fffbe6 337899 10254b ffd872', (1425, 500, 62)),  # Trade wind
    ('180e39 6745ae ff9bda 86ebff 5d409d 1d1241 59f9ff', (416, 383, 85)),  # Ghostwood
    ('341955 b85070 ffd991 fff7b1 914761 291a3b ffb940', (356, 528, 89)),  # Amber pass
    ('100d29 6a2558 f77561 ffe5a0 703054 1c122e ff4541', (1516, 348, 114)),  # Eclipse
]


def _mix(a, b, t):
    return tuple(round(u + (v - u) * t) for u, v in zip(a, b))


def _wash(image, color, alpha):
    mask = np.broadcast_to(np.clip(alpha * 255, 0, 255).astype('B'), (image.height, image.width))
    image.paste(color, (0, 0, *image.size), Image.fromarray(mask))


def _noise(rng, scale, aspect=1, height=H):
    """Fractal value noise. Aspect < 1 gives long horizontal brush strokes."""
    result = np.zeros((height, W), 'f')
    amplitude = 1
    while scale >= 2:
        grid = rng.standard_normal((max(1, round(height / (scale * aspect))), round(W / scale)), 'f')
        result += amplitude * np.asarray(Image.fromarray(grid).resize((W, height), Image.Resampling.BICUBIC))
        scale *= .5
        amplitude *= .59
    return result


def _sky(scene, palette, sun, rng, r, vapor, cloud):
    dark, blue, mist, light, _, shadow, _ = palette
    cx, cy, radius = sun
    im = Image.new('RGB', (W, H), dark)
    _wash(im, blue, (y / 540) ** 1.6)
    _wash(im, mist, (y / 712) ** 4)
    dist = np.hypot(x - cx, y - cy)
    glow = np.exp(-dist / 310)
    night = scene in (0, 3, 7)
    flame = mist if night else light
    _wash(im, light, .72 * np.exp(-((x - (W - cx)) / 435) ** 2 - ((y - 485) / 195) ** 2))
    if night or scene in (4, 9):
        dust = np.exp(-((y + .45 * x - 850 + 38 * cloud) / 135) ** 2)
        _wash(im, light, dust * (.086 + .074 * cloud))
        d = ImageDraw.Draw(im, 'RGBA')
        for _ in range(3100 if night else 480):
            u, v, a = r.randrange(W), r.randrange(650), r.random() ** 4
            d.point((u, v), (235, 250, 255, int(40 + 210 * a)))
            if a > .86:
                if a > .976:
                    d.ellipse((u-6, v-6, u+6, v+6), (98, 208, 255, 35))
                    d.line((u - 5, v, u + 5, v), (170, 235, 255, 155))
                    d.line((u, v - 8, u, v + 8), (170, 235, 255, 155))
                d.ellipse((u - 1, v - 1, u + 1, v + 1), (225, 248, 255, 235))
    if scene == 3:
        t = (x + .27 * y + 44 * np.sin(x/254)) / 185
        for i, color in enumerate((light, (126, 100, 255), mist)):
            edge = 280 + 115 * i + 90 * np.sin(1.8 * t + i) + 38 * np.cos(t * 4) - y
            rays = _noise(rng, 50, 12)
            _wash(im, color, (.62 + .17 * rays) * np.exp(-abs(edge) / np.where(edge > 0, 118, 16)))
    _wash(im, flame, glow ** 1.9 * 1.28)
    if radius:
        limb = dist - radius
        _wash(im, flame, .72 * np.exp(-np.abs(limb) / 46))
        _wash(im, (255, 255, 241), 1.18 * np.exp(-np.maximum(limb, 0) / 4))
        if night:
            maria = _noise(rng, 43) + .45 * cloud
            _wash(im, blue, (limb < -3) * (.23 + .23 * np.tanh(maria) + .11 * (y - cy) / radius))
        if scene == 9:
            _wash(im, dark, limb < -3)
    # Ragged cloud banks, lit along the edge nearest the light.
    density = cloud + .51 * vapor - 1.42 + ((x - 960) / 830) ** 2 + .38 * np.sin(y / 69)
    opacity = np.clip(density + .55, 0, 1) * (.16 if scene in (2, 3, 7) else .54)
    opacity *= (.31 + .69 * np.clip(y / 482, 0, 1))
    _wash(im, dark, opacity * (.86 - glow))
    _wash(im, flame, opacity * (.15 + glow + .6 * np.exp(-density ** 2 * 3)))
    if scene == 5:
        plume = (x - cx + (cy-y)*.69 + 45*cloud) / (58 + abs(cy-y)*.56)
        _wash(im, dark, (.93 + .28*vapor) * np.exp(-plume**2) * np.clip((cy-y)/130, 0, 1))
    if scene in (0, 1, 4, 6, 8):
        d = ImageDraw.Draw(im, 'RGBA')
        for i in range(9):
            a, b = r.gauss(cx+52, 81), cy + r.gauss(19, 26)
            s = r.uniform(3, 11)
            d.polygon([(a-s, b-s*.46), (a, b), (a+s, b-s*.78), (a+s*.32, b),
                       (a, b+s*.33), (a-s*.45, b-s*.14)], (*shadow, 202))
    return im


def _pine(d, r, u, v, h, color):
    d.polygon([(u - .022*h, v), (u, v - h), (u + .022*h, v)], color)
    branches = max(8, int(h / 7))
    for side in (-1, 1):
        for i in range(branches):
            t = .03 + .86 * (i + r.random()) / branches
            w = h * (.012 + .17 * t**.79) * r.uniform(.47, 1) * side
            b = v - h * (1 - t)
            down = abs(w) * r.uniform(.22, .86)
            d.polygon([(u, b-h*.016), (u + w, b+down), (u, b+h*.046)], color)
            if h > 84:
                for j in range(1 + int(abs(w)*.61)):
                    f = r.random()
                    a, c = u + w*f, b + down*f
                    s = r.uniform(.1, .32)
                    d.polygon([(a, c), (a+w*s, c-h*.019), (a+w*s*.45, c),
                               (a+w*s, c+h*s*.22), (a, c+h*s*.12)], color)


def _mountains(im, rng, profile, color, lit, direction, snow, rough):
    """Project a strip of relief, keeping the nearest visible slope per pixel."""
    rows = 240
    z = np.arange(rows)[:, None]
    terrain = _noise(rng, 118, .69, rows) * rough
    drift = (X + z * np.sin(x / 137) * .62 + terrain * .47).clip(0, W - 1).astype(int)
    terrain += profile[drift] + z * 1.47
    slope = -np.gradient(terrain, axis=1) * direction
    depth = np.full((H, W), -1, 'i2')
    np.maximum.at(depth, (terrain.astype(int).clip(0, H - 1), X), z)
    np.maximum.accumulate(depth, axis=0, out=depth)
    value = .19 + .19 * np.tanh(slope[depth, X] * .78 - .34)
    if snow:
        value += (.12 + value*1.3) * np.clip((578 - y - slope[depth, X] ** 2 * 3) / 96, 0, 1)
    _wash(im, color, depth >= 0)
    _wash(im, lit, value * np.exp(-abs(depth) / 118) * (depth >= 0))


def _arches(d, r, u, v, span, count, color, light, lamp):
    width = span * .09
    for i in range(count):
        a = u + span * i
        b = v - i * 2
        arch = [(a + span*(.5 + .41*cos(t)), b + span*(.85 - .66*sin(t))) for t in np.linspace(0, pi, 13)]
        d.polygon([(a, b), (a + span, b)] + arch, color)
        d.line((a, b, a + span, b), light, 2)
        for p in (a, a + span):
            d.rectangle((p-width, b, p+width, H), color)
            d.rectangle((p+width*.35, b, p+width, H), _mix(color, light, .28))
            if span > 100:
                top = b - width*r.uniform(.4, 6)
                d.polygon([(p-width, b), (p-width, top+14), (p, top), (p+width, top+6), (p+width, b)], color)
                d.line((p+width, top+6, p+width, b+span*1.7), light, 3)
            else:
                d.polygon([(p-width, b), (p, b-width*3), (p+width, b)], color)
                d.line((p, b-width*1.6, p, b-width*.5), lamp, 2)
            for t in (0, .8, .88):
                d.rectangle((p - span*.125, b + span*t, p + span*.125, b + span*(t+.06)), color)
        for j in range(int(span / 6)):
            a1 = a + j * 6
            d.rectangle((a1, b - r.uniform(0, width*.54), a1 + 3, b), color)


def _keep(d, r, cx, base, scale, wall, rim, lamp):
    for row, count in enumerate((18, 11, 26, 40)):
        for i in range(count):
            offset = r.uniform(-185, 185) if i or row != 1 else 0
            u = cx + offset * scale
            h = (1 - abs(offset) / 305) * (300, 372, 197, 97)[row] * scale
            h *= r.uniform(.51, 1) if i or row != 1 else 1.07
            w = scale * r.uniform(7, 19) * (1 if row < 3 else .61)
            tip = base - h
            eave = tip + min(h * .44, w * r.uniform(3.5, 7))
            stone = _mix(wall, rim, r.uniform(.02, .14) + (.21 if row == 0 else 0))
            d.rectangle((u-w, eave, u+w, base+16), stone)
            d.rectangle((u-w, eave, u-w*.45, base), _mix(stone, rim, .22))
            d.rectangle((u+w*.58, eave, u+w, base), wall)
            for band in np.arange(eave, base, w*2.61):
                d.rectangle((u-w*1.15, band, u+w*1.15, band+w*.24), wall)
                d.line((u-w*1.15, band, u+w*.52, band), _mix(stone, rim, .48))
            for side in (1, -1):
                hip = (u+w*.86*side, eave - (eave-tip)*.19)
                d.polygon([(u, eave), (u, tip), hip, (u+w*1.48*side, eave)],
                          wall if side > 0 else _mix(stone, rim, .21))
                d.line([(u, tip), hip, (u+w*1.48*side, eave)], stone if side > 0 else rim)
            d.line((u, tip-w*1.45, u, tip+w), wall, 2)
            if h > 287 * scale:
                d.polygon([(u, tip-w), (u+w, tip-w*1.16), (u+w*3, tip-w*.75),
                           (u+w, tip-w*.62), (u, tip-w*.28)], lamp)
            for b in np.arange(eave + .57*w, base - w*.8, w*1.3):
                for j in (-.74, -.35, .05, .49):
                    a = u + w*j
                    tint = r.choice([wall, wall, wall, lamp, _mix(lamp, (255, 255, 255), .42)])
                    d.line((a, b, a, b+w*.52), tint, max(1, round(w*.19)))


def _grove(d, r, u, v, size, color, rim):
    """Bent trunks, forking boughs and trails of moss."""
    def branch(a, b, angle, length, width, level):
        for i in range(6):
            angle += r.uniform(-.21, .21)
            p, q = a + length * sin(angle) / 6, b - length * cos(angle) / 6
            w = width * (1 - i * .112)
            d.line((a, b, p, q), color, max(1, int(w)))
            d.ellipse((a-w/2, b-w/2, a+w/2, b+w/2), color)
            if level and i in (3, 5):
                branch(p, q, .65*angle + (1 if i == 3 else -1)*r.uniform(.42, 1.1),
                       length * .69, w * .71, level - 1)
            a, b = p, q
        if level:
            return
        for _ in range(28):
            p, q = r.gauss(a, 60), r.gauss(b, 31)
            tint = _mix(color, rim, r.random()**3*.21)
            for j in range(14):
                m, n, w = r.gauss(p, 11), r.gauss(q, 9), r.uniform(3, 15)
                d.polygon([(m-w, n), (m, n-w*.55), (m+w, n-w*.34), (m+w*.42, n+w*.36)], tint)
            if r.random() < .11:
                d.line((p, q, p-4, q+r.uniform(25, 195)), color, 2)
    branch(u, v, r.uniform(-.22, .22), 480 * size, 101 * size, 4)


def _ship(d, u, v, scale, hull, canvas):
    def points(*pairs):
        return [(u + a*scale, v - b*scale) for a, b in pairs]

    d.polygon(points((-88, 0), (-107, 38), (-44, 22), (58, 21), (122, 43), (81, 0)), hull)
    d.line(points((-97, 21), (53, 10), (159, 56)), hull, 3)
    for a, height in ((-69, 166), (-12, 253), (56, 199)):
        tip = (a, height)
        d.line(points(tip, (a, 16)), hull, max(1, int(scale*5)))
        d.polygon(points(tip, (a-56, height-10), (a, height-14)), hull)
        for b in (-104, 36, 151):
            d.line(points(tip, (b, 48)), hull)
        for i in range(3):
            w, h = 24 + 6*i, height*.23
            b = height-24-i*h
            d.line(points((a-w, b), (a+w, b)), hull, 2)
            d.polygon(points((a-w+6, b), (a+w, b), (a+w+8, b-h*.49), (a+w, b-h+4),
                             (a-w, b-h), (a-w+12, b-h*.51)), _mix(hull, canvas, .28+i*.19))


def _sea(im, rng, horizon, cx, shade, glow, glint):
    depth = np.arange(H - horizon, dtype='f')[:, None]
    waves = _noise(rng, 87, .064, H - horizon)
    ripple = waves * (.07 * depth + 3)
    row = (horizon - 1 - abs(depth * 1.86 + ripple)).clip(0).astype(int)
    water = Image.fromarray(np.asarray(im)[row, (X + ripple * .35).clip(0, W-1).astype(int)])
    _wash(water, shade, .19 + depth * .0012)
    beam = np.exp(-((x - cx + ripple * 4) / (65 + .42 * depth)) ** 2)
    _wash(water, glow, .15 + .32 * beam + .09 * waves)
    _wash(water, glint, (beam + .14) * np.maximum(0, waves - .85) * 1.9)
    im.paste(water, (0, horizon))


def render(w, h, scene):
    """Return an opaque RGBA painting; wide banners crop the same composition."""
    if not 0 <= scene < len(_SCENES):
        raise ValueError('scene must be 0..9')
    colors, sun = _SCENES[scene]
    palette = [tuple(bytes.fromhex(c)) for c in colors.split()]
    _, _, mist, light, rock, shadow, spark = palette
    cx, cy, _ = sun
    r, rng = Random(183 + scene), np.random.default_rng(614 + scene)
    vapor = _noise(rng, 168, .23)
    cloud = _noise(rng, 226, .62)
    im = _sky(scene, palette, sun, rng, r, vapor, cloud)
    d = ImageDraw.Draw(im, 'RGBA')
    forest = scene in (2, 7)
    firs = scene in (0, 3, 4, 8)
    horizon = (803, 826, 814, 760, 955, 868, 735, 823, 848, 800)[scene]
    edge = abs((x[0] - r.uniform(800, 1130)) / 960) ** 1.6
    for k in range(3):
        color = _mix(rock, shadow, k * .39)
        if forest:
            for i in range(12 - k*4):
                a = r.uniform(0, W) if not k else r.choice((0, W)) + r.gauss(0, 320)
                _grove(d, r, a, 950, 1 + k*.18, color, mist)
            _wash(im, mist, (.62 - .21*k) * (.22 + y/1028 + vapor*.14))
        else:
            ridge = 626 + k*84 - edge*(337 if scene == 3 else 208)
            relief = _noise(rng, 348, height=1)[0]
            if scene == 0 and k == 0:
                ridge = np.interp(x[0], [0, 80, 266, 360, 505, 620, 836, 958, 1287, 1610, 1900],
                                  [414, 329, 521, 540, 408, 512, 638, 594, 577, 507, 350])
            else:
                ridge += relief * (38 if k == 2 else 55)
            if scene in (1, 6):
                ridge += 8.9*np.sin(ridge/9) + (24 if scene == 1 else x[0]*.21)
            if scene == 4:
                ridge += 145
            _mountains(im, rng, ridge, color, mist if scene == 0 else light, 1 if cx < W/2 else -1,
                       scene in (0, 3, 8), 7 if scene == 1 else 22)
        _wash(im, mist, (.56 - k*.14) * np.clip((y - 418 - 79*k + vapor*35) / 237, 0, 1))
    if forest or scene == 8:
        beams = _noise(rng, 85, height=1)[0, ((x + y*.55)*.76).astype(int)]
        _wash(im, light, (.09 + beams*.102) * np.exp(-((y-480) / 421) ** 2))

    # The skyline sits behind the nearer bank, so trees partially cover its foundations.
    grain = _noise(rng, 66, 2.4)
    land = 886 - edge * 263 + _noise(rng, 122, height=1)[0] * 19
    if scene in (0, 4, 8, 9):
        u, v, scale = {0: (1620, 615, 1), 4: (299, 538, .82), 8: (1633, 688, .54),
                       9: (1550, 679, .88)}[scene]
        if scene == 0:
            _arches(d, r, u-450, v+54, 64, 6, shadow, rock, spark)
            land = np.minimum(land, v+40 + abs(x[0]-u+458)**.89*2.78 + grain[1]*11)
        _keep(d, r, u, v, scale, shadow, _mix(mist, light, .3), spark)
        if scene != 4:
            land = np.minimum(land, v-5 + np.maximum(0, abs(x[0]-u) - scale*208)*2 + grain[0]*6)
        else:
            land += 221
            for a, b, width in ((u, v, 174), (1638, 531, 95), (1402, 388, 38), (497, 305, 31)):
                cliff = width - abs(x-a) - (y-b)*.7 + grain*(width*.11+5)
                island = (cliff > 0) & (y >= b-6 + grain*4)
                _wash(im, shadow, island)
                _wash(im, rock, island * (.32 + grain*.24))
                for j in range(width):
                    _pine(d, r, r.uniform(a-width*.89, a+width*.89), b+6, r.uniform(12, 53), shadow)
    if scene in (1, 7):
        _arches(d, r, 59, 434, 144, 3, shadow, rock, spark)
        _arches(d, r, 549, 533, 102, 1, shadow, rock, spark)
    if scene == 6:
        for u, size in ((1554, .28), (1344, .39), (427, 1.22)):
            _ship(d, u, horizon, size, _mix(rock, shadow, size*.75), light)
    if scene == 5:
        land = np.minimum(land, cy + np.maximum(0, abs(x[0]-cx)-59)**.88 * 1.51 + grain[0]*14)
    cut = y - land + grain * 7
    _wash(im, shadow, cut > 0)
    _wash(im, rock, (cut > 0) * (.32 + grain*.25) * np.exp(-abs(cut) / 166))
    if firs:
        for i in range(1100):
            a = r.randrange(W)
            _pine(d, r, a, land[a]+10, r.uniform(14, 44), shadow)
    if scene in (0, 4):
        falls = [(1441, 39), (1490, 14), (1507, 5)] if scene == 0 else [(167, 14), (404, 37), (1665, 22)]
        flow = sum(np.exp(-((x-a)/width*2)**2) for a, width in falls) * rng.uniform(.56, 1.05, (1, W))
        drop = np.maximum(0, y-v-9-grain*3)
        strands = flow[0, (X + (drop/73)**2 + grain*1.82).astype(int).clip(0, W-1)]
        _wash(im, (154, 251, 255), strands * np.clip(drop/10, 0, 1) * np.clip(1.4-drop/290, 0, 1))
        if scene == 0:
            spray = ((x-1456)/94)**2 + ((y-horizon+vapor*10)/32)**2
            _wash(im, mist, (1 + cloud*.26) * np.exp(-spray))
    if scene == 5:
        depth = (y - cy).clip(0)
        phase = (x - cx + grain*14 + cloud*17) / (9 + depth*.079)
        cracks = abs(np.sin(phase + 1.55*np.cos(.49*phase)))
        heat = np.exp(-cracks * (1.8 + depth/45)) * np.clip(1.36 - abs(phase)*.088, 0, 1)
        heat *= (cut > -6) * np.clip(1.3 + cloud*.51 + vapor*.23, .15, 1)
        _wash(im, spark, heat * 1.58)
        _wash(im, light, heat**3 * (.88 + vapor*.38))
    _wash(im, mist, np.exp(-((y-horizon + vapor*25) / 76) ** 2)*.44)
    if scene == 1:
        for i in range(4):
            dune = y - (738 + i*80 + 59*np.sin(x/346 + 2*i) + vapor*3)
            _wash(im, _mix(rock, shadow, i*.32), dune > 0)
            _wash(im, mist, (dune > 0) * np.exp(-abs(dune)/51) * (.4 + .37*np.sin(x/280 + i)))
    elif scene != 4:
        _sea(im, rng, horizon, 680 if scene == 0 else cx, shadow, mist, _mix(light, mist, .52))
    # Foreground silhouettes and airborne particles stay out of the reflections.
    for k in range(2):
        color = _mix(shadow, (1, 3, 16), .34 + k*.42)
        shore = horizon + 293 + 123*k - edge*(329 + k*34) + _noise(rng, 216, height=1)[0]*34
        if scene in (1, 4, 6):
            shore += 93
        _wash(im, color, y > shore + grain*7)
        if firs:
            for i in range(330):
                a = r.randrange(W)
                _pine(d, r, a, shore[a]+15, r.uniform(25, 95) * (edge[a]+.44), color)
            for a in (35, 126, 1819, 1881):
                _pine(d, r, a, shore[a]+25, r.uniform(166, 355), color)
        elif forest:
            for i in range(3600):
                a = r.randrange(W)
                b = shore[a] + 8
                d.polygon([(a-4, b), (a+r.gauss(0, 16), b-r.uniform(10, 64)), (a+3, b)], color)
    if forest:
        for a in ((56, 1870) if scene == 2 else (1895,)):
            _grove(d, r, a, 1130, 1.56, color, mist)
        _wash(im, rock, .15 * grain + .13 * cloud)
    for i in range(1100 if forest or scene == 5 else 230):
        a, b = r.uniform(0, W), r.gauss(914, 149)
        radius = r.random() ** 3 * 3.1
        if radius > 1.55:
            for size in (radius*4, radius*2):
                d.ellipse((a-size, b-size, a+size, b+size), (*spark, 18))
        d.ellipse((a-radius, b-radius, a+radius, b+radius), (*spark, r.randrange(50, 246)))

    bright = im.point(lambda c: max(0, c - 181) * 2.63)
    for radius in (6, 26):
        im = ImageChops.screen(im, bright.filter(ImageFilter.GaussianBlur(radius)))
    texture = rng.standard_normal((H, W), 'f')*1.82 + vapor*1.4
    im = Image.fromarray(np.clip(np.asarray(im) + texture[:, :, None], 0, 255).astype('B'))
    return ImageOps.fit(im, (w, h), Image.Resampling.LANCZOS).convert('RGBA')
