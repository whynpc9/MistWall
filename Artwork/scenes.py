#!/usr/bin/env python3
"""Animate the website's demo stills into seamless loops: <folder>/<name>.mp4 and .jpg.

script/build_site.sh runs this, so the videos stay out of git.
Usage: Artwork/scenes.py folder [name ...]   Needs numpy, scipy, Pillow and ffmpeg (or $FFMPEG).
Every motion completes whole cycles in one loop, so the last frame meets the first.
"""
import os
import subprocess
import sys
from concurrent.futures import ProcessPoolExecutor
from functools import partial
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter, map_coordinates

ROOT = Path(__file__).resolve().parent.parent
W, H, FPS, FRAMES = 1280, 720, 24, 192
Y, X = np.mgrid[0:H, 0:W].astype(np.float32)
TAU = 2 * np.pi


def ramp(value, low, high):
    t = np.clip((value - low) / (high - low), 0, 1)
    return t * t * (3 - 2 * t)


def warp(image, dx, dy):
    at = [np.clip(Y + dy, 0, H - 1), np.clip(X + dx, 0, W - 1)]
    return np.stack([map_coordinates(image[..., c], at, order=1) for c in range(3)], -1)


def fog(seed, sigma):
    field = gaussian_filter(np.random.default_rng(seed).normal(size=(H, 2 * W)), sigma, mode="wrap")
    return ramp(field / field.std(), -.4, 2.2).astype(np.float32)


def drift(field, p, distance):
    """Two copies travel and trade places, so the drift never visibly restarts."""
    out = 0
    for q in (p, (p + .5) % 1):
        out = out + np.roll(field, int(q * distance), 1)[:, :W] * np.sin(np.pi * q) ** 2
    return out


def cedar(image):
    near, far = fog(1, (24, 120)), fog(2, (14, 90))
    band = ramp(Y, 150, 330) * (1 - ramp(Y, 520, 680))
    pale = ramp(image.mean(-1), 60, 190)
    white = np.array([232, 246, 230], np.float32)
    for f in range(FRAMES):
        p = f / FRAMES
        a = (drift(near, p, 260) * .75 + drift(far, (p + .3) % 1, 150) * .5) * band * (.25 + .75 * pale)
        yield image + (white - image) * np.clip(a, 0, .8)[..., None]


def harbor(image):
    rng = np.random.default_rng(3)
    water = ramp(Y, 538, 560)
    depth = np.clip((Y - 540) / 180, 0, 1)
    rain = []
    for count, length, speed, light in ((420, 26, 5, 20), (170, 46, 8, 34)):
        layer = np.zeros((H, W), np.float32)
        for x, y in zip(rng.integers(0, W, count), rng.integers(0, H, count)):
            layer[(y + np.arange(length)) % H, x] = np.linspace(0, 1, length)
        rain.append((gaussian_filter(layer, (0, .5), mode="wrap") * light * 1.6, speed))
    warm = ramp(image[..., 0] - image[..., 2], 20, 90) * (1 - water)
    for f in range(FRAMES):
        p = f / FRAMES
        t = TAU * p
        dx = water * (1 + 5 * depth) * (np.sin(Y * .42 - 5 * t) + .6 * np.sin(Y * .19 + X * .012 + 3 * t))
        out = warp(image, dx, water * 1.5 * np.sin(X * .03 + Y * .2 + 4 * t))
        out = out * (1 + .07 * warm * np.sin(2 * t + X * .02))[..., None]
        for layer, speed in rain:
            out = out + np.roll(layer, int(p * speed * H), 0)[..., None]
        yield out


def snow(image):
    rng = np.random.default_rng(4)
    flakes = [(rng.uniform(0, W), rng.uniform(0, H), size, falls, rng.uniform(0, TAU), rng.uniform(8, 26))
              for count, size, falls in ((260, 1.1, 1), (110, 1.9, 1), (36, 3.0, 2)) for _ in range(count)]
    mist, band = fog(5, (20, 110)), ramp(Y, 200, 340) * (1 - ramp(Y, 460, 600))
    yy, xx = np.mgrid[-6:7, -6:7]
    for f in range(FRAMES):
        p = f / FRAMES
        out = image + (238 - image) * (drift(mist, p, 170) * band * .4)[..., None]
        for x, y, size, falls, phase, sway in flakes:
            cx = (x + sway * np.sin(TAU * p + phase)) % W
            cy = (y + falls * p * H) % H
            ix, iy = int(cx), int(cy)
            if not (6 <= ix < W - 6 and 6 <= iy < H - 6):
                continue
            dot = np.exp(-((xx - cx + ix) ** 2 + (yy - cy + iy) ** 2) / size ** 2)[..., None] * .85
            box = out[iy - 6:iy + 7, ix - 6:ix + 7]
            box += (255 - box) * dot
        yield out


def coast(image):
    r, g, b = image[..., 0], image[..., 1], image[..., 2]
    blue = ((b - r > 25) & (g > 75) & (Y > 242) & (X > 215 + 1.6 * np.maximum(0, Y - 430))).astype(np.float32)
    sea = np.clip(gaussian_filter(blue, 5) * 1.5 - .3, 0, 1) * ramp(Y, 244, 262)
    # Take in the foam lines that lie inside the water.
    sea = np.maximum(sea, ramp(gaussian_filter(blue, 16), .55, .75) * ramp(Y, 262, 280))
    depth = np.clip((Y - 245) / 400, 0, 1)
    shade = fog(6, (40, 170))
    for f in range(FRAMES):
        p = f / FRAMES
        t = TAU * p
        roll = np.sin(Y * .07 / (.35 + depth) - X * .012 - 2 * t)
        out = warp(image, sea * (1 + 5 * depth) * roll, sea * (.6 + 5 * depth) * np.sin(X * .011 + Y * .03 - 2 * t))
        glint = np.sin(Y * 1.1 + 3 * np.sin(X * .05 + t) - 3 * t) * np.sin(X * .09 - Y * .3 + 2 * t)
        out = out + (sea * ramp(glint, .55, 1) * 26)[..., None]
        yield out * (1 - .16 * drift(shade, p, 300))[..., None]


# name: (animation, output crop and scale)
SCENES = {
    "cedar": (cedar, "scale=1120:-2"),
    "harbor": (harbor, "crop=406:720:640:0"),  # hangs on the portrait display
    "snow": (snow, "scale=800:-2"),
    "coast": (coast, "null"),
}


def render(folder, name):
    animate, view = SCENES[name]
    still = Image.open(ROOT / f"Artwork/scenes/{name}.webp").convert("RGB")
    out = Path(folder) / name
    ffmpeg = os.environ.get("FFMPEG", "ffmpeg")
    encoder = subprocess.Popen(
        [ffmpeg, "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
         "-vf", f"{view},hqdn3d=2:2:3:3,scale=out_color_matrix=bt709,format=yuv420p", "-c:v", "libx264", "-preset", "slow",
         "-crf", "28", "-threads", "6", "-colorspace", "bt709", "-color_trc", "bt709", "-color_primaries", "bt709",
         "-movflags", "+faststart", "-an", f"{out}.mp4"], stdin=subprocess.PIPE)
    for frame in animate(np.asarray(still, np.float32)):
        encoder.stdin.write(np.clip(frame + .5, 0, 255).astype(np.uint8).tobytes())
    encoder.stdin.close()
    if encoder.wait():
        raise SystemExit(f"ffmpeg failed for {name}")
    subprocess.run([ffmpeg, "-v", "error", "-y", "-i", f"{out}.mp4", "-frames:v", "1", "-q:v", "4", f"{out}.jpg"], check=True)


if __name__ == "__main__":
    with ProcessPoolExecutor() as pool:
        list(pool.map(partial(render, sys.argv[1]), sys.argv[2:] or SCENES))
