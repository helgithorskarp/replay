#!/usr/bin/env python3
"""A photo library nobody took.

    python3 Tools/simmirror/invent.py <folder>

Draws the landscapes of ten invented journeys and writes `index.json` beside
them, in the form `simmirror.py` reads, so the whole app can be tried and shown
in the simulator without anybody's photographs. The same numbers go in every
time, so the same library comes out.

Needs numpy and Pillow.
"""
import datetime
import json
import os
import random
import sys
import uuid
from concurrent.futures import ProcessPoolExecutor

import numpy as np
from PIL import Image, ImageDraw

RESOURCES = os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "..", "ReplayApp", "Resources"
)
PRINT_LENGTH = 768

# Place, latitude, longitude, time zone, day, and the light of each picture.
JOURNEYS = [
    ("Zermatt", 46.0207, 7.7491, "Europe/Zurich", "2025-07-12",
     ["noon", "fog", "gold", "dusk", "night", "noon", "dusk"]),
    ("Queenstown", -45.0312, 168.6626, "Pacific/Auckland", "2025-02-08",
     ["sea", "noon", "dusk", "sea", "gold"]),
    ("Lisbon", 38.7223, -9.1393, "Europe/Lisbon", "2024-09-21",
     ["sea", "gold", "sea", "dusk"]),
    ("Banff", 51.1784, -115.5708, "America/Edmonton", "2024-06-15",
     ["noon", "fog", "sea", "night", "noon", "gold", "fog"]),
    ("Kyoto", 35.0116, 135.7681, "Asia/Tokyo", "2024-11-23",
     ["gold", "fog", "dusk", "gold"]),
    ("Cape Town", -33.9249, 18.4241, "Africa/Johannesburg", "2025-01-04",
     ["sea", "dusk", "noon", "sea", "gold", "sea"]),
    ("Tromsø", 69.6492, 18.9553, "Europe/Oslo", "2025-03-01",
     ["aurora", "night", "aurora", "sea", "aurora"]),
    ("Oslo", 59.9139, 10.7522, "Europe/Oslo", "2025-10-11",
     ["gold", "fog", "sea", "dusk"]),
    ("Ubud", -8.5069, 115.2625, "Asia/Makassar", "2024-04-06",
     ["noon", "fog", "gold", "noon"]),
    ("Cusco", -13.5320, -71.9675, "America/Lima", "2024-08-17",
     ["noon", "dusk", "gold", "night", "fog"]),
]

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

# What Vision would have called it.
LABELS = {
    "dusk": ["sunset_sunrise", "sky", "mountain", "outdoor"],
    "noon": ["mountain", "outdoor", "sky", "land", "forest"],
    "fog": ["mountain", "outdoor", "fog", "forest", "land"],
    "night": ["night_sky", "moon", "sky", "outdoor", "mountain"],
    "sea": ["ocean", "water", "sky", "outdoor", "land"],
    "gold": ["sunset_sunrise", "mountain", "sky", "outdoor"],
    "aurora": ["aurora", "night_sky", "sky", "outdoor"],
}


# --- Drawing -----------------------------------------------------------------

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


def draw(job):
    path, light, size, seed = job
    picture = landscape(light, size, seed)
    picture.save(path, quality=93)
    small = np.asarray(picture.resize((16, 16))).reshape(-1, 3).mean(0)
    return [float(value) for value in (small / 255) ** 2.2]


# --- What the app would have read --------------------------------------------

def weights(name):
    with open(os.path.join(RESOURCES, name)) as file:
        head = json.load(file)
    return np.array(head["weights"]), head["bias"]


def print_of(journey, number, look, interest, junk):
    """A print the app's own judges take for a photograph worth a stop.

    Pictures of one journey resemble each other and those of another do not. A
    drawing would not pass for a photograph, so the print is moved until it does.
    """
    interest_weights, interest_bias = interest
    junk_weights, junk_bias = junk
    facts = np.array([look, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1])
    towards = interest_weights[:PRINT_LENGTH]
    towards = towards / np.linalg.norm(towards)
    away = junk_weights[:PRINT_LENGTH]
    away = away - towards * (away @ towards)
    away = away / np.linalg.norm(away)

    def judged(weights_, bias, vector):
        return 1 / (1 + np.exp(-(
            bias + weights_[:PRINT_LENGTH] @ vector + weights_[PRINT_LENGTH:] @ facts
        )))

    family = np.random.default_rng(900 + journey).normal(0, 1, PRINT_LENGTH)
    own = np.random.default_rng(1_000 + number).normal(0, 1, PRINT_LENGTH)
    vector = family + own * 0.62
    vector = vector / np.linalg.norm(vector)
    wanted = np.random.default_rng(number).uniform(0.62, 0.88)
    while True:
        unit = vector / np.linalg.norm(vector)
        is_plain = judged(interest_weights, interest_bias, unit) < wanted
        is_junk = judged(junk_weights, junk_bias, unit) > 0.08
        if not is_plain and not is_junk:
            return [round(float(value), 5) for value in unit]
        vector = vector + towards * 0.05 * is_plain - away * 0.05 * is_junk


def main(folder):
    frames = os.path.join(folder, "frames")
    os.makedirs(frames, exist_ok=True)
    interest, junk = weights("InterestHead.weights.json"), weights("JunkProbe.weights.json")
    rng = random.Random(7)
    assets, signals, crops, jobs = [], {}, {}, []
    for journey, (_, latitude, longitude, zone, day, lights) in enumerate(JOURNEYS):
        morning = datetime.datetime.fromisoformat(day + "T08:20:00+00:00")
        for step, light in enumerate(lights):
            name = str(uuid.UUID(int=rng.getrandbits(128))).upper()
            identifier = name + "/L0/001"
            is_wide = rng.random() < 0.28
            taken = morning + datetime.timedelta(minutes=14 * step + rng.randint(0, 6))
            look = round(rng.uniform(0.72, 0.95), 3)
            assets.append({
                "stableID": identifier, "mediaType": "photo",
                "creationDate": int(taken.timestamp() * 1_000), "duration": 0,
                "timeZoneIdentifier": zone,
                "coordinate": {
                    "latitude": latitude + rng.uniform(-0.01, 0.01),
                    "longitude": longitude + rng.uniform(-0.01, 0.01),
                },
                "pixelWidth": 4_032 if is_wide else 3_024,
                "pixelHeight": 3_024 if is_wide else 4_032,
                "isFavorite": False, "isScreenshot": False,
                "hasCameraMetadata": True, "sourceHints": [],
            })
            signals[identifier] = {
                "assetID": identifier, "aestheticScore": look, "isUtility": False,
                "faceRects": [], "videoFrames": [], "recognizedText": [],
                "textReadLongestSide": 1_024, "textRegionCount": 0,
                "textRegionCoverage": 0,
                "sceneLabels": [
                    {"label": label, "confidence": round(0.95 - 0.07 * place, 3)}
                    for place, label in enumerate(LABELS[light])
                ],
                "featureVector": print_of(journey, len(jobs), look, interest, junk),
            }
            crops[identifier] = {
                "faceRects": [], "frame": "fullBleed9x16",
                "preferredRect": {"x": 0, "y": 0, "width": 1, "height": 1},
                "saliencyPointX": 0.5, "saliencyPointY": 0.55,
            }
            size = (1_600, 1_200) if is_wide else (1_200, 1_600)
            path = os.path.join(frames, name + ".jpg")
            jobs.append((path, light, size, 5_000 + journey * 50 + step))
    with ProcessPoolExecutor(min(4, os.cpu_count() or 1)) as pool:
        for asset, mean in zip(assets, pool.map(draw, jobs)):
            signals[asset["stableID"]]["meanLinearRGB"] = mean
    with open(os.path.join(folder, "index.json"), "w") as file:
        json.dump({
            "schemaVersion": 1, "exportedAt": max(a["creationDate"] for a in assets),
            "assets": assets, "signals": signals, "cropHints": crops, "decisions": [],
        }, file)
    print(f"{len(assets)} pictures of {len(JOURNEYS)} journeys in {folder}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
