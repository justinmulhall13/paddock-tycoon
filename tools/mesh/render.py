#!/usr/bin/env python3
"""Offline renders of the Grand Prix Motorbike's mesh body over its kept chassis parts: the
iteration loop for src/shared/Vehicle/MotoMesh.luau (seconds a change, no Studio).

usage (repo root; numpy + Pillow, e.g. a venv):
  python3 tools/mesh/render.py OUTDIR [teams=red,blue,orange,white] [views=all] [--rider]

It runs `luau tools/mesh/moto_obj.luau` (the mesh, studs) and the part dump
(tools/mesh/dump_parts.luau on the mocked Roblox, via tools/lib/islandbundle.py), then rasterises
side, front, 3/4 views, top and close-ups per team with BodyKit.paint's channel colours. A tiny
numpy z-buffer: smooth per-vertex normals for the mesh, flat faces for the parts. It is a check
of shape and livery, not of Roblox's lighting; Studio screenshots are the final word."""
import math, os, subprocess, sys
import numpy as np
from PIL import Image

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
K = 2.3337 / 0.725  # studs per metre (MotoMesh.K_DEFAULT)


# ------------------------------------------------------------------------------------------------
# rasteriser
def look(eye, target, up=(0, 1, 0)):
    eye, target, up = (np.array(v, float) for v in (eye, target, up))
    f = target - eye; f /= np.linalg.norm(f)
    r = np.cross(f, up); r /= np.linalg.norm(r)
    u = np.cross(r, f)
    return eye, r, u, f


class Canvas:
    def __init__(self, w, h, bg=(160, 176, 192)):
        self.w, self.h = w, h
        self.z = np.full((h, w), np.inf)
        self.img = np.zeros((h, w, 3)); self.img[:] = np.array(bg) / 255.0

    def save(self, path, ss=1):
        im = Image.fromarray((np.clip(self.img, 0, 1) * 255).astype(np.uint8))
        if ss > 1:
            im = im.resize((self.w // ss, self.h // ss), Image.LANCZOS)
        im.save(path)


def draw(cv, cam, fov, V, F, N, C, spec, alpha=None, light=(0.35, 0.8, -0.45), flat=False, cull=True, emissive=None):
    eye, r, u, f = cam
    L = np.array(light, float); L /= np.linalg.norm(L)
    rel = V - eye
    xc, yc, zc = rel @ r, rel @ u, rel @ f
    s = 1.0 / np.tan(np.radians(fov) / 2)
    asp = cv.w / cv.h
    with np.errstate(divide='ignore', invalid='ignore'):
        px = (xc * s / zc / asp * 0.5 + 0.5) * cv.w
        py = (0.5 - yc * s / zc * 0.5) * cv.h
    P = np.stack([px, py, zc], 1)
    T = P[F]
    e1 = T[:, 1, :2] - T[:, 0, :2]; e2 = T[:, 2, :2] - T[:, 0, :2]
    area = e1[:, 0] * e2[:, 1] - e1[:, 1] * e2[:, 0]
    front = np.all(T[:, :, 2] > 0.05, 1)
    ok = ((area < -1e-9) if cull else (np.abs(area) > 1e-9)) & front
    if alpha is not None:
        ok = (np.abs(area) > 1e-9) & front
    for t in np.nonzero(ok)[0]:
        tri = T[t]
        x0, x1 = int(max(0, np.floor(tri[:, 0].min()))), int(min(cv.w - 1, np.ceil(tri[:, 0].max())))
        y0, y1 = int(max(0, np.floor(tri[:, 1].min()))), int(min(cv.h - 1, np.ceil(tri[:, 1].max())))
        if x1 < x0 or y1 < y0:
            continue
        xs, ys = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
        (ax, ay, az), (bx, by, bz), (cx, cy, cz) = tri
        d = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy)
        if abs(d) < 1e-12:
            continue
        w0 = ((by - cy) * (xs - cx) + (cx - bx) * (ys - cy)) / d
        w1 = ((cy - ay) * (xs - cx) + (ax - cx) * (ys - cy)) / d
        w2 = 1 - w0 - w1
        m = (w0 >= -1e-6) & (w1 >= -1e-6) & (w2 >= -1e-6)
        if not m.any():
            continue
        z = 1 / (w0 / az + w1 / bz + w2 / cz)
        sub = cv.z[y0:y1 + 1, x0:x1 + 1]
        m &= z < sub - 1e-4
        if not m.any():
            continue
        k0, k1, k2 = (w0 / az) * z, (w1 / bz) * z, (w2 / cz) * z
        if flat:
            n = np.broadcast_to(N[t], xs.shape + (3,))
        else:
            n = k0[..., None] * N[F[t, 0]] + k1[..., None] * N[F[t, 1]] + k2[..., None] * N[F[t, 2]]
            n = n / np.maximum(np.linalg.norm(n, axis=-1, keepdims=True), 1e-9)
        pw = k0[..., None] * V[F[t, 0]] + k1[..., None] * V[F[t, 1]] + k2[..., None] * V[F[t, 2]]
        vdir = eye - pw; vdir /= np.linalg.norm(vdir, axis=-1, keepdims=True)
        if flat and (n * vdir).sum(-1).mean() < 0:
            n = -n
        ndl = np.clip((n * L).sum(-1), 0, 1)
        sky = 0.5 + 0.5 * n[..., 1]
        h = L + vdir; h /= np.linalg.norm(h, axis=-1, keepdims=True)
        sp = np.clip((n * h).sum(-1), 0, 1) ** 40 * spec[t]
        fres = (1 - np.clip((n * vdir).sum(-1), 0, 1)) ** 4 * 0.22 * (spec[t] > 0)
        if emissive is not None and emissive[t]:
            col = np.broadcast_to(C[t], xs.shape + (3,)) * 1.15
        else:
            col = C[t][None, None, :] * (0.3 + 0.22 * sky[..., None] + 0.6 * ndl[..., None]) + (sp + fres)[..., None] * 0.9
        a = 1.0 if alpha is None else alpha[t]
        img = cv.img[y0:y1 + 1, x0:x1 + 1]
        if a >= 1:
            img[m] = col[m]
            sub[m] = z[m]
        else:
            img[m] = img[m] * (1 - a) + col[m] * a


def ground(cv, cam, fov, col=(0.8, 0.82, 0.86)):
    S = 30.0
    V = np.array([[-S, 0, -S], [S, 0, -S], [S, 0, S], [-S, 0, S]], float)
    F = np.array([[0, 2, 1], [0, 3, 2]])
    draw(cv, cam, fov, V, F, np.array([[0, 1, 0]] * 2, float), np.array([col, col]), np.zeros(2), flat=True)


# ------------------------------------------------------------------------------------------------
# inputs
def load_obj(text):
    objs, cur = {}, None
    V, N = [], []
    for line in text.splitlines():
        p = line.split()
        if not p:
            continue
        if p[0] == 'o':
            cur = p[1]; objs[cur] = []
        elif p[0] == 'v':
            V.append([float(x) for x in p[1:4]])
        elif p[0] == 'vn':
            N.append([float(x) for x in p[1:4]])
        elif p[0] == 'f':
            objs[cur].append([int(q.split('//')[0]) - 1 for q in p[1:4]])
    V, N = np.array(V), np.array(N)
    return {k: (V, N, np.array(f, int)) for k, f in objs.items() if f}


def part_tris(lines):
    V, F, Nf, C, SP = [], [], [], [], []
    for line in lines:
        f = line.split()
        if len(f) < 21:
            continue
        shape, name = f[0], f[1]
        v = list(map(float, f[2:17]))
        p = np.array(v[0:3]); r, u, b = np.array(v[3:6]), np.array(v[6:9]), np.array(v[9:12])
        hx, hy, hz = np.array(v[12:15]) / 2
        col = np.array([int(x) for x in f[17:20]]) / 255.0
        W = lambda lx, ly, lz: p + r * lx + u * ly + b * lz
        if shape == 'W':
            A = W(-hx, -hy, -hz); B = W(hx, -hy, -hz); Cc = W(hx, -hy, hz); D = W(-hx, -hy, hz); E = W(-hx, hy, hz); Fq = W(hx, hy, hz)
            polys = [[A, B, Cc, D], [D, Cc, Fq, E], [A, E, Fq, B], [A, D, E], [B, Fq, Cc]]
        elif 'Cylinder' in shape:
            n = 24
            r0 = [W(-hx, math.cos(2 * math.pi * k / n) * hy, math.sin(2 * math.pi * k / n) * hz) for k in range(n)]
            r1 = [W(hx, math.cos(2 * math.pi * k / n) * hy, math.sin(2 * math.pi * k / n) * hz) for k in range(n)]
            polys = [r0, r1] + [[r0[k], r0[(k + 1) % n], r1[(k + 1) % n], r1[k]] for k in range(n)]
        elif 'Ball' in shape:
            n = 8
            def spp(i, k):
                t = math.pi * i / n; ph = 2 * math.pi * k / (2 * n)
                return W(math.sin(t) * math.cos(ph) * hx, math.cos(t) * hy, math.sin(t) * math.sin(ph) * hz)
            polys = [[spp(i, k), spp(i + 1, k), spp(i + 1, k + 1), spp(i, k + 1)] for i in range(n) for k in range(2 * n)]
        else:
            q = {(a, b_, c_): W(a * hx, b_ * hy, c_ * hz) for a in (-1, 1) for b_ in (-1, 1) for c_ in (-1, 1)}
            g = lambda *ks: [q[k] for k in ks]
            polys = [g((1, -1, -1), (1, 1, -1), (1, 1, 1), (1, -1, 1)), g((-1, -1, 1), (-1, 1, 1), (-1, 1, -1), (-1, -1, -1)),
                     g((-1, 1, -1), (-1, 1, 1), (1, 1, 1), (1, 1, -1)), g((-1, -1, 1), (-1, -1, -1), (1, -1, -1), (1, -1, 1)),
                     g((-1, -1, 1), (1, -1, 1), (1, 1, 1), (-1, 1, 1)), g((1, -1, -1), (-1, -1, -1), (-1, 1, -1), (1, 1, -1))]
        spec = 0.5 if name in ('Rod', 'Hub', 'Axle', 'ForkSeal', 'Caliper', 'ForkCap', 'TopClamp', 'Footpeg') else 0.15
        for poly in polys:
            base = len(V)
            V.extend(poly)
            for k in range(1, len(poly) - 1):
                F.append([base, base + k, base + k + 1])
                nn = np.cross(poly[k] - poly[0], poly[k + 1] - poly[0])
                l = np.linalg.norm(nn)
                Nf.append(nn / l if l > 0 else np.array([0, 1, 0.]))
                C.append(col); SP.append(spec)
    return np.array(V), np.array(F), np.array(Nf), np.array(C), np.array(SP)


# ------------------------------------------------------------------------------------------------
# livery: BodyKit.paint's channels for a team's colours
TEAMS = {
    'red': ((200, 28, 36), (240, 240, 236), (214, 172, 58)),
    'blue': ((24, 52, 150), (240, 200, 40), (214, 172, 58)),
    'orange': ((240, 120, 20), (22, 24, 29), (90, 190, 255)),
    'white': ((236, 238, 242), (22, 24, 29), (214, 172, 58)),
    'black': ((22, 24, 29), (236, 238, 242), (214, 172, 58)),
    'green': ((20, 110, 60), (240, 240, 236), (214, 172, 58)),
}


def livery(P, S, A):
    P, S, A = (np.array(c) / 255 for c in (P, S, A))
    lum = lambda c: 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
    dist = lambda a, b: float(np.linalg.norm(a - b))
    glows = lambda c: max(c) > 0.45
    light = S if glows(S) and dist(S, P) > 0.3 else A if glows(A) and dist(A, P) > 0.3 else A if glows(A) else S if glows(S) else P if glows(P) else np.array([235, 242, 255]) / 255
    ds, da = abs(lum(S) - lum(P)), abs(lum(A) - lum(P))
    trim = (S if ds >= da else A) if max(ds, da) >= 0.3 else (np.array([240, 240, 236]) / 255 if lum(P) < 0.5 else np.array([22, 24, 29]) / 255)
    carbon = np.array([42, 44, 50]) / 255 if dist(P, np.array([33, 34, 38]) / 255) < 0.3 else np.array([33, 34, 38]) / 255
    import colorsys
    h, s_, v = colorsys.rgb_to_hsv(*P)
    tone = np.array(colorsys.hsv_to_rgb(h, s_ * 0.9, min(1, v + 0.3 + (0.5 - v) * 0.3))) if v < 0.5 else P
    return {'Primary': P, 'Tone': tone, 'Secondary': S, 'Trim': trim, 'Carbon': carbon, 'Light': light,
            'Void': np.array([9, 9, 11]) / 255, 'Glass': np.array([18, 22, 28]) / 255, 'TailLight': np.array([255, 40, 40]) / 255,
            'Titanium': np.array([160, 154, 146]) / 255, 'Burnt': np.array([82, 72, 60]) / 255,
            'Slick': np.array([26, 26, 28]) / 255, 'Rim': np.array([66, 68, 76]) / 255, 'RimLine': light,
            'Disc': np.array([150, 153, 160]) / 255, 'Carrier': np.array([214, 160, 44]) / 255}


SPEC = {'Primary': 0.45, 'Tone': 0.45, 'Secondary': 0.4, 'Trim': 0.4, 'Carbon': 0.25, 'Glass': 0.9, 'Titanium': 0.7,
        'Burnt': 0.5, 'Rim': 0.5, 'Disc': 0.8, 'Carrier': 0.7, 'Slick': 0.08, 'RimLine': 0.3}
EMISSIVE = {'Light', 'TailLight'}

# views in metres: eye, target, fov
VIEWS = {
    'left': ((-3.4, 0.55, 0.0), (0, 0.55, 0), 30),
    'right': ((3.4, 0.55, 0.0), (0, 0.55, 0), 30),
    'front': ((0.0, 0.7, -3.4), (0, 0.6, 0), 28),
    'rear': ((0.0, 0.8, 3.4), (0, 0.6, 0), 28),
    'front34_low': ((1.6, 0.45, -2.6), (0, 0.55, -0.1), 30),
    'rear34_high': ((-1.9, 1.7, 2.4), (0, 0.55, 0.1), 30),
    'top': ((0.01, 3.6, 0.0), (0, 0.5, 0), 30),
    'nose_close': ((0.9, 0.95, -1.7), (0, 0.75, -0.7), 26),
    'tail_close': ((-0.9, 1.15, 1.6), (0, 0.8, 0.6), 26),
}


def run(outdir, teams, views, rider=False, ss=1):
    os.makedirs(outdir, exist_ok=True)
    obj = subprocess.run(['luau', 'tools/mesh/moto_obj.luau'], cwd=REPO, capture_output=True, text=True, check=True).stdout
    meshes = load_obj(obj)
    subprocess.run(['python3', 'tools/lib/islandbundle.py', 'tools/mesh/dump_parts.luau'], cwd=REPO, check=True, capture_output=True)
    dump = subprocess.run(['luau', 'build/dump_parts.luau'], cwd=REPO, capture_output=True, text=True, check=True).stdout
    lines = [l[len('rider '):] if l.startswith('rider ') else l for l in dump.splitlines() if rider or not l.startswith('rider ')]
    KV, KF, KN, KC, KS = part_tris(lines)
    white = np.all(np.abs(KC * 255 - np.array([236, 238, 242])) < 2, 1)
    dark = np.all(np.abs(KC * 255 - np.array([22, 24, 29])) < 2, 1)
    for team in teams:
        col = livery(*TEAMS[team])
        KCt = KC.copy(); KCt[white] = col['Primary']; KCt[dark] = col['Secondary']
        for vn in views:
            eye, tgt, fov = VIEWS[vn]
            up = (0, 0, -1) if vn == 'top' else (0, 1, 0)
            cam = look(np.array(eye) * K, np.array(tgt) * K, up)
            cv = Canvas(1100 * ss, 700 * ss)
            ground(cv, cam, fov)
            if len(KF):
                draw(cv, cam, fov, KV, KF, KN, KCt, KS, flat=True, cull=False)
            glass = []
            for name, (V, N, F) in meshes.items():
                ch = name.replace('Body', '').replace('WheelF', '').replace('WheelR', '')
                if ch == 'Glass':
                    glass.append((V, N, F)); continue
                C = np.tile(col[ch], (len(F), 1))
                draw(cv, cam, fov, V, F, N, C, np.full(len(F), SPEC.get(ch, 0.3)),
                     emissive=np.full(len(F), ch in EMISSIVE))
            for V, N, F in glass:
                draw(cv, cam, fov, V, F, N, np.tile(col['Glass'], (len(F), 1)), np.full(len(F), 0.9), alpha=np.full(len(F), 0.6))
            cv.save(os.path.join(outdir, f'{team}_{vn}{"_rider" if rider else ""}.png'), ss)
            print('wrote', team, vn, flush=True)


if __name__ == '__main__':
    out = sys.argv[1]
    teams = sys.argv[2].split(',') if len(sys.argv) > 2 and sys.argv[2] != 'all' else ['red', 'blue', 'orange', 'white']
    views = sys.argv[3].split(',') if len(sys.argv) > 3 and sys.argv[3] != 'all' else list(VIEWS)
    run(out, teams, views, rider='--rider' in sys.argv)
