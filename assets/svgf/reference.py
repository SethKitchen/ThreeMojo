#!/usr/bin/env python3
# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.
"""Print the numbers of `tests/test_svgf.mojo`.

A transcription of three.js r188's `examples/jsm/tsl/display/DenoiseNode.js`
in double precision, one line per line of its shaders, over the frames that
the test builds. The targets keep full floats.

Run: python3 assets/svgf/reference.py
"""

import math

W, H = 8, 6
NEAR, FAR = 0.1, 20.0
F = 1 / math.tan(math.radians(60) / 2)
ASPECT = W / H
ORTHO = False


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def sub(a, b):
    return [x - y for x, y in zip(a, b)]


def length(a):
    return math.sqrt(dot(a, a))


def unit(a):
    n = length(a)
    return [x / n for x in a]


def clamp(x, lo=0.0, hi=1.0):
    return min(max(x, lo), hi)


def mix(a, b, t):
    return a + (b - a) * t


def lum(c):
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]


# --- the test's frames -----------------------------------------------------


def view_z(x, y):
    if y == 0 and x >= 6:
        return None
    return -(2 + 0.05 * x) if x < 5 else -2.6


def normal(x, y):
    return unit([0.2, 0.1, 1]) if x < 5 else unit([-0.1, 0.2, 1])


def signal(x, y, frame):
    s = frame * 3
    return [
        ((x * 7 + y * 13 + s) % 11) / 10,
        ((x * 3 + y * 5 + s) % 7) / 6,
        ((x * 2 + y * 11 + s) % 5) / 4,
        ((x * 5 + y * 3 + s) % 6) / 5,
    ]


def roughness(x, y):
    return 0.1 if x < 3 else 0.5


def hit(x, y):
    return 2000.0 if (x == 5 and y == 3) else ((x + 2 * y) % 5) * 0.7


VELOCITY = (0.1, -0.05)
SHIFT = 0.05  # how far the camera moves left between the frames


def ray(u, v):
    if ORTHO:
        return [(u * 2 - 1) * 2 * ASPECT, (1 - 2 * v) * 2, 0.0]
    return [(u * 2 - 1) * ASPECT / F, (1 - 2 * v) / F, -1.0]


def at_z(u, v, z):
    r = ray(u, v)
    return [r[0], r[1], z] if ORTHO else [r[0] * -z, r[1] * -z, z]


# --- the node --------------------------------------------------------------


def load(value, mode):
    if mode == "coverage":
        a = clamp(value[3])
        return [value[0] * a, value[1] * a, value[2] * a, a]
    return value[:3] + [value[3] if mode == "alpha" else 1.0]


class Surfaces:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.z, self.ids, self.pos, self.normals, self.rough = {}, {}, {}, {}, {}
        self.hit = {}
        for y in range(h):
            for x in range(w):
                gx, gy = int((x + 0.5) * W / w), int((y + 0.5) * H / h)
                z = view_z(gx, gy)
                q = (x, y)
                self.ids[q] = 0 if z is None else 1
                self.z[q] = z or 0.0
                self.pos[q] = at_z((x + 0.5) / w, (y + 0.5) / h, z or 0.0)
                self.normals[q] = normal(gx, gy)
                self.rough[q] = roughness(gx, gy)

    def held(self, x, y):
        return (min(max(x, 0), self.w - 1), min(max(y, 0), self.h - 1))


def spatial_variance(q, s, value):
    same = lambda o: s.ids[o] == s.ids[q] and abs(s.pos[o][2] - s.pos[q][2]) < abs(s.pos[q][2]) * 0.05 + 1e-6
    total = [0.0, 0.0, 0]
    for y in (-1, 0, 1):
        for x in (-1, 0, 1):
            for dx, dy in ((1, 0), (0, 1)):
                c = s.held(q[0] + x, q[1] + y)
                a = s.held(q[0] + x - dx, q[1] + y - dy)
                b = s.held(q[0] + x + dx, q[1] + y + dy)
                if same(c) and same(a) and same(b):
                    dl = lum(value[a]) + lum(value[b]) - 2 * lum(value[c])
                    da = value[a][3] + value[b][3] - 2 * value[c][3]
                    total[0] += dl * dl
                    total[1] += da * da
                    total[2] += 1
    if total[2] == 0:
        return lum(value[q]) ** 2, value[q][3] ** 2
    return total[0] / (6 * total[2]), total[1] / (6 * total[2])


def filter_pass(src, second, s, step, fit, rough, foot, blur, direct, alpha):
    out, out2 = {}, {}
    for q in src:
        center = src[q]
        ca = second[q] if alpha else (0, 0)
        out[q], out2[q] = center, ca
        if not (s.ids[q] > 0 and center[3] >= 0):
            continue
        dev = center[3]
        if blur:
            n = d = 0.0
            for y in (-1, 0, 1):
                for x in (-1, 0, 1):
                    o = s.held(q[0] + x, q[1] + y)
                    if src[o][3] >= 0 and s.ids[o] == s.ids[q]:
                        k = (2 - abs(x)) * (2 - abs(y))
                        n += src[o][3] ** 2 * k
                        d += k
            dev = math.sqrt(n / max(d, 1e-6))
        lscale = 1 / (3 * dev + 1e-6)
        ascale = 1 / (3 * ca[1] + 1e-6)
        phi = 64.0
        if rough:
            a = s.rough[q] ** 2
            lobe = max(math.atan(a * 1.5), 0.02)
            phi = max(phi, min(1.386 / (lobe * lobe), 2048))
            if foot:
                footprint = max(a * 1.7 * s.hit[q] * foot, 0.5)
        m = [0.0] * 3
        sp = [0.0] * 3
        su, sx, sy = [0.0] * 3, [0.0] * 3, [0.0] * 3
        no, ns = [0.0] * 3, [0.0] * 3
        sa = na = 0.0
        for y in (-1, 0, 1):
            for x in (-1, 0, 1):
                o = (q[0] + x * step, q[1] + y * step)
                if o not in src:
                    continue
                v = src[o]
                if direct:
                    v = v[:3] + [dev]
                if s.ids[o] != s.ids[q] or v[3] < 0:
                    continue
                off = sub(s.pos[o], s.pos[q])
                plane = abs(dot(s.normals[q], off)) / (length(off) + 1e-9)
                sim = max(dot(s.normals[q], s.normals[o]), 0) ** phi
                e = plane / 0.2 + abs(lum(v) - lum(center)) * lscale
                if alpha and not direct:
                    e += abs(second[o][0] - ca[0]) * ascale
                if rough:
                    e += abs(s.rough[o] - s.rough[q]) * 20
                    if foot:
                        e += (x * x + y * y) * step * step / footprint**2
                        e += abs(s.hit[o] - s.hit[q]) * 8
                k = (2 - abs(x)) * (2 - abs(y)) / 16 if fit else 1
                w = sim * math.exp(-e) * k
                n2 = w * w * v[3] ** 2
                m = [m[0] + w, m[1] + w * x, m[2] + w * y]
                sp = [sp[0] + w * x * x, sp[1] + w * x * y, sp[2] + w * y * y]
                no = [no[0] + n2, no[1] + n2 * x, no[2] + n2 * y]
                ns = [ns[0] + n2 * x * x, ns[1] + n2 * x * y, ns[2] + n2 * y * y]
                su = [su[i] + v[i] * w for i in range(3)]
                sx = [sx[i] + v[i] * w * x for i in range(3)]
                sy = [sy[i] + v[i] * w * y for i in range(3)]
                if alpha:
                    sa += w * second[o][0]
                    na += w * w * second[o][1] ** 2
        if m[0] <= 0:
            continue
        if fit:
            r = m[0] * 0.1
            a, b, c = m
            d, e, f = sp[0] + r, sp[1], sp[2] + r
            row = [d * f - e * e, c * e - b * f, b * e - c * d]
            det = a * row[0] + b * row[1] + c * row[2]
            row = [t / det for t in row]
            val = [max(su[i] * row[0] + sx[i] * row[1] + sy[i] * row[2], 0) for i in range(3)]
            nv = (
                row[0] ** 2 * no[0] + row[1] ** 2 * ns[0] + row[2] ** 2 * ns[2]
                + 2 * row[0] * row[1] * no[1] + 2 * row[0] * row[2] * no[2]
                + 2 * row[1] * row[2] * ns[1]
            )
            out[q] = val + [math.sqrt(max(nv, 0))]
        else:
            out[q] = [t / m[0] for t in su] + [math.sqrt(no[0]) / m[0]]
        if alpha:
            out2[q] = (sa / m[0], 1e3 if direct else math.sqrt(na) / m[0])
    return out, out2


def finish(src, second, mode, lengths):
    out = {}
    for q, c in src.items():
        if mode == "coverage":
            a = second[q][0]
            out[q] = [t / max(a, 1e-4) if a > 1e-4 else 0.0 for t in c[:3]] + [clamp(a)]
        elif mode == "alpha":
            out[q] = c[:3] + [second[q][0]]
        else:
            out[q] = c[:3] + [1 / max(lengths[q], 1) if lengths else 1.0]
    return out


def run(src, second, s, fast, iterations, mode, rough, foot, blur, direct):
    alpha = mode != "none"
    for i in range(iterations):
        src, second = filter_pass(
            src, second, s, 3**i if fast else 1 << i, not fast, rough, foot,
            blur and i == 0, direct and i == 0, alpha,
        )
    return src, second


def denoise(w, h, fast, mode, rough=False):
    s = Surfaces(w, h)
    value = {(x, y): load(signal(x, y, 0), mode) for y in range(h) for x in range(w)}
    src, second = {}, {}
    for q, v in value.items():
        var = spatial_variance(q, s, value)
        bg = s.ids[q] == 0
        src[q] = v[:3] + [-1 if bg else math.sqrt(var[0])]
        second[q] = (v[3], -1 if bg else math.sqrt(var[1]))
    src, second = run(src, second, s, fast, 2 if fast else 3, mode, rough, 0, False, False)
    return finish(src, second, mode, None)


def smoothstep(x):
    t = clamp(x - 1)
    return t * t * (3 - 2 * t)


def temporal(frames, fast, mode, specular):
    s = Surfaces(W, H)
    history = None
    alpha = mode != "none"
    coords = [(x, y) for y in range(H) for x in range(W)]
    view_height = 4.0
    for frame in range(frames):
        cur = {q: load(signal(*q, frame), mode) for q in coords}
        now = {}
        for q in coords:
            u, v = (q[0] + 0.5) / W, (q[1] + 0.5) / H
            near = [cur[s.held(q[0] + i, q[1] + j)] for j in (-1, 0, 1) for i in (-1, 0, 1)]
            lo = [min(n[i] for n in near) for i in range(4)]
            hi = [max(n[i] for n in near) for i in range(4)]
            m1 = sum(lum(n) for n in near) / 9
            m2 = sum(lum(n) ** 2 for n in near) / 9
            p = s.pos[q]
            h = hit(*q) if specular else 0
            factor = h / (h + (view_height if ORTHO else length(p))) if 0 < h < 1e3 else 1.0
            c = cur[q]
            result, fastc, variance, age, hf = c, c[:3], 0.0, 1.0, factor
            if s.ids[q] and history:
                prev = [p[0] - SHIFT, p[1], p[2]]
                pn = s.normals[q]
                hu, hv = u - VELOCITY[0] * 0.5, v + VELOCITY[1] * 0.5
                if specular and 0 < h < 1e3:
                    d = [0, 0, -1] if ORTHO else unit(p)
                    vp = [prev[i] + d[i] * h for i in range(3)]
                    if ORTHO:
                        vu, vv = vp[0] / (2 * ASPECT) * 0.5 + 0.5, 0.5 - vp[1] / 2 * 0.5
                    else:
                        vu = vp[0] * F / ASPECT / -vp[2] * 0.5 + 0.5
                        vv = 0.5 - vp[1] * F / -vp[2] * 0.5
                    smooth = clamp(1 - s.rough[q] * 2)
                    hu, hv = mix(hu, vu, smooth), mix(hv, vv, smooth)
                px, py = hu * W - 0.5, hv * H - 0.5
                bx, by = math.floor(px), math.floor(py)
                fx, fy = px - bx, py - by
                acc, accf, accl, acch, tot = [0.0] * 4, [0.0] * 4, 0.0, 0.0, 0.0
                fmin, fmax = [1e9] * 3, [-1e9] * 3
                for j in (0, 1):
                    for i in (0, 1):
                        o = (bx + i, by + j)
                        if o not in history or s.ids[o] != 1:
                            continue
                        hc, hfast, hl, hh = history[o]
                        n = s.normals[o]
                        if abs(dot(n, sub(s.pos[o], prev))) >= abs(prev[2]) * 0.02 or dot(n, pn) <= 0.9:
                            continue
                        w = (fx if i else 1 - fx) * (fy if j else 1 - fy)
                        acc = [acc[k] + hc[k] * w for k in range(4)]
                        accf = [accf[k] + hfast[k] * w for k in range(4)]
                        accl += hl * w
                        acch += hh * w
                        tot += w
                        fmin = [min(fmin[k], hfast[k]) for k in range(3)]
                        fmax = [max(fmax[k], hfast[k]) for k in range(3)]
                if tot > 0.01:
                    pc = [t / tot for t in acc]
                    pf = [t / tot for t in accf]
                    age = min(accl / tot + 1, 8)
                    fa = min(age, 4)
                    rng = [hi[k] - lo[k] for k in range(4)]
                    fastc = [mix(c[k], clamp(pf[k], lo[k] - rng[k], hi[k] + rng[k]), (fa - 1) / fa) for k in range(3)]
                    spread = [max(fmax[k] - fmin[k], rng[k], fastc[k] * 0.05) + 1e-3 for k in range(3)]
                    lag = smoothstep(max(abs(pc[k] - fastc[k]) / spread[k] for k in range(3)))
                    age = mix(age, 1, lag)
                    fastc = [mix(fastc[k], c[k], lag) for k in range(3)]
                    b = [clamp(pc[k], min(fmin[k], fastc[k], c[k]), max(fmax[k], fastc[k], c[k])) for k in range(3)]
                    b.append(clamp(pc[3], lo[3] - rng[3], hi[3] + rng[3]) if alpha else 1.0)
                    a = 1 / age
                    result = [mix(b[k], c[k], a) for k in range(4)]
                    d = lum(c) - lum(pc)
                    variance = (1 - a) * (pf[3] + a * d * d)
                    hf = mix(acch / tot, factor, a)
            fv = mix(max(m2 - m1 * m1, 0), variance, clamp((age - 1) / 3))
            now[q] = (
                result,
                list(fastc) + [fv if fast else variance],
                age if s.ids[q] else 0.0,
                hf,
                fv,
            )
        history = {q: t[:4] for q, t in now.items()}
    lengths = {q: history[q][2] for q in coords}
    s.hit = {q: history[q][3] for q in coords}
    foot = 0
    if specular:
        foot = H if ORTHO else F * H / 2
    src, second = {}, {}
    value = {q: history[q][0] for q in coords}
    for q in coords:
        bg = s.ids[q] == 0
        if alpha and not fast:
            n = max(lengths[q], 1)
            var = [t * n for t in spatial_variance(q, s, value)]
            var[0] = mix(var[0], history[q][1][3], clamp((n - 1) / 3))
            src[q] = value[q][:3] + [-1 if bg else math.sqrt(var[0])]
            second[q] = (value[q][3], -1 if bg else math.sqrt(var[1]))
        else:
            src[q] = value[q][:3] + [-1 if bg else math.sqrt(now[q][4])]
            second[q] = (value[q][3], 0)
    src, second = run(
        src, second, s, fast, 2 if fast else 3, mode, specular, foot,
        not alpha and not fast, fast and alpha,
    )
    return finish(src, second, mode, lengths)


def texture(fast, known, coverage):
    s = Surfaces(W, H)
    coords = [(x, y) for y in range(H) for x in range(W)]
    for q in coords:
        s.ids[q] = 1 if q[0] < 5 else 2
        s.pos[q] = [q[0] * 0.1, q[1] * 0.1, 0.02 * q[0] if q[0] < 5 else 0.3]
    variance = {q: -1 if q in ((2, 2), (7, 5)) else ((q[0] + q[1]) % 3) * 0.02 for q in coords}
    src = {}
    for q in coords:
        v = signal(*q, 0)
        if known:
            n = d = 0.0
            for y in (-1, 0, 1):
                for x in (-1, 0, 1):
                    o = s.held(q[0] + x, q[1] + y)
                    if variance[o] >= 0 and s.ids[o] == s.ids[q]:
                        k = (2 - abs(x)) * (2 - abs(y))
                        n += variance[o] * k
                        d += k
            dev = math.sqrt(n / max(d, 1e-6))
            none = variance[q] < 0
        else:
            dev, none = lum(v) * 0.05, False
        none = none or (coverage and v[3] <= 0)
        src[q] = v[:3] + [-1 if none else dev]
    src, _ = run(src, None, s, fast, 2 if fast else 4, "none", False, 0, False, False)
    out = {}
    for q, c in src.items():
        if c[3] >= 0:
            out[q] = c[:3] + [1.0]
            continue
        near = [src[s.held(q[0] + x, q[1] + y)] for y in range(-2, 3) for x in range(-2, 3)]
        near = [n for n in near if n[3] >= 0]
        mean = [sum(n[k] for n in near) / len(near) for k in range(3)] if near else c[:3]
        out[q] = mean + [0.0 if coverage else 1.0]
    return out


def show(name, out, places=((2, 2), (5, 3), (3, 4))):
    print(name)
    for q in places:
        print("   ", q, ", ".join(f"{t:.6f}" for t in out[q]))


show("fast", denoise(W, H, True, "none"))
show("quality, alpha", denoise(W, H, False, "alpha"))
show("fast, coverage, roughness", denoise(W, H, True, "coverage", True))
show("fast, half size", denoise(4, 3, True, "none"), ((1, 1), (2, 2), (3, 1)))
show("temporal, fast", temporal(3, True, "none", False))
show("temporal, quality, reflection", temporal(3, False, "none", True))
show("temporal, fast, coverage, reflection", temporal(3, True, "coverage", True))
show("temporal, quality, alpha", temporal(6, False, "alpha", False))
ORTHO = True
show("orthographic, temporal, fast, reflection", temporal(3, True, "none", True))
ORTHO = False
show("texture, quality, variance", texture(False, True, False), ((2, 2), (5, 3), (7, 5)))
show("texture, fast, coverage", texture(True, False, True), ((2, 2), (5, 3), (0, 0)))
