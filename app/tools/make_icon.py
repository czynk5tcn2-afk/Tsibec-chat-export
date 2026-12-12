"""Draws Resources/AppIcon.icns: an ivory squircle with three chat bubbles
(terracotta = Claude, emerald = ChatGPT, azure = Antigravity) dropping into a tray.
Developer tool only (needs Pillow): python3 tools/make_icon.py  (run from the app folder)."""
import pathlib
from PIL import Image, ImageDraw, ImageFilter

S = 1024 * 4  # draw large, then scale down for smooth edges


def px(v):
    return int(round(v * S / 1024))


def bubble(d, cx, cy, w, h, color, tail_left):
    x0, y0, x1, y1 = cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2
    d.rounded_rectangle([px(x0), px(y0), px(x1), px(y1)], radius=px(h * 0.42), fill=color)
    if tail_left:
        tail = [(x0 + w * 0.18, y1 - 6), (x0 + w * 0.08, y1 + h * 0.32), (x0 + w * 0.40, y1 - 6)]
    else:
        tail = [(x1 - w * 0.40, y1 - 6), (x1 - w * 0.08, y1 + h * 0.32), (x1 - w * 0.18, y1 - 6)]
    d.polygon([(px(x), px(y)) for x, y in tail], fill=color)
    # two text lines
    for i, frac in enumerate((0.62, 0.40)):
        ly = cy - h * 0.13 + i * h * 0.26
        d.rounded_rectangle([px(x0 + w * 0.18), px(ly - h * 0.055), px(x0 + w * (0.18 + frac)), px(ly + h * 0.055)],
                            radius=px(h * 0.055), fill=(255, 255, 255, 235))


def draw():
    img = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    inset = 100
    box = (inset, inset, 1024 - inset, 1024 - inset)
    r = (1024 - 2 * inset) * 0.225
    shadow = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle([px(box[0]), px(box[1] + 10), px(box[2]), px(box[3] + 10)],
                                             radius=px(r), fill=(0, 0, 0, 80))
    img = Image.alpha_composite(img, shadow.filter(ImageFilter.GaussianBlur(px(18))))
    mask = Image.new('L', (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle([px(c) for c in box], radius=px(r), fill=255)
    grad = Image.new('RGBA', (S, S))
    gd = ImageDraw.Draw(grad)
    top, bot = (253, 251, 246), (239, 232, 220)
    for y in range(S):
        t = y / S
        gd.line([(0, y), (S, y)], fill=tuple(int(a + (b - a) * t) for a, b in zip(top, bot)) + (255,))
    img.paste(grad, (0, 0), mask)

    d = ImageDraw.Draw(img)
    bubble(d, 390, 330, 250, 150, (198, 98, 66, 255), True)     # Claude
    bubble(d, 640, 400, 250, 150, (11, 110, 83, 255), False)    # ChatGPT
    bubble(d, 470, 560, 250, 150, (47, 98, 217, 255), True)     # Antigravity

    # tray: rounded U, open at the top
    ink = (61, 56, 51, 255)
    w = px(46)
    tl, tr, ttop, tbot = 280, 744, 640, 760
    d.line([(px(tl), px(ttop)), (px(tl), px(tbot - 30))], fill=ink, width=w)
    d.line([(px(tr), px(ttop)), (px(tr), px(tbot - 30))], fill=ink, width=w)
    d.line([(px(tl + 30), px(tbot)), (px(tr - 30), px(tbot))], fill=ink, width=w)
    for x, y in ((tl, ttop), (tr, ttop)):
        d.ellipse([px(x) - w // 2, px(y) - w // 2, px(x) + w // 2, px(y) + w // 2], fill=ink)
    d.arc([px(tl) - w // 2, px(tbot - 60) - w // 2, px(tl + 60) + w // 2, px(tbot) + w // 2], 90, 180, fill=ink, width=w)
    d.arc([px(tr - 60) - w // 2, px(tbot - 60) - w // 2, px(tr) + w // 2, px(tbot) + w // 2], 0, 90, fill=ink, width=w)
    return img.resize((1024, 1024), Image.LANCZOS)


if __name__ == '__main__':
    out = pathlib.Path('Resources/AppIcon.icns')
    icon = draw()
    icon.save(out, sizes=[(16, 16), (32, 32), (64, 64), (128, 128), (256, 256), (512, 512), (1024, 1024)])
    print('Wrote', out)
