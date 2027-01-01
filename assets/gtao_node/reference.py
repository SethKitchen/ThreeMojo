#!/usr/bin/env python3
# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.
"""Print the numbers of `tests/test_gtao_node.mojo`.

A transcription of three.js r188's
`examples/jsm/tsl/display/GTAONode.js` in double precision, one line per
line of its shader, over a frame of two walls that meet in a crease. The
step jitter is given, because a hash of the pixel differs between the
precisions.

Run: python3 assets/gtao_node/reference.py
"""

import math

W = H = 9
NEAR, FAR = 0.1, 50.0
F = 1 / math.tan(math.radians(60) / 2)
A = (FAR + NEAR) / (NEAR - FAR)
B = 2 * FAR * NEAR / (NEAR - FAR)
RADIUS, THICKNESS = 0.9, 1.0
# Whether the camera is the parallel one of the floor.
PARALLEL = False
FAR_PARALLEL = 20.0


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def cross(a, b):
    return [
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    ]


def scale(a, s):
    return [x * s for x in a]


def add(a, b):
    return [x + y for x, y in zip(a, b)]


def unit(a):
    return scale(a, 1 / math.sqrt(dot(a, a)))


def distance(x, y):
    """The crease: z = -(3 - |x_ndc| ...), nearer to both sides."""
    nx = (x + 0.5) / W * 2 - 1
    return 3 - 0.8 * abs(nx + 0.1)


def depth_texel(x, y):
    z = -distance(x, y)
    return ((A * z + B) / -z) * 0.5 + 0.5


DEPTH = [depth_texel(x, y) for y in range(H) for x in range(W)]


def normal_of(x, y):
    nx = (x + 0.5) / W * 2 - 1
    return unit([0.5 if nx < -0.1 else -0.5, 0.1, 1.0])


NORMALS = [normal_of(x, y) for y in range(H) for x in range(W)]


def slot(u, v):
    x = min(max(math.floor(u * W), 0), W - 1)
    y = min(max(math.floor(v * H), 0), H - 1)
    return y * W + x


def view_position(u, v, depth):
    if PARALLEL:
        return [u * 2 - 1, (1 - v) * 2 - 1, -depth * FAR_PARALLEL]
    ndc = depth * 2 - 1
    z = -B / (ndc + A)
    return [(u * 2 - 1) * -z / F, ((1 - v) * 2 - 1) * -z / F, z]


def clip_of(p, w):
    if PARALLEL:
        return [p[0], p[1], w]
    return [F * p[0], F * p[1], -p[2]]


def screen(c):
    return [c[0] / c[2] * 0.5 + 0.5, 1 - (c[1] / c[2] * 0.5 + 0.5)]


def magic(n):
    square = [0] * (n * n)
    i, j, num = n // 2, n - 1, 1
    while num <= n * n:
        if i == -1 and j == n:
            j, i = n - 2, 0
        else:
            if j == n:
                j = 0
            if i < 0:
                i = n - 1
        if square[i * n + j]:
            j -= 2
            i += 1
            continue
        square[i * n + j] = num
        num += 1
        j += 1
        i -= 1
    return square


SQUARE = magic(5)


def noise(x, y, height):
    angle = 2 * math.pi * SQUARE[((height - 1 - y) % 5) * 5 + x % 5] / 25
    return [int((c * 0.5 + 0.5) * 255) / 255 for c in (math.cos(angle), math.sin(angle))]


def mix(a, b, t):
    return a + (b - a) * t


def occlusion(x, y, width, height, jitter, samples, power, turn):
    u, v = (x + 0.5) / width, (y + 0.5) / height
    depth, nu, nv = DEPTH[slot(u, v)], u, v
    if width < W:
        left = (math.floor(u * W - 0.5) + 0.5) / W
        top = (math.floor(v * H - 0.5) + 0.5) / H
        right, bottom = left + 1 / W, top + 1 / H
        taps = [(left, top), (right, top), (right, bottom), (left, bottom)]
        depth = min(DEPTH[slot(*t)] for t in taps)
        nu, nv = next(t for t in taps if DEPTH[slot(*t)] == depth)
    normal = NORMALS[slot(nu, nv)]
    center_texel = [math.floor(u * W), math.floor(v * H)]
    position = view_position(u, v, depth)
    view_dir = [0, 0, 1] if PARALLEL else unit(scale(position, -1))
    biased = add(position, scale(view_dir, abs(position[2]) * 0.0005))
    clip = clip_of(position, 1)
    n = noise(x, y, height)
    tangent = unit([n[0] * 2 - 1, n[1] * 2 - 1, 0])
    bitangent = [-tangent[1], tangent[0], 0]
    directions = 3 if samples < 30 else 5
    steps = math.ceil(samples / directions)
    ao = 0
    for i in range(directions):
        angle = (i + turn) / directions * math.pi
        direction = add(scale(tangent, math.cos(angle)), scale(bitangent, math.sin(angle)))
        reach = scale(clip_of(direction, 0), RADIUS)
        slice_b = unit(cross(direction, view_dir))
        slice_t = cross(slice_b, view_dir)
        raw = add(normal, scale(slice_b, -dot(normal, slice_b)))
        length = math.sqrt(dot(raw, raw))
        proj = scale(raw, 1 / max(length, 1e-4))
        n_sin = dot(proj, slice_t)
        n_cos = min(max(dot(proj, view_dir), 0), 1)
        angle_n = (1 if n_sin >= 0 else -1) * math.acos(n_cos)
        level = dot(view_dir, cross(proj, slice_b))
        horizons = [level, -level]
        for j in range(steps):
            t = (j + jitter) / steps
            offset = scale(reach, t * t)
            for side in (0, 1):
                at = screen(add(clip, scale(offset, 1 - 2 * side)))
                seen = view_position(at[0], at[1], DEPTH[slot(*at)])
                delta = add(seen, scale(biased, -1))
                far = math.sqrt(dot(delta, delta))
                cosine = dot(view_dir, delta) / max(far, 1e-4)
                fade = min(far / RADIUS, 1) ** 2
                inside = 0 < at[0] < 1 and 0 < at[1] < 1
                texel = [math.floor(at[0] * W), math.floor(at[1] * H)]
                if inside and texel != center_texel and abs(delta[2]) < THICKNESS:
                    h = horizons[side]
                    horizons[side] = mix(max(h, cosine), h, fade)
        h_pos = math.acos(min(max(horizons[1], -1), 1))
        h_neg = -math.acos(min(max(horizons[0], -1), 1))
        term = lambda h: -math.cos(2 * h - angle_n) + n_cos + 2 * h * n_sin
        ao += length * (term(h_pos) + term(h_neg)) * 0.25
    return min(max(ao / directions, 0), 1) ** power


if __name__ == "__main__":
    for x, y in ((4, 4), (3, 2), (5, 6), (1, 4)):
        print("full", x, y, "%.6f" % occlusion(x, y, W, H, 0.37, 16, 1, 0))
    print("many", "%.6f" % occlusion(4, 4, W, H, 0.37, 32, 1, 0))
    print("power", "%.6f" % occlusion(4, 4, W, H, 0.37, 16, 2, 0))
    print("turned", "%.6f" % occlusion(4, 4, W, H, 0.37, 16, 1, 240 / 360))
    for x, y in ((2, 2), (3, 1)):
        print("half", x, y, "%.6f" % occlusion(x, y, 5, 5, 0.61, 16, 1, 0))
    PARALLEL = True
    RADIUS, THICKNESS = 1.0, 4.0
    DEPTH = [(10 - 4 * ((y + 0.5) / H * 2 - 1)) / 20 for y in range(H) for x in range(W)]
    NORMALS = [unit([0, 4, 1])] * (W * H)
    print("floor", "%.6f" % occlusion(4, 4, W, H, 0.37, 16, 1, 0))
