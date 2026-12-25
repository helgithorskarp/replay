"""Landscapes drawn with numpy: what `invent.py` falls back on without a Mac."""
import random

import numpy as np
from PIL import Image, ImageDraw

# Sky from the top down, the farthest and the nearest hills, and the sun.
LIGHT = {
    "dusk": (["#2b2350", "#8a4b7d", "#f08a6c", "#ffd19a"], "#b96f7f", "#1d1530", "#ffe2b0"),
    "noon": (["#2f78b7", "#7fb8dd", "#dcecf3"], "#9fbdd0", "#1c4038", "#fffdf2"),
    "fog": (["#c9d3d6", "#dfe5e4", "#f3efe6"], "#bccac9", "#22383a", "#fffaf0"),
    "night": (["#050814", "#101c3d", "#2c3f6e"], "#2b3b64", "#04060d", "#e9eefc"),
    "sea": (["#1f6fae", "#74b7dd", "#f6e7cf"], "#6f93a8", "#0d3550", "#fff4d8"),
    "gold": (["#e39b54", "#f6c98a", "#fdeccc"], "#d9a878", "#3a2418", "#fff6df"),
    "aurora": (["#04101c", "#0b3a42", "#1f7a5c"], "#1c4a4d", "#02070c", "#c8ffe2"),
}


def colour(text):
    return np.array([int(text[at:at + 2], 16) for at in (1, 3, 5)], float)


def mix(one, other, share):
    return one + (other - one) * share


def ridge(width, rng, first, octaves=7):
    """A line that goes up and down the way hills do."""
    across = np.linspace(0, 1, width)
    line, height, points = np.zeros(width), 1.0, first
    for _ in range(octaves):
        knots = rng.uniform(-1, 1, points + 2)
        at = np.linspace(0, 1, points + 2)
        left = np.clip(np.searchsorted(at, across) - 1, 0, points)
        share = (across - at[left]) / (at[left + 1] - at[left])
        share = share * share * (3 - 2 * share)
        line += height * mix(knots[left], knots[left + 1], share)
        height, points = height / 2, points * 2
    return line


def landscape(light, size, seed):
    """Sky, sun or moon, and either hills behind hills or a coast."""
    width, height = size
    choice, rng = random.Random(seed), np.random.default_rng(seed)
    sky, far, near, sun_colour = LIGHT[light]
    far, near, sun_colour = colour(far), colour(near), colour(sun_colour)
    is_sea = light == "sea"
    horizon = {
        "sea": choice.uniform(0.50, 0.60), "aurora": choice.uniform(0.60, 0.70),
    }.get(light, 0.52)
    down, right = np.mgrid[0:height, 0:width]

    # The sky.
    stops = np.array([colour(stop) for stop in sky])
    at = np.clip(np.linspace(0, 1, height) / horizon, 0, 1) * (len(stops) - 1)
    below = np.minimum(at.astype(int), len(stops) - 2)
    share = (at - below)[:, None]
    column = mix(stops[below], stops[below + 1], share)
    picture = np.repeat(column[:, None, :], width, axis=1)

    if light in ("night", "aurora"):
        for _ in range(300):
            x = rng.integers(0, width - 2)
            y = int(rng.uniform(0, horizon * 0.9) * height)
            edge = rng.choice([1, 1, 1, 2]) + 1
            star = picture[y:y + edge, x:x + edge]
            picture[y:y + edge, x:x + edge] = mix(star, 255.0, rng.uniform(0.25, 1))

    if light in ("dusk", "gold", "night", "sea"):
        rises = {"dusk": (0.32, 0.42), "gold": (0.36, 0.44),
                 "night": (0.14, 0.26), "sea": (0.30, 0.42)}[light]
        sun = (choice.uniform(0.25, 0.75) * width, choice.uniform(*rises) * height)
        radius = choice.uniform(0.045, 0.075) * width
        away = np.hypot(right - sun[0], down - sun[1])
        glow = np.exp(-(away / (radius * 3.2)) ** 1.1)[..., None] * 0.75
        picture = mix(picture, sun_colour, glow)
        disc = np.clip((radius - away) / 2 + 0.5, 0, 1)[..., None]
        picture = mix(picture, mix(sun_colour, 255.0, 0.45), disc)

    if light == "aurora":
        for band, tint in enumerate(([70, 255, 170], [60, 210, 190], [150, 110, 230])):
            middle = (ridge(width, rng, 2, 4) * 0.10 + 0.18 + 0.12 * band) * height
            off = (down - middle[None, :]) / (height * 0.16)
            veil = np.where(off < 0, np.exp(off * 7), np.exp(-off * 2.2))
            veil *= 0.55 + 0.45 * np.sin(
                right / width * rng.uniform(30, 70) + band
            )
            veil = np.clip(veil, 0, 1) * (down < height * 0.66)
            picture = mix(picture, np.array(tint, float), (veil * 0.5)[..., None])

    # The water, with the sky in it.
    if is_sea:
        shore = int(horizon * height)
        rows = height - shore
        depth = np.linspace(0, 1, rows)[:, None, None]
        mirror = picture[shore - 1::-1][:rows]
        mirror = np.pad(
            mirror, ((0, rows - len(mirror)), (0, 0), (0, 0)), mode="edge"
        )
        sway = np.sin(np.linspace(0, 1, rows) ** 0.55 * 140 + rng.uniform(0, 6))
        sway = (sway * (4 + 26 * np.linspace(0, 1, rows))).astype(int)
        mirror = np.stack([np.roll(row, by, axis=0) for row, by in zip(mirror, sway)])
        water = mix(mirror * 0.86, near, 0.25 + 0.6 * depth)
        path = np.exp(-(
            (right[shore:] - sun[0]) / (radius * (0.8 + 2.6 * depth[:, :, 0]))
        ) ** 2)[..., None]
        ripples = rng.uniform(0, 1, (rows, 1, 1)) > 0.45
        picture[shore:] = mix(water, sun_colour, path * ripples * (0.62 - 0.42 * depth))

    # The hills, from the farthest to the nearest.
    if is_sea:
        hills = [(horizon - 0.02 + 0.015 * n, 0.16 * (0.55 + 0.12 * n), 0.25 + 0.35 * n)
                 for n in range(2)]
    else:
        count = 4 if light == "aurora" else choice.choice([5, 6, 7])
        hills = [(horizon + (1.02 - horizon) * (n / count) ** 1.25,
                  0.16 * (1 - 0.35 * n / count), n / (count - 1)) for n in range(count)]
    has_trees = light in ("noon", "fog", "aurora") or (
        not is_sea and choice.random() < 0.5
    )
    for n, (base, rise, nearness) in enumerate(hills):
        line = ridge(width, rng, 2 + n)
        line = (line - line.min()) / (np.ptp(line) + 1e-9)
        top = (base - rise * line) * height
        cover = np.clip(down - top + 0.5, 0, 1)
        if is_sea:
            cover = cover * (down < horizon * height)
        if has_trees and n >= len(hills) - 2:
            is_front = n == len(hills) - 1
            wood = Image.new("L", size)
            pen = ImageDraw.Draw(wood)
            for x in rng.integers(0, width, 900 if is_front else 500):
                tall = rng.uniform(0.012, 0.034) * height * (1.6 if is_front else 1)
                foot = top[x] + 3
                pen.polygon([(x, foot - tall), (x - tall * 0.2, foot),
                             (x + tall * 0.2, foot)], fill=255)
            cover = np.maximum(cover, np.asarray(wood) / 255)
        ground = mix(far, near, nearness)
        haze = np.clip((down - top) / (height * 0.22), 0, 1)[..., None]
        ground = mix(ground, mix(ground, far, 0.3), haze * (1 - nearness))
        picture = mix(picture, ground, cover[..., None])

    grain = rng.normal(0, 2.2, (height, width, 1))
    return Image.fromarray(np.clip(picture + grain, 0, 255).astype(np.uint8))
