"""Gremlets Keypad case: Joy-Con style bar, buttons, desk dock and monitor clips.
Everything in millimetres. Bar frame: X along the bar (USB end at +X), Y across, Z up out of the face (face top = 0).
Part positions come from Adafruit's CAD models of the Feather ESP32-S3 Reverse TFT (5691) and the
I2C STEMMA QT rotary encoder (5880)."""
import numpy as np, trimesh, os, json
from trimesh.creation import cylinder, box
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "out"); os.makedirs(OUT, exist_ok=True)
BOOL = dict(engine="manifold")

# ---------------------------------------------------------------- dimensions
T, RT, RB, W, ZS = 20.3, 3.0, 6.0, 1.6, -7.0        # thickness, top/bottom edge radius, wall, split height
XLC, HALF = -21.0, 19.0                             # left end centre, half width
XRC, YRC, RR = 49.4, 11.0, 8.0                      # right corner centres and radius (right end at 57.4)
FX, FY, FZ = 55.19, -11.43, -4.3                    # Feather: X = FX - x, Y = y + FY, Z = FZ - z
XK = -4.4                                           # knob centre
EZ = -8.1                                           # encoder board front

def F(x, y, z=0): return (FX - x, y + FY, FZ - z)
def E(x, y, z=0): return (XK - (x - 12.7), y - 12.7, EZ - z)

# ---------------------------------------------------------------- the rounded bar
def outline(d):
    """Convex plan outline inset by d, as (points, outward normals)."""
    P, N = [], []
    for a in np.linspace(np.pi / 2, 3 * np.pi / 2, 61):                      # left semicircle
        n = np.array([np.cos(a), np.sin(a)]); P.append(np.array([XLC, 0]) + (HALF - d) * n); N.append(n)
    for a in np.linspace(-np.pi / 2, np.pi / 2, 41):                          # right end with two corners
        n = np.array([np.cos(a), np.sin(a)])
        if a < -1e-9:   c = np.array([XRC, -YRC])
        elif a > 1e-9:  c = np.array([XRC, YRC])
        else:
            for c in (np.array([XRC, -YRC]), np.array([XRC, YRC])):
                P.append(c + (RR - d) * n); N.append(n)
            continue
        P.append(c + (RR - d) * n); N.append(n)
    return np.array(P), np.array(N)

def body(off=0.0, ztop_extra=0.0):
    """Bar offset outward by off (negative = inward). Exact Minkowski offset of a convex body."""
    pts = []
    for zc, r, phis, sgn in ((-RT, RT, np.linspace(0, np.pi / 2, 12), 1), (-T + RB, RB, np.linspace(-np.pi / 2, 0, 16), 1)):
        P, N = outline(r)
        rho = r + off
        for p, n in zip(P, N):
            for ph in phis:
                pts.append([p[0] + rho * np.cos(ph) * n[0], p[1] + rho * np.cos(ph) * n[1], zc + rho * np.sin(ph)])
    pts = np.array(pts)
    if ztop_extra:
        top = pts.copy(); top[:, 2] += ztop_extra; pts = np.vstack([pts, top])
    return trimesh.convex.convex_hull(pts)

def slab(z0, z1, pad=80):
    b = box(extents=[200, 2 * pad, z1 - z0]); b.apply_translation([18, 0, (z0 + z1) / 2]); return b

def cyl(r, z0, z1, x, y, sections=64):
    c = cylinder(radius=r, height=z1 - z0, sections=sections); c.apply_translation([x, y, (z0 + z1) / 2]); return c

def U(*ms): return trimesh.boolean.union([m for m in ms], **BOOL)
def D(a, *bs): return trimesh.boolean.difference([a] + list(bs), **BOOL)
def I(*ms): return trimesh.boolean.intersection(list(ms), **BOOL)

def rrect_prism(cx, cy, sx, sy, r, z0, z1):
    pts = []
    for dx in (-1, 1):
        for dy in (-1, 1):
            for a in np.linspace(0, 2 * np.pi, 24, endpoint=False):
                for z in (z0, z1):
                    pts.append([cx + dx * (sx / 2 - r) + r * np.cos(a), cy + dy * (sy / 2 - r) + r * np.sin(a), z])
    return trimesh.convex.convex_hull(np.array(pts))

def frustum_rrect(cx, cy, sx, sy, r, z0, grow, z1):
    """Rounded rectangle at z0 growing by `grow` on each side at z1 (a chamfered window)."""
    a = rrect_prism(cx, cy, sx, sy, r, z0, z0 + 0.001); b = rrect_prism(cx, cy, sx + 2 * grow, sy + 2 * grow, r + grow, z1 - 0.001, z1)
    return trimesh.convex.convex_hull(np.vstack([a.vertices, b.vertices]))

# ---------------------------------------------------------------- positions of features
WIN_C = F(24.80, 11.34)[:2]                     # screen active area centre (from the CAD glass layer)
WIN = (25.6, 15.4)                              # active area 24.9 x 14.9 plus a hair
BTN = [F(7.62, y)[:2] for y in (4.45, 11.43, 18.41)]
RESET = F(44.45, 11.43)[:2]
FHOLES_USB = [F(2.54, 2.54)[:2], F(2.54, 20.32)[:2]]
FHOLES_RST = [F(48.26, 1.84)[:2], F(48.26, 20.96)[:2]]   # these two sit off the usual Feather grid
EHOLES = [E(x, y)[:2] for x in (2.54, 22.86) for y in (2.54, 22.86)]
EHOLES_LEFT = [h for h in EHOLES if h[0] < 0]
SCREWS = [(-25.0, 0.0), (11.0, -15.5), (11.0, 15.5), (49.0, 14.6)]
LANYARD = (-34.5, 0.0)
USB_Z = FZ - 2.67
BATT = dict(x0=14.2, x1=49.7, y0=-14.2, y1=2.4, z0=-18.4, z1=-10.8)   # 35.5 x 16.6 x 7.6 battery + room

def build_bar():
    outer = body(0); inner = body(-W)
    shell = D(outer, inner)
    groove = I(D(outer, body(-0.5)), slab(ZS - 0.5, ZS + 0.5))
    shell = D(shell, groove)

    # ---------------- top half
    top = I(shell, slab(ZS, 1))
    lip = U(I(D(body(-W + 0.01), body(-W - 1.05)), slab(ZS - 0.01, ZS + 1.5)),
            I(D(body(-W - 0.15), body(-W - 1.05)), slab(ZS - 2.5, ZS)))
    usb_end = box(extents=[12, 25, 30]); usb_end.apply_translation([55.0, 0, -5])   # the Feather's end sits right at the wall here
    lip = D(lip, *[cyl(3.2, -30, 5, x, y) for x, y in SCREWS], cyl(4.0, -30, 5, *LANYARD), usb_end)
    adds = [lip]
    for (x, y) in FHOLES_USB + FHOLES_RST:            # Feather pillars with locating pins
        adds.append(cyl(2.1, FZ, -W + 0.2, x, y))
        adds.append(cyl(1.12 if x > 30 else 0.95, FZ - 1.3, FZ + 0.01, x, y))
    for (x, y) in EHOLES_LEFT:                        # encoder pillars + pins (the right two sit under the Feather)
        adds.append(cyl(2.0, EZ, -W + 0.2, x, y))
        adds.append(cyl(1.1, EZ - 1.3, EZ + 0.01, x, y))
    for (x, y) in SCREWS:                             # screw posts
        adds.append(cyl(2.6, ZS, -W + 0.2, x, y))
    top = U(top, *[I(a, body(-0.3)) for a in adds])
    cuts = [frustum_rrect(WIN_C[0], WIN_C[1], WIN[0], WIN[1], 0.8, -W - 0.05, W + 0.05, 0.05)]
    cuts += [cyl(2.7, -5, 2, x, y) for x, y in BTN]
    cuts += [cyl(0.9, -5, 2, *RESET), cyl(3.7, -5, 2, XK, 0)]
    cuts += [cyl(0.8, ZS - 1, -2.6, x, y, 24) for x, y in SCREWS]
    top = D(top, *cuts)

    # ---------------- back half
    back = I(shell, slab(-T - 1, ZS))
    adds = []
    for (x, y) in SCREWS:
        adds.append(cyl(2.9, -T + 0.5, ZS - 0.02, x, y))
    for (x, y) in FHOLES_USB:                          # press the Feather up at the USB end
        adds.append(cyl(2.0, -T + 0.5, FZ - 1.57 - 0.08, x, y))
    for (x, y) in EHOLES:                              # press the encoder board up at all four corners
        adds.append(cyl(2.0, -T + 0.5, EZ - 1.57 - 0.08, x, y))
    adds.append(cyl(3.0, -T + 0.5, -14.0, *LANYARD))   # keychain cord loop
    b = BATT                                           # battery rails
    r1 = box(extents=[b["x1"] - b["x0"] - 4, 1.2, 3]); r1.apply_translation([(b["x0"] + b["x1"]) / 2, b["y1"] + 0.6, -T + W + 1.4])
    r2 = box(extents=[1.2, 8, 3]); r2.apply_translation([b["x0"] - 0.6, (b["y0"] + b["y1"]) / 2 + 2, -T + W + 1.4])
    adds += [r1, r2]
    back = U(back, *[I(a, body(-0.3)) for a in adds])
    cuts = []
    for (x, y) in SCREWS:
        cuts.append(cyl(1.15, -T - 2, ZS + 0.5, x, y, 24))
        cuts.append(cyl(2.15, -T - 2, -15.3, x, y, 40))
    lx, ly = LANYARD
    cuts += [cyl(1.2, -T - 2, -15.6, lx, ly - 1.9, 24), cyl(1.2, -T - 2, -15.6, lx, ly + 1.9, 24)]
    tun = cylinder(radius=1.2, height=3.8 + 2.4, sections=24); tun.apply_transform(trimesh.transformations.rotation_matrix(np.pi / 2, [1, 0, 0]))
    tun.apply_translation([lx, ly, -16.8]); cuts.append(tun)
    back = D(back, *cuts)

    # USB-C opening through both halves
    usb = []
    for yy in (-2.8, 2.8):
        c = cylinder(radius=3.5, height=8, sections=48); c.apply_transform(trimesh.transformations.rotation_matrix(np.pi / 2, [0, 1, 0]))
        c.apply_translation([57.0, yy, USB_Z]); usb.append(c)
    usb = trimesh.convex.convex_hull(np.vstack([u.vertices for u in usb]))
    top = D(top, usb); back = D(back, usb)
    return top, back

def build_buttons():
    caps = []
    for i in range(3):
        flange = cyl(3.1, 0, 0.7, i * 9.0, 0)
        stem = trimesh.convex.convex_hull(np.vstack([cyl(2.45, 0.6, 2.6, i * 9.0, 0).vertices, cyl(1.9, 0.6, 3.1, i * 9.0, 0).vertices]))
        caps.append(U(flange, stem))
    return U(*caps)

def buttons_in_place():
    out = []
    for x, y in BTN:
        flange = cyl(3.1, -2.3, -1.6, x, y)
        stem = trimesh.convex.convex_hull(np.vstack([cyl(2.45, -1.7, 0.3, x, y).vertices, cyl(1.9, -1.7, 0.8, x, y).vertices]))
        out.append(U(flange, stem))
    return U(*out)

# ---------------------------------------------------------------- holders
CR_X = (-14.0, 44.0)
def cradle(zlip, bumps):
    outer = body(2.3); inner = body(0.25, ztop_extra=40)
    c = I(D(outer, inner), slab(-T - 5, zlip), box_x(*CR_X))
    if bumps:
        for s in (-1, 1):
            b = cylinder(radius=0.45, height=CR_X[1] - CR_X[0] - 2, sections=24)
            b.apply_transform(trimesh.transformations.rotation_matrix(np.pi / 2, [0, 1, 0]))
            b.apply_translation([(CR_X[0] + CR_X[1]) / 2, s * (HALF + 0.15), ZS]); c = U(c, b)
    return c

def box_x(x0, x1):
    b = box(extents=[x1 - x0, 200, 200]); b.apply_translation([(x0 + x1) / 2, 0, 0]); return b

def rotx(m, deg):
    m = m.copy(); m.apply_transform(trimesh.transformations.rotation_matrix(np.radians(deg), [1, 0, 0])); return m

def build_dock(tilt=50):
    c = cradle(-10.0, False)
    sweep = body(0.3, ztop_extra=60)
    cr = rotx(c, tilt); sw = rotx(sweep, tilt)
    v = cr.vertices.copy(); floor = v.copy(); zmin = v[:, 2].min() - 3; floor[:, 2] = zmin
    # widen the footprint so it doesn't tip
    ext = floor.copy(); ext[:, 1] = np.clip(ext[:, 1], None, None)
    hull = trimesh.convex.convex_hull(np.vstack([v, floor]))
    d = D(U(hull, cr), sw)
    # cable notch is not needed: the USB end hangs past the cradle
    d.apply_translation([0, 0, -zmin]);
    return d, tilt, -zmin

def build_clip(gap, tilt=100):
    c = cradle(-5.8, True)
    sweep = body(0.3, ztop_extra=60)
    cr = rotx(c, tilt); sw = rotx(sweep, tilt)
    # back strip of the cradle (centre band only, so the top lip can flex)
    strip_mask = None
    v = cr.vertices
    vb = rotx(c, 0).vertices
    sel = (np.abs(vb[:, 1]) < 14) & (vb[:, 2] < -T - 2.0)
    s = v[sel]
    zshelf = s[:, 2].min() - 2.5
    under = s.copy(); under[:, 2] = zshelf
    block = trimesh.convex.convex_hull(np.vstack([s, under]))
    yfront = min(s[:, 1].min(), under[:, 1].min())
    x0, x1 = CR_X   # same length as the cradle so the whole clip is one straight profile (prints standing on end, no supports)
    shelf_y0, shelf_y1 = yfront - 1.0, yfront - 1.0 + 4 + gap + 3.5
    shelf = box(extents=[x1 - x0, shelf_y1 - shelf_y0, 3.0]); shelf.apply_translation([(x0 + x1) / 2, (shelf_y0 + shelf_y1) / 2, zshelf - 1.5])
    fl = box(extents=[x1 - x0, 3.5, 12]); fl.apply_translation([(x0 + x1) / 2, shelf_y0 + 1.75, zshelf - 6])
    bl_h = 18
    bl = box(extents=[x1 - x0, 3.5, bl_h]); bl.apply_translation([(x0 + x1) / 2, shelf_y1 - 1.75, zshelf - bl_h / 2])
    # a soft grip rib at the bottom of the back leg, pointing toward the monitor
    rib = cylinder(radius=1.2, height=x1 - x0, sections=24); rib.apply_transform(trimesh.transformations.rotation_matrix(np.pi / 2, [0, 1, 0]))
    rib.apply_translation([(x0 + x1) / 2, shelf_y1 - 3.5, zshelf - bl_h + 1.6])
    m = D(U(cr, block, shelf, fl, bl, rib), sw)
    m.metadata['info'] = dict(z_under=float(zshelf - 3.0), y_front=float(shelf_y0 + 3.5), y_back=float(shelf_y1 - 3.5), tilt=tilt)
    return m

if __name__ == "__main__":
    top, back = build_bar()
    tp = os.path.join(OUT, "_text.stl")
    if os.path.exists(tp):                      # engrave the name on the back
        t = trimesh.load(tp); t = rotx(t, 180)
        c = t.bounds.mean(0); t.apply_translation([27.0 - c[0], -c[1], -T - c[2]])
        back = D(back, t)
    parts = {"case_top": top, "case_back": back, "buttons_in_place": buttons_in_place()}
    for k, m in parts.items():
        print(k, m.is_watertight, m.is_volume, round(m.volume / 1000, 2), "cm3", np.round(m.bounds, 2).tolist())
        m.export(os.path.join(OUT, k + ".stl"))
    btn = build_buttons(); btn.export(os.path.join(OUT, "buttons_x3.stl")); print("buttons", btn.is_watertight)
    dock, tilt, lift = build_dock(); dock.export(os.path.join(OUT, "desk_dock.stl")); print("dock", dock.is_watertight, np.round(dock.bounds, 1).tolist())
    json.dump({"dock_tilt": tilt, "dock_lift": lift}, open(os.path.join(OUT, "dock.json"), "w"))
    for g in (7, 15, 25):
        c = build_clip(g); c.export(os.path.join(OUT, f"monitor_clip_{g}mm.stl")); json.dump(c.metadata['info'], open(os.path.join(OUT, f"clip_{g}.json"), "w")); print("clip", g, c.is_watertight, np.round(c.bounds, 1).tolist())


def print_ready():
    """Export copies already turned the right way for printing (flat side on the bed, z min = 0)."""
    P = os.path.join(OUT, "print"); os.makedirs(P, exist_ok=True)
    def save(name, m, R=None):
        m = m.copy()
        if R is not None: m.apply_transform(R)
        b = m.bounds; m.apply_translation([-(b[0][0] + b[1][0]) / 2, -(b[0][1] + b[1][1]) / 2, -b[0][2]])
        m.export(os.path.join(P, name + ".stl")); print("print", name, np.round(m.extents, 1).tolist())
    rx = lambda d: trimesh.transformations.rotation_matrix(np.radians(d), [1, 0, 0])
    ry = lambda d: trimesh.transformations.rotation_matrix(np.radians(d), [0, 1, 0])
    save("1_case_top_face_down", trimesh.load(os.path.join(OUT, "case_top.stl")), rx(180))
    save("2_case_back", trimesh.load(os.path.join(OUT, "case_back.stl")))
    save("3_buttons_x3", trimesh.load(os.path.join(OUT, "buttons_x3.stl")))
    save("4_desk_dock_on_end", trimesh.load(os.path.join(OUT, "desk_dock.stl")), ry(90))
    for g in (7, 15, 25):
        save(f"5_monitor_clip_{g}mm_on_end", trimesh.load(os.path.join(OUT, f"monitor_clip_{g}mm.stl")), ry(90))

if __name__ == "__main__":
    print_ready()
