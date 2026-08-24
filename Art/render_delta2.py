import math

# 192x64 grid, 737-style accuracy pass. Livery isolated as data so airlines swap cleanly.
GW, GH = 192, 64
BG = (0x0c, 0x15, 0x20)
OUTLINE = (0x0a, 0x12, 0x1c)

# ---------- LIVERY (swap this block per airline) ----------
DRED   = (0xe0, 0x1a, 0x33)
DRED_D = (0x9b, 0x1b, 0x30)
NAVY   = (0x13, 0x22, 0x4e)
NAVY_L = (0x24, 0x3c, 0x78)
LIVERY = {
    'fin_main': NAVY_L, 'fin_dark': NAVY,
    'belly_hi': NAVY_L, 'belly_lo': NAVY,
    'pinstripe': DRED,
    'titles': 'DELTA', 'title_color': NAVY,
}
# ----------------------------------------------------------

px = [[None for _ in range(GW)] for _ in range(GH)]

def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))

def put(x, y, c):
    if 0 <= x < GW and 0 <= y < GH:
        px[int(x)][0] if False else None
        px[int(y)][int(x)] = c

TAIL_X0, NOSE_TIP = 24, 183
TOP, BOT = 27.0, 46.0

def fuselage_edges(x):
    if x > NOSE_TIP or x < TAIL_X0:
        return None
    top, bot = TOP, BOT
    if x >= NOSE_TIP - 21:
        t = (x - (NOSE_TIP - 21)) / 21.0
        top = TOP + 11.0 * (1 - math.sqrt(max(0.0, 1 - t * t)))
        bot = BOT - 9.5 * t * t
        if bot <= top:
            return None
    elif x < TAIL_X0 + 33:
        t = (TAIL_X0 + 33 - x) / 33.0
        bot = BOT - 13.5 * t * t
        top = TOP + 2.2 * t * t
        if bot <= top:
            return None
    return top, bot

WHITE_HI = (0xff, 0xff, 0xff)
WHITE = (0xea, 0xef, 0xf3)
GREY = (0xc6, 0xd0, 0xd7)
BELLY_G = (0x93, 0xa2, 0xac)

def fuselage_color(v):
    if v < 0.22:
        return lerp(WHITE, WHITE_HI, v / 0.22)
    if v < 0.30:
        return lerp(WHITE_HI, WHITE, (v - 0.22) / 0.08)
    if v < 0.68:
        return lerp(WHITE, GREY, (v - 0.30) / 0.38)
    return lerp(GREY, BELLY_G, (v - 0.68) / 0.32)

# ---- horizontal stabilizer FIRST (fuselage tail cone paints over its root) ----
# root buried deep in the tail cone so the protruding blade stays visibly attached
for i, y in enumerate(range(31, 40)):
    t = i / 8.0
    x0 = int(round(42 - 26 * t))
    x1 = int(round(54 - 30 * t))
    if x1 <= x0:
        continue
    for x in range(x0, x1 + 1):
        put(x, y, lerp(WHITE, GREY, t))

# ---- fuselage ----
for x in range(TAIL_X0, NOSE_TIP + 1):
    e = fuselage_edges(x)
    if not e:
        continue
    top, bot = e
    for y in range(int(math.floor(top)), int(math.ceil(bot)) + 1):
        v = (y - top) / max(1.0, bot - top)
        if 0 <= v <= 1:
            put(x, y, fuselage_color(v))

# ---- tail fin: narrower, swept, tip overhanging aft; then dorsal fillet ----
FIN_TIP_Y, FIN_BASE_Y = 4, int(TOP)
for y in range(FIN_TIP_Y, FIN_BASE_Y + 1):
    t = (FIN_BASE_Y - y) / (FIN_BASE_Y - FIN_TIP_Y)   # 0 base -> 1 tip
    lead = 56 - 20 * t
    trail = 30 - 4 * t
    x0, x1 = int(round(trail)), int(round(lead))
    for x in range(x0, x1 + 1):
        u = (x - x0) / max(1, x1 - x0)
        c = lerp(LIVERY['fin_dark'], LIVERY['fin_main'], u)
        if x >= x1 - 1:
            c = lerp(LIVERY['fin_main'], (0x9c, 0xb4, 0xe0), 0.3)
        put(x, y, c)

# ---- Delta widget on the fin: centered on the fin's own midline each row,
# clipped 1px inside the fin edges so it can never bleed off ----
WY, WH = 10, 10
for j in range(WH):
    y = WY + j
    t = (FIN_BASE_Y - y) / (FIN_BASE_Y - FIN_TIP_Y)
    lead = 56 - 20 * t
    trail = 30 - 4 * t
    cx = int(round((lead + trail) / 2))
    half = int(round(j * 0.75))
    x_lo = max(int(round(trail)) + 1, cx - half)
    x_hi = min(int(round(lead)) - 1, cx + half)
    for x in range(x_lo, x_hi + 1):
        put(x, y, DRED if x < cx else DRED_D)

# ---- engine: forward of the wing, flat-bottomed 737 nacelle + pylon ----
EX0, EX1, EY0, EY1 = 108, 134, 48, 60
EMID = (EY0 + EY1) / 2
for y in range(EY0, EY1 + 1):
    top_round = 3 if y == EY0 else (1 if y == EY0 + 1 else 0)
    bot_round = 1 if y == EY1 else 0          # flat bottom: barely rounded
    dx = max(top_round, bot_round)
    for x in range(EX0 + dx, EX1 - dx + 1):
        dy = abs(y - EMID) / ((EY1 - EY0) / 2)
        base = lerp((0xc8, 0xd0, 0xd8), (0x55, 0x60, 0x6a), dy ** 1.5)
        if x >= EX1 - 3:
            base = lerp(base, (0x14, 0x1c, 0x26), 0.75)
        put(x, y, base)
put(EX1 - 2, int(EMID), (0xd0, 0xd8, 0xe0))

# ---- belly band + pinstripe (livery) ----
for x in range(TAIL_X0, NOSE_TIP - 8):
    e = fuselage_edges(x)
    if not e:
        continue
    top, bot = e
    y_navy = int(round(bot - (bot - top) * 0.22))
    put(x, y_navy - 1, LIVERY['pinstripe'])
    for y in range(y_navy, int(math.ceil(bot)) + 1):
        v = (y - y_navy) / max(1.0, bot - y_navy)
        put(x, y, lerp(LIVERY['belly_hi'], LIVERY['belly_lo'], v))

# pylon AFTER the belly band so it stays visible: slim aft-raked strut
# from the nacelle's top rear up through the gap into the wing-root fairing
for y in range(45, EY0 + 1):
    for x in range(112, 124):
        put(x, y, lerp(GREY, (0xa8, 0xb4, 0xbc), 0.4))

# ---- main wing AFTER belly band: root emerges from the fuselage side,
# visibly overlapping the navy belly instead of starting at the keel line ----
wy0, wy1 = 40, 58
for y in range(wy0, wy1 + 1):
    t = (y - wy0) / (wy1 - wy0)
    x0 = int(round(92 - 36 * t))
    x1 = int(round(118 - 46 * t))
    if x1 <= x0:
        continue
    for x in range(x0, x1 + 1):
        put(x, y, lerp((0xdd, 0xe4, 0xe9), (0xaa, 0xb6, 0xbf), t))

# ---- cabin windows (skipping the title block span) ----
WINDK = (0x14, 0x24, 0x38)
WINGL = (0x6a, 0xa4, 0xd4)
for x in [x for x in range(58, 152, 5) if not (114 <= x <= 140)]:
    put(x, 33, lerp(WINDK, WINGL, 0.55))
    put(x, 34, WINDK)

# ---- titles ----
FONT = {
 'D': ['##.','#.#','#.#','#.#','##.'],
 'E': ['###','#..','##.','#..','###'],
 'L': ['#..','#..','#..','#..','###'],
 'T': ['###','.#.','.#.','.#.','.#.'],
 'A': ['.#.','#.#','###','#.#','#.#'],
}
tx = 118
for ch in LIVERY['titles']:
    for gy, rowtxt in enumerate(FONT[ch]):
        for gx, cell in enumerate(rowtxt):
            if cell == '#':
                put(tx + gx, 28 + gy, LIVERY['title_color'])
    tx += 4

# ---- cockpit: proper two-pane windshield mask following the nose curve ----
GLASS_D = (0x1c, 0x30, 0x4a)
# small single-pane windshield: short band riding the nose curve, front edge
# nudged one row down so it still reads as wrapping toward the nose
for xx in range(170, 178):
    e = fuselage_edges(xx)
    if not e:
        continue
    top = e[0]
    gy = int(round(top)) + 2
    t = (xx - 170) / 7.0
    put(xx, gy, lerp((0x2e, 0x54, 0x7c), WINGL, t))
    if xx >= 172:
        put(xx, gy + 1, GLASS_D)

# ---- auto outline ----
mask = [[px[y][x] is not None for x in range(GW)] for y in range(GH)]
for y in range(GH):
    for x in range(GW):
        if mask[y][x]:
            continue
        hit = any(
            0 <= y + dy < GH and 0 <= x + dx < GW and mask[y + dy][x + dx]
            for dy in (-1, 0, 1) for dx in (-1, 0, 1)
        )
        if hit:
            px[y][x] = OUTLINE

SCALE = 4
W, H = GW * SCALE, GH * SCALE
out = bytearray()
for y in range(GH):
    row = bytearray()
    for x in range(GW):
        c = px[y][x] if px[y][x] else BG
        row += bytes(c) * SCALE
    out += bytes(row) * SCALE

path = 'delta737.ppm'
with open(path, 'wb') as f:
    f.write(f'P6\n{W} {H}\n255\n'.encode())
    f.write(out)
print('wrote', path, W, H)
