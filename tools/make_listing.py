#!/usr/bin/env python3
"""Compose simulator captures and original landscapes for CurseForge and GitHub.

    python3 tools/game_icons.py
    python3 tools/sim/capture-gallery.py
    python3 tools/make_listing.py                 # all pictures, web copies, listing HTML
    python3 tools/make_listing.py hero pages      # only the ones named
    python3 tools/make_listing.py --placeholders  # offline diagrams, no simulator needed
"""
import functools
from pathlib import Path
import sys

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import landscapes  # noqa: E402
import make_art  # noqa: E402
import preview  # noqa: E402
from preview import CONTENT, COUNTS, STATES, Painter, paste, sized  # noqa: E402

ROOT = HERE.parent
OUT = ROOT / 'curseforge'
GALLERY, WEB, DOCS = OUT / 'gallery', OUT / 'web', ROOT / 'docs'
W, H = 1920, 1080
GOLD, WHITE, INK = '#ffe3a3', '#fff9e8', '#102f44'
BRONZE = '#562e17'
PLACEHOLDERS = False


@functools.lru_cache(maxsize=None)
def font(size, weight='Bold'):
    path = Path.home() / f'.local/share/fonts/Inter/Inter-{weight}.ttf'
    return ImageFont.truetype(str(path) if path.exists() else 'DejaVuSans-Bold.ttf', round(size))


def text(canvas, x, y, string, size, color=INK, weight='SemiBold', anchor='mm'):
    face = font(size, weight)
    d = ImageDraw.Draw(canvas)
    stroke = max(1, round(size / 20))
    bounds = d.textbbox((x, y), string, font=face, anchor=anchor, stroke_width=stroke)
    if min(bounds[:2]) < 0 or bounds[2] > canvas.width or bounds[3] > canvas.height:
        raise ValueError(f'Clipped text: {string!r} at {bounds}')
    # Keep thin lettering dark even on clouds, with a soft light keyline over foliage.
    pad = stroke * 9
    left, top, right, bottom = map(int, bounds)
    halo = Image.new('L', (right - left + 2*pad, bottom - top + 2*pad))
    ImageDraw.Draw(halo).text((x - left + pad, y - top + pad), string, font=face, anchor=anchor,
                              fill=214, stroke_width=stroke * 3)
    canvas.paste(WHITE, (left - pad, top - pad, right + pad, bottom + pad), halo.filter(ImageFilter.GaussianBlur(stroke * 2.8)))
    d.text((x, y), string, font=face, anchor=anchor, fill=color, stroke_width=stroke, stroke_fill=WHITE)


def title(canvas, x, y, string, size):
    # LifeCraft by Eliot Truelove is a local build input, not part of the package.
    path = HERE / '.font-cache/LifeCraft_Font.ttf'
    if not path.exists():
        text(canvas, x, y, string, round(size * .62), INK, 'Black')
        return
    face = ImageFont.truetype(str(path), size)
    fill = Image.new('L', canvas.size)
    ImageDraw.Draw(fill).text((x, y), string, font=face, fill=255, anchor='mm')
    edge = Image.new('L', canvas.size)
    ImageDraw.Draw(edge).text((x, y), string, font=face, fill=255, anchor='mm', stroke_width=round(size * .043))
    canvas.paste(INK, (0, 0, *canvas.size), ImageChops.offset(edge.filter(ImageFilter.GaussianBlur(7)), 0, 6))
    canvas.paste(GOLD, (0, 0, *canvas.size), edge.filter(ImageFilter.MaxFilter(5)))
    canvas.paste(INK, (0, 0, *canvas.size), edge)
    _, top, _, bottom = fill.getbbox()
    t = np.linspace(0, 1, bottom - top)[:, None] ** 1.7
    color = (1 - t) * [255, 255, 245] + t * [245, 188, 92]
    strip = Image.fromarray(color.astype('B')[:, None, :]).resize((canvas.width, bottom - top))
    canvas.paste(strip, (0, top), fill.crop((0, top, canvas.width, bottom)))
    lip = ImageChops.subtract(fill, ImageChops.offset(fill, 0, max(1, size // 80)))
    canvas.paste('white', (0, 0, *canvas.size), lip)


def ornament(canvas, x, y, half):
    d = ImageDraw.Draw(canvas)
    for side in (-1, 1):
        d.line((x + side * 16, y, x + side * half, y), fill='#95632f', width=3)
        d.line((x + side * 16, y - 1, x + side * half, y - 1), fill=GOLD)
        for off, r in ((0, 9), (half, 4)):
            cx = x + side * off
            d.polygon([(cx - r, y), (cx, y - r), (cx + r, y), (cx, y + r)], fill=GOLD, outline='#95632f', width=2)


def backdrop(scene, w=W, h=H):
    canvas = landscapes.render(w, h, scene)
    # Four inlaid compass points. Leave the edges open around the landscape and credits.
    crown = Image.new('RGBA', (850, 850))
    d = ImageDraw.Draw(crown)
    for line, width in [('#815529', 9), (GOLD, 6), (WHITE, 2)]:
        for p, q in ((795, 66), (66, 502)):
            d.line((66, 66, p, q), line, width)
        d.arc((66, 66, 242, 242), 180, 270, line, width)
    for cx, cy, r in [(66, 66, 30), (66, 502, 12), (795, 66, 12)]:
        d.polygon([(cx - r, cy), (cx, cy - r), (cx + r, cy), (cx, cy + r)], GOLD, '#815529', 5)
    d.ellipse((55, 55, 77, 77), INK)
    dim = round(h * .247)
    corner = crown.resize((dim, dim), Image.Resampling.LANCZOS)
    for x, y in ((0, 0), (0, h - dim), (w - dim, h - dim), (w - dim, 0)):
        canvas.alpha_composite(corner, (x, y))
        corner = corner.transpose(Image.Transpose.ROTATE_90)
    return canvas


def credit(canvas, spells=True, illustrated=False, size=18):
    line = 'Illustrated controls' if PLACEHOLDERS or illustrated else 'FreeControl in the Forever UI simulator'
    line += '   /   Illustrated landscape'
    if spells:
        line += '   /   Placeholder icons' if PLACEHOLDERS else '   /   Spell icons \u00a9 Blizzard Entertainment'
    text(canvas, canvas.width / 2, canvas.height - size * 1.7, line, size)


def slide(scene, heading, sub, spells=True, illustrated=False):
    canvas = backdrop(scene)
    paste(canvas, sized(logo(), 56, 56), 97, 80)
    text(canvas, 134, 80, 'FreeControl', 29, INK, 'Bold', 'lm')
    title(canvas, 960, 151, heading, 106)
    ornament(canvas, 960, 230, 190)
    text(canvas, 960, 292, sub, 36)
    credit(canvas, spells, illustrated)
    return canvas


@functools.lru_cache(maxsize=1)
def logo():
    return make_art.ring_logo(400, 4)


def painter(scale):
    return Painter(scale, preview.tex, preview.placeholder_icon if PLACEHOLDERS else preview.game_icon)


@functools.lru_cache(maxsize=3)
def capture(name):
    if not PLACEHOLDERS:
        path = HERE / 'sim/out/gallery' / (name + '.png')
        if not path.exists():
            raise FileNotFoundError(f'Regenerate {path.name} with python3 tools/sim/capture-gallery.py')
        with Image.open(path) as image:
            return image.convert('RGBA')
    image = Image.new('RGBA', (3456, 1152))
    style = name if name in preview.STYLES else 'xbox'
    content = dict(CONTENT)
    if name in ('controls', 'playstation', 'nintendo'):
        content = {0: [None] * 4 + CONTENT[0][4:]}
    if name in ('release', 'hold2', 'hold3'):
        content[0] = list(content[0])
        content[0][5] = ('icon', {'release': 'Sprint', 'hold2': 'Backstab', 'hold3': 'Evasion'}[name])
    held = {'left': 1, 'both': 3, 'neutral': 0, 'hold2': 0, 'hold3': 0, 'release': 0}.get(name, 2)
    painter(4).bar(image, 1728, 576, held, style, content, page={'hold2': 2, 'hold3': 3}.get(name, 1))
    return image


def show(canvas, image, x, y, width):
    """Follow the silhouette of the actual controls rather than obscuring the scenery with a panel."""
    scaled = sized(image, width, width * image.height / image.width)
    halo = Image.new('L', canvas.size)
    halo.paste(scaled.getchannel('A'), (round(x - scaled.width / 2), round(y - scaled.height / 2)))
    mask = halo.filter(ImageFilter.GaussianBlur(9)).point(lambda v: int(.64 * v))
    canvas.paste(INK, (0, 5, canvas.width, canvas.height + 5), mask)
    paste(canvas, scaled, x, y)


def group(name, region):
    # Adjacent diamonds interlock: trim their tips from the corners of each crop.
    if region in ('X', 'Y'):
        image = capture(name).crop((1738, 202, 2198, 518))
        d = ImageDraw.Draw(image)
        d.rectangle((366, 240, 460, 316), fill=0)
        x, y = (78, 158) if region == 'X' else (230, 82)
        d.ellipse((x - 74, y - 74, x + 74, y + 74), outline=GOLD, width=6)
        d.ellipse((x + 24, y - 81, x + 82, y - 23), fill=INK, outline=GOLD, width=3)
        d.text((x + 53, y - 52), region, fill=GOLD, anchor='mm', font=font(36))
    elif region == 'right':
        image = capture(name).crop((2100, 288, 3244, 864))
        d = ImageDraw.Draw(image)
        d.rectangle((0, 0, 120, 184), fill=0)
        d.rectangle((0, 389, 120, 576), fill=0)
    else:
        image = capture(name).crop((1150, 154, 2306, 566))
        d = ImageDraw.Draw(image)
        d.rectangle((0, 300, 116, 412), fill=0)
        d.rectangle((1040, 300, 1156, 412), fill=0)
    # The simulator casts shadows beyond the set. Taper just those translucent pixels.
    alpha = np.asarray(image.getchannel('A'))
    y, x = np.ogrid[:image.height, :image.width]
    edge = np.minimum(np.minimum(x, image.width - 1 - x), np.minimum(y, image.height - 1 - y))
    image.putalpha(Image.fromarray(np.where(alpha < 96, alpha * np.minimum(1, edge / 40), alpha).astype('B')))
    return image


def hero(w=W, h=H):
    canvas = backdrop(0, w, h)
    title(canvas, w / 2, round(h * .157), 'FreeControl', round(h * .184))
    text(canvas, w / 2, round(h * .279), 'A controller hotbar for WoW Forever', round(h * .043))
    show(canvas, capture('right'), w / 2, h * .62, min(w * .965, h * 1.85))
    credit(canvas, size=round(h * .019))
    return canvas


def sets():
    canvas = slide(1, 'Four sets under your thumbs', 'Hold either trigger or both. The active set grows as you switch.')
    for i, (name, label) in enumerate([('neutral', 'No trigger'), ('left', 'Hold LT'), ('right', 'Hold RT'), ('both', 'Hold LT + RT')]):
        x, y = 522 + i % 2 * 876, 403 + i // 2 * 326
        text(canvas, x, y, label, 36, BRONZE, 'Bold')
        show(canvas, capture(name), x, y + 145, 860)
    return canvas


def drop():
    canvas = slide(2, 'Make every slot yours', 'Drag a spell, item or macro onto an empty action slot.')
    for i, (name, label) in enumerate([('Backstab', 'Spells'), ('Healing Potion', 'Items'), ('Macro', 'Macros')]):
        x = 560 + i * 400
        painter(2.9).button(canvas, x, 465, 1, preview.STYLES['xbox'][0], ('icon', name))
        text(canvas, x, 558, label, 34, BRONZE)
    show(canvas, capture('controls'), 960, 784, 1490)
    d = ImageDraw.Draw(canvas)
    for i in range(12):
        a = i / 12
        x, y = 477 - 428 * a * (1 - a) - 55 * a, 492 + 255 * a
        d.ellipse((x - 6, y - 6, x + 6, y + 6), fill=GOLD, outline=INK, width=2)
    painter(2.4).button(canvas, 350, 602, 1, preview.STYLES['xbox'][0], ('icon', 'Backstab'))
    d.polygon([(365, 610), (375, 672), (388, 657), (403, 681), (415, 674), (400, 650), (421, 646)],
              fill='white', outline=INK, width=4)
    return canvas


def interact():
    canvas = slide(3, 'One button for the world', 'Press X with no trigger held. Interact picks what is in reach.', spells=False)
    show(canvas, group('controls', 'X'), 960, 589, 550)
    for x, labels in [(448, [('Loot', 'a fallen enemy'), ('Talk', 'to a nearby NPC')]),
                      (1472, [('Open', 'a chest'), ('Attack', 'your target')])]:
        for i, (verb, detail) in enumerate(labels):
            text(canvas, x, 456 + i * 220, verb, 56, BRONZE, 'Bold')
            text(canvas, x, 520 + i * 220, detail, 35)
    text(canvas, 960, 945, 'Click a button on the bar to change its job.', 32)
    return canvas


def normal_mode():
    canvas = slide(4, 'Keep your interface', 'Leave Gamepad UI off. Keep your targeting, menus and addons.')
    show(canvas, capture('neutral'), 960, 705, 1520)
    text(canvas, 960, 958, 'Type /fc unlock to move the bar.', 34, BRONZE)
    return canvas


def combat():
    canvas = slide(5, 'In the heat of battle', 'Read cooldowns, range and resources without looking away.', illustrated=True)
    examples = [(1, 'Kidney Shot', ('cooldown', '14'), None, 'Cooldown'), (5, 'Sinister Strike', 'range', None, 'Out of range'),
                (2, 'Eviscerate', 'nomana', None, 'Low energy'), (6, 'Ambush', 'unusable', None, 'Unavailable'),
                (3, 'Thistle Tea', 'normal', '5', 'Item count'), (7, 'Throw', 'checked', None, 'In progress')]
    for i, (index, ability, state, count, label) in enumerate(examples):
        x = 280 + (i % 3) * 418
        y = 510 + (i // 3) * 308
        painter(4.6).button(canvas, x, y, index, preview.STYLES['xbox'][0], ('icon', ability), state=state, count=count)
        text(canvas, x, y + 135, label, 38, BRONZE, 'Bold')
    return canvas


def controllers():
    canvas = slide(6, 'Choose your labels', 'Match your controller automatically or pick a style in /fc.', spells=False)
    for i, (name, label) in enumerate([('controls', 'Xbox'), ('playstation', 'PlayStation'), ('nintendo', 'Nintendo')]):
        x = 374 + i * 586
        text(canvas, x, 473, label, 48, BRONZE, 'Bold')
        show(canvas, group(name, 'right'), x, 698, 545)
    return canvas


def controls():
    canvas = slide(7, 'Know your controls', 'No trigger: D-pad actions, Interact, Mouse, Cancel and Jump.', spells=False)
    show(canvas, capture('controls'), 960, 600, 1880)
    for x, y, label in ((446, 825, 'Hold LT'), (1474, 825, 'Hold RT'), (960, 926, 'Hold LT + RT')):
        text(canvas, x, y, label, 38, BRONZE, 'Bold')
        text(canvas, x, y + 49, '8 action slots', 30)
    return canvas


def mouse_mode():
    canvas = slide(8, 'A mouse on your sticks', 'Press Y to show the pointer. Press it again to put it away.', spells=False)
    show(canvas, group('controls', 'Y'), 575, 591, 550)
    for i, (action, how) in enumerate([('Move', 'Steer with the right stick.'), ('Left click', 'Press the left stick. Hold to drag.'),
                                       ('Right click', 'Press the right stick to use or sell.')]):
        text(canvas, 962, 405 + i * 161, action, 44, BRONZE, 'Bold', 'lm')
        text(canvas, 962, 466 + i * 161, how, 35, INK, 'SemiBold', 'lm')
    text(canvas, 960, 948, 'Turn Mouse mode off to give Y its own spell on each page.', 35)
    return canvas


def pages():
    canvas = slide(9, 'Hold to switch pages', 'Choose any keybind in Options > Key Bindings > FreeControl.')
    # Crop the same no-trigger set in three states, including the spell in the Y position.
    for x, y, shot, label in [(498, 412, 'hold2', 'Hold for page 2'), (1422, 412, 'hold3', 'Hold for page 3'),
                              (960, 716, 'release', 'Release for page 1')]:
        text(canvas, x, y, label, 44, BRONZE, 'Bold')
        show(canvas, group(shot, 'top'), x, y + 146, 552)
    text(canvas, 960, 989, 'Example with Mouse mode off: three different spells on Y.', 30)
    return canvas


def demo(path):
    # Keep the scenery still across the four frames and save palette space for the icons.
    background = backdrop(0, 1200, 452).filter(ImageFilter.GaussianBlur(1.5))
    frames = []
    for held in (0, 1, 3, 2):
        canvas = background.copy()
        text(canvas, 450, 46, 'Held:', 25, INK, 'SemiBold', 'rm')
        for side, name in ((1, 'LT'), (2, 'RT')):
            paste(canvas, sized(preview.tex('Badge-' + name), 116, 58), 530 + (side - 1) * 132, 46,
                  1 if held in (side, 3) else .32)
        painter(1.45).bar(canvas, 600, 246, held, 'xbox', CONTENT, STATES, COUNTS)
        text(canvas, 600, 436, 'Illustration. ' + ('Placeholder icons.' if PLACEHOLDERS else 'Spell icons \u00a9 Blizzard Entertainment.'), 15)
        frames.append(canvas.convert('RGB'))
    strip = Image.new('RGB', (1200, 452 * len(frames)))
    for i, frame in enumerate(frames):
        strip.paste(frame, (0, i * 452))
    palette = strip.quantize(256, method=Image.Quantize.MEDIANCUT, kmeans=4)
    reduced = [frame.quantize(palette=palette, dither=Image.Dither.FLOYDSTEINBERG) for frame in frames]
    reduced[0].save(path, save_all=True, append_images=reduced[1:], duration=1150, loop=0, optimize=False)


def web_copy(path):
    with Image.open(path) as image:
        image.convert('RGB').resize((1280, 720), Image.LANCZOS).save(WEB / (path.stem + '.jpg'), quality=90, subsampling=0, optimize=True)


def main(args):
    global PLACEHOLDERS
    PLACEHOLDERS = '--placeholders' in args
    pictures = {'hero': hero, 'sets': sets, 'drop': drop, 'interact': interact, 'normal-mode': normal_mode,
                'combat': combat, 'controllers': controllers, 'controls': controls, 'mouse': mouse_mode, 'pages': pages}
    outputs = [*pictures, 'banner', 'social', 'logo', 'demo', 'description']
    for folder in (GALLERY, WEB, DOCS):
        folder.mkdir(parents=True, exist_ok=True)
    for name in [n for n in args if n != '--placeholders'] or outputs:
        if name in pictures:
            number = outputs.index(name) + 1
            path = GALLERY / ('09-mouse-mode.png' if name == 'mouse' else f'{number:02d}-{name}.png')
            pictures[name]().convert('RGB').save(path, optimize=True)
            web_copy(path)
        elif name in ('banner', 'social'):
            path = DOCS / (name + '.png')
            image = hero(*((1600, 600) if name == 'banner' else (1280, 640))).convert('RGB')
            if name == 'social':
                # Drop fine film grain to fit GitHub's 1 MB social preview at 1280 x 640.
                image = image.point(lambda c: round(round(c * 63 / 255) * 255 / 63))
            image.save(path, optimize=True)
        elif name == 'logo':
            path = OUT / 'logo.png'
            logo().save(path)
        elif name == 'demo':
            path = DOCS / 'demo.gif'
            demo(path)
        elif name == 'description':
            import markdown
            path = OUT / 'description.html'
            source = (OUT / 'description.md').read_text(encoding='utf-8')
            path.write_text(markdown.markdown(source, extensions=['sane_lists']) + '\n', encoding='utf-8')
        elif name == 'web':
            for path in sorted(GALLERY.glob('*.png')):
                web_copy(path)
            continue
        else:
            raise SystemExit(f'Unknown picture {name!r}. Choose from: {", ".join(outputs)}, web')
        print(f'{path.relative_to(ROOT)}: {path.stat().st_size // 1024} KB', flush=True)


if __name__ == '__main__':
    main(sys.argv[1:])
