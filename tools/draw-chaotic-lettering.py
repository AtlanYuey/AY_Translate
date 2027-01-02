"""Draw comic pages with deliberately chaotic lettering, and what they say.

Sizes, typefaces and directions change all the time, lines wobble and jump in
size, and texts lie over each other. Everything here is invented and drawn by
this script, so the pages can be read by any service and shown to anyone.

    python3 draw-chaotic-lettering.py OUT_FOLDER [PAGES]

Writes page_NN.jpg and truth.json. Needs Pillow and numpy. The typefaces
(SIL Open Font License) are fetched from Google Fonts into OUT_FOLDER/fonts.
"""
import json, math, multiprocessing, pathlib, random, sys, urllib.request
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

out = pathlib.Path(sys.argv[1]); count = int(sys.argv[2]) if len(sys.argv) > 2 else 16
W, H, K = 1206, 1750, 2
FONTS = """yomogi/Yomogi-Regular dotgothic16/DotGothic16-Regular yuseimagic/YuseiMagic-Regular hachimarupop/HachiMaruPop-Regular
delagothicone/DelaGothicOne-Regular reggaeone/ReggaeOne-Regular rampartone/RampartOne-Regular rocknrollone/RocknRollOne-Regular
pottaone/PottaOne-Regular yujiboku/YujiBoku-Regular kleeone/KleeOne-SemiBold zenkurenaido/ZenKurenaido-Regular
kaiseidecol/KaiseiDecol-Bold shipporimincho/ShipporiMincho-Bold mochiypopone/MochiyPopOne-Regular stick/Stick-Regular""".split()
EFFECTS = "ドドド ゴゴゴ バァン ザワザワ ドキドキ キラッ ガシャン ズキッ ビクッ ゴロゴロ ふわふわ パリン ダダダッ じーっ ガタン ぽかん ヒュウ ズドン".split()
SPEECH = """ちょっと待って！|どこへ行くの？|今日は雨が降りそう|早くしないと遅れるよ|まさかここまでとは|大丈夫、きっと見つかる|お腹がすいたなあ|財布を忘れてきた|
それは私の傘です|明日の朝また来ます|電車が止まってるって|そんなの聞いてない！|ありがとう♥|鍵はどこに置いたの|急に寒くなったね|この道で合ってる？|猫が逃げたぞ！|もう一回だけ♥|
写真を撮ってもいい？|冗談じゃない！|静かにしてください|みんな揃ったかな|これ美味しいね♥|先に帰ってるから|信じられない|星がきれいだ""".replace("\n", "").split("|")
MUTTER = "なんでもない|えっと…|うそでしょ|はいはい|知らないけど|ねむい|またか|やれやれ|ひみつ|たぶんね|あとで|よし".split("|")
COLORS = [(20, 20, 24), (20, 20, 24), (250, 250, 250), (150, 20, 45), (205, 50, 120), (35, 70, 170), (230, 120, 20), (90, 40, 130), (20, 110, 80)]
TURNED = set("ー…〜～（）「」—")
HEART = (238, 70, 110)


def typeface(name):
    path = out / "fonts" / (name.split("/")[1] + ".ttf")
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        urllib.request.urlretrieve(f"https://raw.githubusercontent.com/google/fonts/main/ofl/{name}.ttf", path)
    return str(path)


def scenery(r):
    """A page of invented artwork: panels with lines, dots, shapes and shades."""
    page = Image.new("RGB", (W, H), (255, 255, 255)); gray = r.random() < 0.4
    def tint(c): return tuple(int(v) for v in ((sum(c) // 3,) * 3 if gray else c))
    top = 0
    while top < H - 200:
        height = min(H - top, r.randint(380, 700)); height = H - top if H - top - height < 260 else height
        cut = r.choice([W, r.randint(400, 800)]); left = 0
        for right in sorted({cut, W}):
            w, h = right - left, height; kind = r.choice(["shade", "burst", "tone", "city", "white", "planks", "shapes"])
            a, b = tint([r.randint(60, 250) for _ in range(3)]), tint([r.randint(60, 250) for _ in range(3)])
            ramp = np.linspace(0, 1, h)[:, None, None]; base = np.array(a) * (1 - ramp) + np.array(b) * ramp
            panel = Image.fromarray(np.broadcast_to(base, (h, w, 3)).astype(np.uint8).copy()); d = ImageDraw.Draw(panel)
            if kind == "white": d.rectangle([0, 0, w, h], fill=(255, 255, 255))
            if kind == "burst":
                d.rectangle([0, 0, w, h], fill=(252, 252, 252)); cx, cy = r.uniform(.3, .7) * w, r.uniform(.3, .7) * h
                for _ in range(260):
                    t = r.uniform(0, 6.283); n = r.uniform(.25, .6) * min(w, h); q = r.uniform(.002, .02); far = w + h
                    d.polygon([(cx + n * math.cos(t), cy + n * math.sin(t)), (cx + far * math.cos(t - q), cy + far * math.sin(t - q)), (cx + far * math.cos(t + q), cy + far * math.sin(t + q))], fill=(25, 25, 30))
            if kind == "tone":
                step = r.randint(7, 15)
                for y in range(0, h, step):
                    for x in range((y // step % 2) * step // 2, w, step):
                        s = step * (.12 + .3 * y / h); d.ellipse([x - s, y - s, x + s, y + s], fill=tint((70, 70, 90)))
            if kind == "city":
                for _ in range(12):
                    x, bw, bh, c = r.randint(-40, w), r.randint(60, 170), r.randint(120, max(130, h - 40)), r.randint(90, 215)
                    d.rectangle([x, h - bh, x + bw, h], fill=tint((c, c, min(255, c + 20))), outline=(50, 50, 60), width=3)
                    for yy in range(h - bh + 14, h, 32):
                        for xx in range(x + 10, x + bw - 14, 26): d.rectangle([xx, yy, xx + 12, yy + 17], fill=tint((70, 90, 130)))
            if kind == "planks":
                for y in range(0, h, r.randint(40, 90)): d.line([(0, y), (w, y + r.randint(-5, 5))], fill=(60, 50, 50), width=4)
                for _ in range(150): x, y = r.randint(0, w), r.randint(0, h); d.line([(x, y), (x + r.randint(20, 160), y)], fill=tint([max(0, v - 30) for v in a]), width=r.randint(1, 3))
            if kind == "shapes":
                for _ in range(40):
                    x, y, s = r.randint(0, w), r.randint(0, h), r.randint(20, 150); c = tint([r.randint(60, 250) for _ in range(3)])
                    d.ellipse([x, y, x + s, y + s * r.uniform(.5, 1.5)], fill=c, outline=(30, 30, 36), width=r.randint(1, 5))
            page.paste(panel, (left, top)); ImageDraw.Draw(page).rectangle([left, top, right, top + height], outline=(10, 10, 12), width=8); left = right
        top += height
    return page.filter(ImageFilter.GaussianBlur(0.7))


def letter(character, font, turn, squeeze, stroke, color, edge):
    """One glyph on its own small sheet, turned and squeezed; the outline apart."""
    size = font.size; side = int(size * 1.9 + 4 * stroke); sheets = []
    for outlined in (True, False):
        sheet = Image.new("L", (side, side), 0); d = ImageDraw.Draw(sheet)
        if character == "♥":  # Few of these typefaces have one.
            t = [v * math.pi / 30 for v in range(60)]; grow = size / 36 + (stroke / 14 if outlined else 0)
            d.polygon([(side / 2 + grow * 16 * math.sin(v) ** 3, side / 2 - grow * (13 * math.cos(v) - 5 * math.cos(2 * v) - 2 * math.cos(3 * v) - math.cos(4 * v))) for v in t], fill=255)
        else: d.text((side / 2, side / 2), character, font=font, anchor="mm", fill=255, stroke_width=int(stroke) if outlined else 0)
        sheet = sheet.transform((side, side), Image.AFFINE, (1, squeeze, -squeeze * side / 2, squeeze * .5, 1, -squeeze * side / 4), Image.BICUBIC)
        sheets.append(sheet.rotate(turn, Image.BICUBIC))
    return sheets, (edge, color)


def lettering(r, text, size, style):
    """Draw one text; returns its picture and the box of its letters."""
    vertical, chaos = style["vertical"], style["chaos"]
    size *= K; pen = 0; glyphs = []; column = 0
    limit = style["columns"]; rows = math.ceil(len(text) / limit)
    faces = [ImageFont.truetype(style["fonts"][0], 10)]
    for n, character in enumerate(text):
        if n and n % rows == 0: column += 1; pen = 0
        scale = r.choice([.55, .7, .85, 1, 1, 1.25, 1.6]) if style["jump"] else r.uniform(1 - .12 * chaos, 1 + .12 * chaos)
        face = r.choice(style["fonts"]) if style["mixed"] else style["fonts"][0]; s = max(9 * K, size * scale)
        small = character in "っゃゅょぁぃぅぇぉッャュョァィゥェォ、。"
        shift = (r.gauss(0, .07) * chaos * size, r.gauss(0, .07) * chaos * size)
        along, across = pen + s * .5, -column * size * 1.45 if vertical else column * size * 1.5
        x, y = (across + (s * .1 if small else 0), along) if vertical else (along, across)
        glyphs.append((character, ImageFont.truetype(face, max(8, int(s))), x + shift[0], y + shift[1], r.gauss(0, 6) * chaos - (90 if vertical and character in TURNED else 0), r.gauss(0, .1) * chaos))
        pen += s * (1.0 if not small else .85) * r.uniform(.96, 1.06 + .14 * chaos)
    reach = max(max(abs(g[2]), abs(g[3])) + g[1].size * 1.6 for g in glyphs) + 20; side = int(reach * 2) + 2
    masks = [np.zeros((side, side), np.uint8) for _ in range(3)]
    for character, font, x, y, turn, squeeze in glyphs:
        (wide, slim), _ = letter(character, font, turn, squeeze, style["stroke"] * K * max(.6, font.size / size), None, None)
        px, py = int(side / 2 + x - wide.width / 2), int(side / 2 + y - wide.height / 2)
        for sheet, n in ((wide, 0), (slim, 2 if character == "♥" else 1)):
            a = np.asarray(sheet); x0, y0 = max(0, px), max(0, py); x1, y1 = min(side, px + a.shape[1]), min(side, py + a.shape[0])
            part = masks[n][y0:y1, x0:x1]; np.maximum(part, a[y0 - py:y1 - py, x0 - px:x1 - px], out=part)
    sheets = [Image.fromarray(m).rotate(style["turn"], Image.BICUBIC) for m in masks]
    if style["rough"]:
        # A hand does not draw smooth edges: move every pixel a little.
        yy, xx = np.mgrid[0:side, 0:side]; f = 2 * math.pi / (size * r.uniform(.5, .9)); amount = size * .03; p = r.uniform(0, 6)
        xs = np.clip(xx + amount * np.sin(yy * f + p) + amount * .5 * np.sin(yy * f * 2.7), 0, side - 1).astype(int); ys = np.clip(yy + amount * np.sin(xx * f * 1.3 + p), 0, side - 1).astype(int)
        sheets = [Image.fromarray(np.asarray(s)[ys, xs]) for s in sheets]
    sheets = [s.resize((side // K, side // K), Image.LANCZOS) for s in sheets]
    ink = np.maximum(np.asarray(sheets[1]), np.asarray(sheets[2])) > 90; rows_, cols = np.flatnonzero(ink.any(1)), np.flatnonzero(ink.any(0))
    return sheets, [int(cols[0]), int(rows_[0]), int(cols[-1]) + 1, int(rows_[-1]) + 1]


def draw(number):
    r = random.Random(1000 + number); page = scenery(r); texts = []; taken = []
    fonts = [typeface(f) for f in FONTS]
    for n in range(r.randint(13, 18)):
        kind = r.choices(["effect", "speech", "mutter"], [3, 6, 3])[0]
        text = r.choice({"effect": EFFECTS, "speech": SPEECH, "mutter": MUTTER}[kind])
        size = {"effect": r.choice([60, 90, 130, 180]), "speech": r.choice([24, 30, 38, 48, 66]), "mutter": r.choice([13, 16, 20, 24])}[kind]
        chaos = r.choice([0, .5, 1, 1.6]); vertical = r.random() < .72
        style = dict(vertical=vertical, chaos=chaos, jump=kind != "mutter" and r.random() < .35, mixed=r.random() < .25, rough=r.random() < .4,
                     fonts=r.sample(fonts, 4), columns=1 if len(text) < 6 else r.choice([1, 2, 2, 3]), turn=r.choice([0, 0, 0, r.uniform(-16, 16)]), stroke=0)
        color = r.choice(COLORS); bubble = kind != "effect" and r.random() < .5
        edge = (255, 255, 255) if sum(color) < 560 else (20, 20, 26)
        if not bubble: style["stroke"] = size * r.choice([.07, .1, .14])
        sheets, box = lettering(r, text, size, style)
        w, h = box[2] - box[0], box[3] - box[1]
        if w > W - 40 or h > H - 40: continue
        stacked = bool(taken) and not bubble and r.random() < .4; place = None
        for _ in range(60):
            if stacked:
                other = r.choice(taken); x, y = other[0] + r.uniform(-.6, .9) * (other[2] - other[0]), other[1] + r.uniform(.1, .8) * (other[3] - other[1])
            else: x, y = r.uniform(20, W - w - 20), r.uniform(20, H - h - 20)
            x, y = int(min(max(x, 12), W - w - 12)), int(min(max(y, 12), H - h - 12)); spot = [x, y, x + w, y + h]; gx, gy = (size * .8 + 20 + w * .2, size * .8 + 20 + h * .12) if bubble else (size * .5,) * 2
            over = [max(0, min(spot[2] + gx, t[2]) - max(spot[0] - gx, t[0])) * max(0, min(spot[3] + gy, t[3]) - max(spot[1] - gy, t[1])) for t in taken]
            # Stacked texts touch but leave most of each other visible.
            if (not any(over)) if not stacked else (0 < sum(over) < .35 * w * h): place = spot; break
        if not place: continue
        if bubble:
            m = Image.new("L", (W, H), 0); g = size * .8 + 14; area = [place[0] - g, place[1] - g, place[2] + g, place[3] + g]; d = ImageDraw.Draw(m)
            (d.ellipse([area[0] - w * .2, area[1] - h * .12, area[2] + w * .2, area[3] + h * .12], fill=255) if r.random() < .6 else d.rounded_rectangle(area, 40, fill=255))
            rim = m.filter(ImageFilter.MaxFilter(7)); page.paste((15, 15, 18), (0, 0), rim)
            page = Image.composite(Image.blend(page, Image.new("RGB", (W, H), (255, 255, 255)), r.choice([1, 1, .8])), page, m) if r.random() < .8 else Image.composite(Image.new("RGB", (W, H), (255, 255, 255)), page, m)
            if sum(color) > 560: color = (20, 20, 24)
        at = (place[0] - box[0], place[1] - box[1])
        if style["stroke"]: page.paste(edge, at, sheets[0])
        page.paste(color, at, sheets[1]); page.paste(HEART, at, sheets[2])
        for t in texts:
            if max(0, min(place[2], t["box"][2]) - max(place[0], t["box"][0])) * max(0, min(place[3], t["box"][3]) - max(place[1], t["box"][1])): t["stacked"] = stacked = True
        taken.append(place)
        texts.append(dict(text=text, box=place, kind=kind, size=size, bubble=bubble, stacked=stacked, vertical=vertical, lines=math.ceil(len(text) / math.ceil(len(text) / style["columns"])), chaos=chaos, turned=abs(style["turn"]) > 4,
                          jump=style["jump"], mixed=style["mixed"], rough=style["rough"], fill=color, edge=None if bubble else edge))
    return page, texts


def save(number):
    page, texts = draw(number)
    page.save(out / f"page_{number:02d}.jpg", quality=88)
    return f"page_{number:02d}", texts


if __name__ == "__main__":
    for font in FONTS: typeface(font)
    with multiprocessing.Pool() as pool: truth = dict(pool.map(save, range(count), chunksize=1))
    (out / "truth.json").write_text(json.dumps(truth, ensure_ascii=False))
    print(sum(map(len, truth.values())), "texts on", count, "pages")
