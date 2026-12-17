"""raw/*.png(실사풍 원본, 초록 배경) → Resources/cat/<시트>_<번호>.png, Resources/AppIcon.icns
실행: uv run --with pillow,numpy,scipy art/build.py
걷기는 base.png 한 장의 네 다리를 관절로 움직여 만든다. 그래야 털 무늬가 프레임마다 떨리지 않는다."""
import math, pathlib, shutil, subprocess, tempfile
import numpy as np
from PIL import Image, ImageDraw, ImageFilter
from scipy import ndimage as ndi
from scipy.interpolate import LinearNDInterpolator

ROOT = pathlib.Path(__file__).resolve().parent.parent
RAW, OUT = ROOT / "art/raw", ROOT / "Resources/cat"
H = 320                      # 서 있는 키(px)
CELL = 608                   # = H * 1.9  (Sprites.cellRatio)
FOOT = round(CELL * 0.03)    # App.footMargin
WALK_N, BREATH_N = 60, 16    # Cat.walkFrames, Cat.breathFrames
BASE_H = 890                 # base.png 에서 서 있는 키
FUR = (118, 105, 96)         # 모든 장을 맞출 털색 중간값


# 꼬리 위치(원본 좌표). 사진에 꼬리가 없어 생성된 고리 무늬가 너무 진했다 → 몸통 무늬 세기로 낮춘다.
def moved(poly, dx, dy=0): return [(x + dx, y + dy) for x, y in poly]
_side = [[(0, 180), (180, 180), (230, 330), (330, 345), (430, 300), (425, 420), (395, 535), (0, 560)]]
_sit = [[(330, 815), (400, 822), (480, 842), (620, 862), (750, 868), (815, 893), (812, 970), (790, 1015), (330, 1015)]]
_groom = [(120, 395), (170, 412), (290, 428), (372, 455), (385, 505), (120, 505)]
TAILS = {
    "base": _side, "stand1": _side, **{n: _sit for n in ("front", "sit1", "sit2", "sit5", "sit6", "sit7", "sit8", "sit9", "sit10")},
    "sit3": [[(330, 815), (480, 848), (590, 848), (650, 790), (690, 725), (775, 725), (775, 870), (650, 985), (520, 1015), (330, 1015)]],
    "sleep": [[(100, 590), (200, 648), (420, 688), (750, 688), (830, 703), (905, 758), (960, 820), (960, 885), (90, 885)]],
    "held": [[(550, 640), (612, 650), (660, 780), (676, 1015), (550, 1015)]],
    "fall": [[(300, 20), (460, 20), (470, 355), (425, 430), (370, 440), (310, 380)]],
    "land": [[(0, 570), (230, 585), (335, 555), (385, 700), (250, 765), (0, 765)]],
    "rise": [[(0, 795), (250, 800), (400, 735), (485, 830), (400, 955), (0, 965)]],
    "turn1": [[(170, 140), (335, 140), (350, 290), (440, 310), (420, 485), (170, 450)]],
    "turn2": [[(655, 0), (815, 0), (800, 112), (770, 125), (670, 125)]],
    "run": [[(40, 60), (135, 60), (212, 165), (180, 240), (40, 205)], [(815, 35), (905, 35), (962, 120), (940, 212), (815, 165)],
            [(75, 565), (168, 565), (217, 690), (205, 782), (75, 765)], [(805, 625), (905, 625), (952, 700), (945, 782), (805, 745)]],
    "groom": [_groom, moved(_groom, 768), moved(_groom, 0, 511), moved(_groom, 768, 511)],
    "stretch": [[(45, 5), (132, 5), (182, 130), (150, 232), (45, 195)], [(805, 5), (920, 5), (925, 72), (887, 92), (922, 150), (890, 222), (805, 195)],
                [(45, 515), (195, 515), (195, 592), (142, 612), (172, 652), (105, 715), (45, 705)], [(805, 515), (952, 515), (952, 592), (902, 612), (932, 652), (865, 715), (805, 705)]],
}
TAIL_CONTRAST = 0.42
SIT_SHIFT = 0.17             # 앉을 때 앞발이 걷던 앞발 자리에 오도록 앞으로 옮기는 거리(키의 배수)


# ── 공통 ────────────────────────────────────────────────
def key(name):
    """초록 배경을 빼고 (색, 알파) 로. 털 가장자리에 밴 초록도 지운다."""
    a = np.asarray(Image.open(RAW / f"{name}.png").convert("RGB")).astype(float)
    bg = np.median(a[:12].reshape(-1, 3), axis=0)
    m = a[..., 1] - np.maximum(a[..., 0], a[..., 2])
    al = 1 - np.clip((m - 6) / (bg[1] - max(bg[0], bg[2]) - 40), 0, 1)
    c = np.clip((a - (1 - al[..., None]) * bg) / np.maximum(al[..., None], 0.08), 0, 255)
    c[..., 1] = np.minimum(c[..., 1], (c[..., 0] + c[..., 2]) / 2 + 4)
    al[al < 0.04] = 0
    # 반투명한 털 가장자리는 안쪽 털색을 이어받게 해 밝은 테를 없앤다. 멀리 뻗은 수염은 그대로 둔다.
    solid = ndi.binary_erosion(al > 0.97, iterations=3)
    dist, (iy, ix) = ndi.distance_transform_edt(~solid, return_indices=True)
    soft = np.dstack([ndi.gaussian_filter(c[..., i][iy, ix], 2) for i in range(3)])
    w = (np.clip((1 - al) * 2.2, 0, 1) * np.clip((16 - dist) / 6, 0, 1))[..., None]
    c = c * (1 - w) + soft * w
    # 장마다 조금씩 다른 털 색조를 맞춘다.
    c *= np.clip(np.array(FUR) / np.median(c[solid], axis=0), 0.85, 1.18)
    if name in TAILS: c = calm_tail(c, al, TAILS[name])
    return np.dstack([np.clip(c, 0, 255), al * 255])


def calm_tail(c, al, polys):
    """꼬리의 큰 명암(고리)만 줄이고 색조를 몸통에 맞춘다. 털 한 올 한 올의 결은 그대로 둔다."""
    for poly in polys:
        small = len(polys) > 1                                  # 2x2 시트는 고양이가 절반 크기
        m = Image.new("L", al.shape[::-1]); ImageDraw.Draw(m).polygon(poly, fill=255)
        hard = np.asarray(m) > 0; w = np.asarray(m.filter(ImageFilter.GaussianBlur(9 if small else 18))).astype(float)[..., None] / 255
        a = np.where(hard, al, 0); sig = 4 if small else 8
        low = np.dstack([ndi.gaussian_filter(c[..., i] * a, sig) / np.maximum(ndi.gaussian_filter(a, sig), 0.02) for i in range(3)])
        lum = low.mean(-1, keepdims=True); fur = np.array(FUR, float); mid = fur.mean()
        want = mid * 0.97 + TAIL_CONTRAST * (lum - np.average(lum[..., 0], weights=a))
        tint = 0.35 * low / np.maximum(lum, 1) + 0.65 * fur / mid
        gain = np.clip(want * tint / np.maximum(low, 8), 0.5, 2.4)
        c = c * (1 - w) + c * gain * w
    return c


def pre(x): y = x.copy(); y[..., :3] *= y[..., 3:] / 255; return y
def unpre(x): y = np.clip(x, 0, 255); y[..., :3] = np.clip(y[..., :3] * 255 / np.maximum(y[..., 3:], 1), 0, 255); return y


def scaled(rgba, s):
    p = pre(rgba); h, w = p.shape[:2]; size = (max(1, round(w * s)), max(1, round(h * s)))
    return unpre(np.dstack([np.asarray(Image.fromarray(p[..., i].astype(np.float32)).resize(size, Image.LANCZOS)) for i in range(4)]))


def over(top, bottom):
    """알파를 곱한 상태끼리 겹치기."""
    return top + bottom * (1 - top[..., 3:] / 255)


def warp(p, sx, sy):
    return np.dstack([ndi.map_coordinates(p[..., i], [sy, sx], order=1, cval=0) for i in range(4)])


def smooth(t): t = np.clip(t, 0, 1); return t * t * (3 - 2 * t)


def crop(rgba):
    solid = ndi.binary_opening(rgba[..., 3] > 120, iterations=2)
    ys, xs = np.where(rgba[..., 3] > 20); bottom = np.where(solid.any(1))[0].max()
    return rgba[ys.min():bottom + 1, xs.min():xs.max() + 1]


def cells(rgba):
    """2x2 시트를 네 마리로."""
    lab, n = ndi.label(rgba[..., 3] > 60); h, w = lab.shape; got = {}
    for i, v in enumerate(ndi.sum(np.ones_like(lab), lab, range(1, n + 1))):
        if v > 4000:
            cy, cx = ndi.center_of_mass(lab == i + 1); got.setdefault((int(cy * 2 / h), int(cx * 2 / w)), []).append(i + 1)
    assert len(got) == 4, got
    out = []
    for k in sorted(got):
        im = rgba.copy(); im[~ndi.binary_dilation(np.isin(lab, got[k]), iterations=14)] = 0; out.append(crop(im))
    return out


def place(im, ax=None, lift=0):
    """im 의 ax 열을 칸 가운데에, 맨 아래를 발 높이에 놓는다."""
    ax = im.shape[1] / 2 if ax is None else ax
    c = Image.new("RGBA", (CELL, CELL)); x, y = round(CELL / 2 - ax), CELL - FOOT - im.shape[0] - round(lift)
    layer = Image.fromarray(im.astype(np.uint8)); c.paste(layer, (x, y)); return c


def save(name, frames):
    for i, f in enumerate(frames): f.save(OUT / f"{name}_{i}.png", optimize=True)
    print(name, len(frames))


# ── 걷기 ────────────────────────────────────────────────
Q = 0.5                      # 원본의 절반 크기에서 계산
GROUND, REACH, STANCE = 938, 160, 0.62
# 딛는 순서는 실제 고양이처럼 같은 쪽 뒷발 → 앞발 → 반대쪽 뒷발 → 앞발(off 가 0.25 작을수록 0.25 주기 늦게 딛는다).
# 관절: 어깨/엉덩이, 팔꿈치/무릎, 손목/뒤꿈치, 발. bend 는 무릎이 향하는 쪽(+1 앞).
LEGS = {
    "far_hind":   dict(j=[(590, 600), (602, 765), (578, 862), (640, 912)], bend=1, off=0.5, lift=44,
                       poly=[(470, 600), (640, 600), (652, 768), (625, 800), (740, 860), (740, 1000), (500, 1000), (482, 770)], soft=6),
    "far_front":  dict(j=[(1215, 540), (1196, 735), (1190, 860), (1225, 910)], bend=-1, off=0.25, lift=60,
                       poly=[(1180, 480), (1400, 480), (1330, 1000), (1152, 1000), (1126, 792), (1160, 722)], soft=3),
    "near_hind":  dict(j=[(490, 480), (462, 720), (366, 840), (395, 925)], bend=1, off=0.0, lift=44,
                       poly=[(440, 420), (580, 420), (610, 620), (525, 752), (488, 792), (470, 1000), (290, 1000), (300, 575), (395, 560)], soft=22),
    "near_front": dict(j=[(1090, 500), (1058, 725), (1066, 862), (1090, 928)], bend=-1, off=0.75, lift=60,
                       poly=[(970, 420), (1190, 420), (1168, 705), (1124, 800), (1152, 1000), (990, 1000), (975, 730)], soft=16),
}
CUT = [(0, 560), (340, 560), (395, 575), (470, 700), (505, 752), (660, 772), (800, 800), (975, 766), (1005, 716), (1090, 698), (1160, 698), (1200, 702), (1290, 690), (1300, 1100), (1536, 1100)]


def ik(j0, l1, l2, target, bend):
    dx, dy = target[0] - j0[0], target[1] - j0[1]; d = math.hypot(dx, dy); k = max(1, d / ((l1 + l2) * 0.9995)); l1 *= k; l2 *= k
    a = math.acos(np.clip((l1 * l1 + d * d - l2 * l2) / (2 * l1 * d), -1, 1)); base = math.atan2(dy, dx)
    t = base - bend * a
    return (j0[0] + l1 * math.cos(t), j0[1] + l1 * math.sin(t))


def pose_leg(src, spec, phase):
    """관절 위치를 구하고, 다리 주변 격자점을 옮겨 그림을 휘게 한다."""
    j = [np.array(p, float) * Q for p in spec["j"]]; p = phase % 1
    if p < STANCE: dx, lift, toe = REACH * (1 - 2 * p / STANCE), 0, 0
    else:
        t = (p - STANCE) / (1 - STANCE)
        dx, lift, toe = -REACH * math.cos(math.pi * t), spec["lift"] * math.sin(math.pi * t) ** 1.3, 38 * math.sin(math.pi * min(1, t * 1.15)) * (1 - t)
    if p > STANCE - 0.12 and p < STANCE: toe = 14 * (p - STANCE + 0.12) / 0.12      # 발끝으로 밀기
    ankle = j[2] + np.array([dx, -lift - toe * 0.35]) * Q
    l1, l2 = np.hypot(*(j[1] - j[0])), np.hypot(*(j[2] - j[1])); knee = np.array(ik(j[0], l1, l2, ankle, spec["bend"]))

    def bone(a0, b0, a1, b1):
        u, v = b0 - a0, b1 - a1; s = np.hypot(*v) / np.hypot(*u); r = math.atan2(v[1], v[0]) - math.atan2(u[1], u[0])
        m = s * np.array([[math.cos(r), -math.sin(r)], [math.sin(r), math.cos(r)]]); return lambda q: (q - a0) @ m.T + a1
    r = math.radians(toe); rot = np.array([[math.cos(r), -math.sin(r)], [math.sin(r), math.cos(r)]])
    moves = [lambda q: q, bone(j[0], j[1], j[0], knee), bone(j[1], j[2], knee, ankle), lambda q: (q - j[2]) @ rot.T + ankle]

    x0, x1 = 100 if j[0][0] < 400 else 420, 460 if j[0][0] < 400 else 768
    gx, gy = np.meshgrid(np.arange(x0, x1, 5.0), np.arange(190, 512, 5.0)); pts = np.stack([gx.ravel(), gy.ravel()], 1); y = pts[:, 1]
    s1 = smooth((y - j[0][1] + 15) / 70); s2 = smooth((y - j[1][1] + 36) / 72); s3 = smooth((y - j[2][1] + 20) / 40)
    w = np.stack([1 - s1, s1 * (1 - s2), s1 * s2 * (1 - s3), s1 * s2 * s3], 1)
    dst = sum(w[:, i:i + 1] * f(pts) for i, f in enumerate(moves))
    yy, xx = np.mgrid[195:512, max(0, x0 - 90):min(768, x1 + 90)]
    f = LinearNDInterpolator(dst, pts, fill_value=-99)(np.stack([xx.ravel(), yy.ravel()], 1))
    bad = ndi.binary_dilation(f[:, 0].reshape(xx.shape) < -50, iterations=9)
    f = np.stack([ndi.gaussian_filter(f[:, k].reshape(xx.shape), 2.0, mode="nearest").ravel() for k in (0, 1)], 1)     # 접히는 곳의 잡티 제거
    out = np.zeros_like(src); out[195:512, max(0, x0 - 90):min(768, x1 + 90)] = warp(src, np.where(bad, -99, f[:, 0].reshape(xx.shape)), f[:, 1].reshape(xx.shape))
    return out


def walk():
    im = scaled(key("base"), Q); p = pre(im); hh, ww = p.shape[:2]; layers = {}
    # 배 아래에서는 다리가 서로 떨어져 있으므로 덩어리로 정확히 나눈다(옆 다리 털이 섞이지 않게).
    low = (p[..., 3] > 12) & (np.arange(hh)[:, None] > 800 * Q); lab, _ = ndi.label(low)
    own = {n: lab == np.bincount(lab[int(860 * Q):int(925 * Q), int((s["j"][3][0] - 40) * Q):int((s["j"][3][0] + 40) * Q)].ravel())[1:].argmax() + 1 for n, s in LEGS.items()}
    print("  다리 크기", {n: int(m.sum()) for n, m in own.items()})
    for n, s in LEGS.items():
        m = Image.new("L", (ww, hh)); ImageDraw.Draw(m).polygon([(x * Q, y * Q) for x, y in s["poly"]], fill=255)
        hard = np.asarray(m).astype(float) / 255; blur = np.asarray(m.filter(ImageFilter.GaussianBlur(s["soft"] * Q))).astype(float) / 255
        k = smooth((np.arange(hh)[:, None] / Q - 690) / 60)                       # 몸통 쪽은 부드럽게, 배 아래는 또렷하게
        a = np.where(low, own[n], blur * (1 - k) + np.minimum(blur, hard) * k); layers[n] = p * a[..., None]
    yy, xx = np.mgrid[:hh, :ww].astype(float)
    cut = np.interp(xx[0] / Q, *zip(*CUT)) * Q
    body = p * smooth((cut[None] - yy) / (26 * Q) + 0.5)[..., None]
    frames = []
    for i in range(WALK_N):
        ph = i / WALK_N; sway = math.radians(5 * math.sin(2 * math.pi * ph))
        px, py = 420 * Q, 440 * Q; w = smooth((400 * Q - xx) / (260 * Q)) * smooth((560 * Q - yy) / (30 * Q)); t = sway * w
        nod = 3 * Q * math.sin(4 * math.pi * ph) * smooth((xx - 1050 * Q) / (150 * Q)) * smooth((560 * Q - yy) / (200 * Q))
        b = warp(body, px + (xx - px) * np.cos(t) + (yy - py) * np.sin(t), py - (xx - px) * np.sin(t) + (yy - py) * np.cos(t) - nod)
        f = np.zeros_like(p)
        for n in ("far_hind", "far_front"): f = over(pose_leg(layers[n], LEGS[n], ph + LEGS[n]["off"]), f)
        f = over(b, f)
        for n in ("near_hind", "near_front"): f = over(pose_leg(layers[n], LEGS[n], ph + LEGS[n]["off"]), f)
        # 앞뒤로 번갈아 실리는 무게: 어깨와 엉덩이가 조금씩 오르내리고 발은 그대로.
        dy = 7 * Q * np.sin(4 * math.pi * (ph - 0.1 - 0.25 * (1 - smooth((xx / Q - 450) / 650)))) * smooth((800 * Q - yy) / (330 * Q))
        f = warp(f, xx, yy - dy)
        f = scaled(unpre(f)[:round((GROUND + 4) * Q)], H / BASE_H / Q)
        frames.append(place(f, 800 * H / BASE_H))
    save("walk", frames)


# ── 나머지 ──────────────────────────────────────────────
def sit():
    """한 장(front)에서 달라진 부분만 덧붙여 몸의 털이 떨리지 않게 한다."""
    base = key("front"); s = H / 1040; ys, xs = np.where(base[..., 3] > 120); top, bottom = 0, ys.max() + 1
    ax = (xs.min() + xs.max()) / 2 * s - SIT_SHIFT * H; frames = [base]
    for i in range(1, 11):
        e = key(f"sit{i}"); d = np.abs(pre(e) - pre(base)).max(-1)
        big = ndi.binary_opening(ndi.gaussian_filter(d, 3) > 16, iterations=3)
        lab, n = ndi.label(ndi.binary_dilation(big, iterations=14)); sizes = ndi.sum(big, lab, range(1, n + 1)) if n else []
        keep = np.isin(lab, [k + 1 for k, v in enumerate(sizes) if v > 700])
        m = ndi.gaussian_filter(keep.astype(float), 6)[..., None]
        print(f"  sit{i} 바뀐 면적 {keep.mean() * 100:.1f}%"); frames.append(unpre(pre(e) * m + pre(base) * (1 - m)))
    save("sit", [place(scaled(f[:bottom], s), ax) for f in frames])


def sleep():
    """등만 천천히 부풀었다 가라앉는다. 머리와 바닥은 그대로."""
    im = crop(key("sleep")); p = pre(im); hh, ww = p.shape[:2]; pad = np.zeros((60, ww, 4)); p = np.vstack([pad, p]); hh += 60
    yy, xx = np.mgrid[:hh, :ww].astype(float); frames = []
    w = (1 - smooth((xx / ww - 0.42) / 0.3)) * smooth((hh - yy) / hh / 0.9)
    for i in range(BREATH_N):
        a = 0.5 - 0.5 * math.cos(2 * math.pi * i / BREATH_N)
        frames.append(place(scaled(unpre(warp(p, xx + 4 * a * w * (0.4 - xx / ww), yy + 24 * a * w)), H / 1450)))
    save("sleep", frames)


def sheet(name, stand, lifts=(0, 0, 0, 0), ref=False):
    fs = [scaled(f, H / stand) for f in cells(key(name))]
    res = []
    for i, f in enumerate(fs):
        ax = None
        if ref:          # 앉은 시트: 발과 꼬리가 있는 아래쪽 3분의 1의 가운데로 맞춘다
            xs = np.where((f[int(f.shape[0] * 0.67):, :, 3] > 120).any(0))[0]; ax = (xs.min() + xs.max()) / 2 - SIT_SHIFT * H
        res.append(place(f, ax, lifts[i] * H))
    save(name, res)


def between():
    """돌아서기 두 장과 일어서는 중간 자세. 발 가운데를 칸 가운데에 맞춘다."""
    def put(n, stand, skip=0.0, shift=0.0):
        f = scaled(crop(key(n)), H / stand); feet = np.where((f[-int(H * 0.12):, :, 3] > 120).any(0))[0]; feet = feet[feet > f.shape[1] * skip]
        return place(f, (feet.min() + feet.max()) / 2 - shift * H)
    save("turn", [put("turn1", 985), put("turn2", 905)]); save("rise", [put("rise", 890, 0.42, SIT_SHIFT)])


def hunt():
    """사냥: 웅크린 채 엉덩이만 좌우로 씰룩(발은 그대로), 그리고 앞발로 덮친 순간."""
    f = scaled(crop(key("stalk")), H / 860); hh, ww = f.shape[:2]; p = np.zeros((hh + 8, ww + 24, 4)); p[8:, 12:-12] = pre(f)
    yy, xx = np.mgrid[:hh + 8, :ww + 24].astype(float); w = (1 - smooth((xx / ww - 0.3) / 0.35)) * smooth((hh - yy) / hh / 0.6); res = []
    for i in range(8):
        a = 2 * math.pi * i / 8
        res.append(place(unpre(warp(p, xx - 8 * math.sin(a) * w, yy + 3 * abs(math.cos(a)) * w)), CELL / 2 - 2))      # 꼬리가 칸에 들어가는 만큼만 앞으로
    save("stalk", res)
    f = scaled(crop(key("swat")), H / 1060); paws = np.where((f[-12:, f.shape[1] // 2:, 3] > 120).any(0))[0].max() + f.shape[1] // 2
    save("swat", [place(f, paws - 0.62 * H)])                 # 앞발이 점 위에 오도록(Cat.spring 의 0.5 와 짝)


def stretch():
    fs = [scaled(crop(key("stand1")), H / BASE_H)] + [scaled(f, H / 448) for f in cells(key("stretch"))]
    # 뒷발은 제자리에 있으므로 뒷발 위치로 맞춘다.
    res = []
    for f in fs:
        feet = np.where((f[-14:, :f.shape[1] // 2, 3] > 120).any(0))[0]; res.append(place(f, feet.min() + 0.58 * H))
    save("stretch", res)


def air():
    """들린 모습은 목덜미를 축으로 흔든다. 목덜미 = 칸 가운데, 발에서 Cat.scruff 만큼 위."""
    f = scaled(crop(key("held")), H / 660); hh, ww = f.shape[:2]; sx, sy = ww * 0.3, hh * 0.19
    big = np.zeros((CELL, CELL, 4)); ox, oy = round(CELL / 2 - sx), CELL - FOOT - hh; big[oy:oy + hh, ox:ox + ww] = f
    p = pre(big); yy, xx = np.mgrid[:CELL, :CELL].astype(float); cx, cy = CELL / 2, oy + sy; res = []
    for i in range(12):
        t = math.radians(5) * math.sin(2 * math.pi * i / 12) * (0.35 + 0.65 * smooth((yy - cy) / (hh * 0.7)))
        res.append(Image.fromarray(unpre(warp(p, cx + (xx - cx) * np.cos(t) + (yy - cy) * np.sin(t), cy - (xx - cx) * np.sin(t) + (yy - cy) * np.cos(t))).astype(np.uint8)))
    print("  목덜미 높이 / 키 =", round((hh - sy) / H, 3)); save("held", res)
    save("fall", [place(scaled(crop(key("fall")), H / 780))]); save("land", [place(scaled(crop(key("land")), H / 900))])


def icon():
    n = 1024; m = Image.new("L", (n, n)); ImageDraw.Draw(m).rounded_rectangle((100, 100, 924, 924), 185, fill=255)
    bg = Image.new("RGBA", (n, n), (236, 222, 204, 255)); f = crop(key("front")); f = scaled(f, 1.25)
    cx = round(f.shape[1] * 0.74); bg.paste(Image.fromarray(f.astype(np.uint8)), (n // 2 - cx, 170), Image.fromarray(f[..., 3].astype(np.uint8)))
    ic = Image.new("RGBA", (n, n)); ic.paste(bg, (0, 0), m)
    with tempfile.TemporaryDirectory() as t:
        s = pathlib.Path(t) / "a.iconset"; s.mkdir()
        for k in (16, 32, 128, 256, 512):
            ic.resize((k, k), Image.LANCZOS).save(s / f"icon_{k}x{k}.png"); ic.resize((2 * k, 2 * k), Image.LANCZOS).save(s / f"icon_{k}x{k}@2x.png")
        subprocess.run(["iconutil", "-c", "icns", str(s), "-o", str(ROOT / "Resources/AppIcon.icns")], check=True)


if __name__ == "__main__":
    shutil.rmtree(OUT, ignore_errors=True); OUT.mkdir(parents=True)
    walk(); sit(); sleep(); stretch(); between(); air(); hunt()
    sheet("run", 438, lifts=(0.16, 0, 0, 0.0))
    sheet("groom", 540, ref=True)
    icon()
