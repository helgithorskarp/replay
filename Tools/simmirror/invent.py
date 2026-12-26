#!/usr/bin/env python3
"""A photo library nobody took.

    python3 Tools/simmirror/invent.py <folder>

Makes the pictures and clips listed in `invented.json` and writes `index.json`
beside them, in the form `simmirror.py` reads, so the whole app can be tried and
shown in the simulator without anybody's photographs. The same numbers go in
every time, so the same library comes out.

On a Mac the pictures come out of the renderer in `render/`, which is built
first. It takes about forty minutes, in small bites that leave the screen alone,
and pictures that are there already are kept: delete one from `<folder>/made`
to have it made again. Anywhere else, or with `--drawn`, simple landscapes are
drawn in their place.

Needs numpy and Pillow, and swiftc for the renderer.
"""
import datetime
import glob
import json
import os
import random
import shutil
import subprocess
import sys
import uuid
from zoneinfo import ZoneInfo

import numpy as np
from PIL import Image

import drawn

HERE = os.path.dirname(os.path.abspath(__file__))
RESOURCES = os.path.join(HERE, "..", "..", "ReplayApp", "Resources")
PRINT_LENGTH = 768
SIZES = {"tall": (2_400, 3_200), "wide": (3_200, 2_400), "square": (2_400, 2_400)}
CLIP_SIZE = (1_080, 1_440)


# --- The pictures ------------------------------------------------------------

def render(folder, wanted):
    """Builds the renderer and has it make every picture that is missing."""
    made = os.path.join(folder, "made")
    missing = [name for name in wanted if not os.path.exists(os.path.join(made, name + ".jpg"))]
    if missing:
        source, tool = os.path.join(HERE, "render"), os.path.join(folder, "render")
        subprocess.run(["swiftc", "-O", "-o", tool] + sorted(glob.glob(source + "/*.swift")), check=True)
        subprocess.run([
            "nice", tool, os.path.join(HERE, "invented.json"), made, "--shaders", source,
            "--cache", os.path.join(folder, "land"), "--only", ",".join(missing),
        ], check=True)
    return made


def draw(folder, shots):
    made = os.path.join(folder, "made-drawn")
    os.makedirs(made, exist_ok=True)
    for number, shot in enumerate(shots):
        path = os.path.join(made, shot["name"] + ".jpg")
        if not os.path.exists(path):
            width, height = SIZES[shot.get("shape", "tall")]
            drawn.landscape(shot["drawn"], (width // 2, height // 2), 5_000 + number).save(path, quality=93)
    return made


# --- What the app would have read --------------------------------------------

def weights(name):
    with open(os.path.join(RESOURCES, name)) as file:
        head = json.load(file)
    return np.array(head["weights"]), head["bias"]


def print_of(journey, number, look, wanted, interest, junk):
    """A print the app's own judges take for a photograph worth a stop.

    Pictures of one journey resemble each other and those of another do not. A
    drawing would not pass for a photograph, so the print is moved until it does,
    and until the picture is as interesting as `wanted`.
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
    while True:
        unit = vector / np.linalg.norm(vector)
        is_plain = judged(interest_weights, interest_bias, unit) < wanted
        is_junk = judged(junk_weights, junk_bias, unit) > 0.08
        if not is_plain and not is_junk:
            return [round(float(value), 5) for value in unit]
        vector = vector + towards * 0.05 * is_plain - away * 0.05 * is_junk


def signals_of(look, labels, vector):
    return {
        "aestheticScore": look, "isUtility": False, "faceRects": [], "textRegionCount": 0,
        "textRegionCoverage": 0, "featureVector": vector,
        "sceneLabels": [
            {"label": label, "confidence": round(0.95 - 0.07 * place, 3)}
            for place, label in enumerate(labels)
        ],
    }


def main(folder, only_drawn):
    folder = os.path.abspath(folder)
    frames = os.path.join(folder, "frames")
    os.makedirs(frames, exist_ok=True)
    with open(os.path.join(HERE, "invented.json")) as file:
        occasions = json.load(file)["occasions"]
    shots = [{"drawn": o["drawn"], "labels": o["labels"], **s} for o in occasions for s in o["shots"]]
    has_renderer = sys.platform == "darwin" and shutil.which("swiftc") and not only_drawn
    made = render(folder, [s["name"] for s in shots]) if has_renderer else draw(folder, shots)

    interest, junk = weights("InterestHead.weights.json"), weights("JunkProbe.weights.json")
    # Now and then the app takes one picture out of an occasion and shows it alone.
    # With this seed it tells all of them whole, and every picture has a place.
    rng = random.Random(17)
    assets, signals, crops, number = [], {}, {}, 0
    for journey, occasion in enumerate(occasions):
        latitude, longitude = occasion["at"]
        for shot in shots[number:number + len(occasion["shots"])]:
            name = str(uuid.UUID(int=rng.getrandbits(128))).upper()
            identifier = name + "/L0/001"
            source = os.path.join(made, shot["name"])
            shutil.copyfile(source + ".jpg", os.path.join(frames, name + ".jpg"))
            is_clip = os.path.exists(source + ".mov")
            if is_clip:
                shutil.copyfile(source + ".mov", os.path.join(frames, name + ".mov"))
            with Image.open(source + ".jpg") as picture:
                small = np.asarray(picture.convert("RGB").resize((16, 16))).reshape(-1, 3).mean(0)
            width, height = CLIP_SIZE if is_clip else SIZES[shot.get("shape", "tall")]
            taken = datetime.datetime.fromisoformat(f"{shot.get('day', occasion['day'])}T{shot['time']}")
            taken = taken.replace(tzinfo=ZoneInfo(occasion["zone"]), second=rng.randint(0, 59))
            # The picture that stands for its occasion is the most interesting of it.
            leads = shot.get("leads", False)
            look = round(rng.uniform(0.905, 0.92), 3)
            wanted = 0.90 if leads else rng.uniform(0.70, 0.80)
            read = signals_of(look, shot["labels"], print_of(journey, number, look, wanted, interest, junk))
            assets.append({
                "stableID": identifier, "mediaType": "video" if is_clip else "photo",
                "creationDate": int(taken.timestamp() * 1_000),
                "duration": shot["seconds"] if is_clip else 0,
                "timeZoneIdentifier": occasion["zone"],
                "coordinate": {
                    "latitude": round(latitude + rng.uniform(-0.002, 0.002), 5),
                    "longitude": round(longitude + rng.uniform(-0.002, 0.002), 5),
                },
                "pixelWidth": width, "pixelHeight": height,
                "isFavorite": False, "isScreenshot": False,
                "hasCameraMetadata": True, "sourceHints": [],
            })
            signals[identifier] = {
                **read, "assetID": identifier, "recognizedText": [], "textReadLongestSide": 1_024,
                "meanLinearRGB": [float(value) for value in (small / 255) ** 2.2],
                "videoFrames": [
                    {**read, "time": round(shot["seconds"] * step / 8, 3)} for step in range(8)
                ] if is_clip else [],
            }
            across, down = shot.get("heart", [0.5, 0.5])
            crops[identifier] = {
                "faceRects": [], "frame": "fullBleed9x16",
                "preferredRect": {"x": 0, "y": 0, "width": 1, "height": 1},
                "saliencyPointX": across, "saliencyPointY": down,
            }
            number += 1
    with open(os.path.join(folder, "index.json"), "w") as file:
        json.dump({
            "schemaVersion": 1, "exportedAt": max(a["creationDate"] for a in assets),
            "assets": assets, "signals": signals, "cropHints": crops, "decisions": [],
        }, file)
    print(f"{len(assets)} pictures of {len(occasions)} occasions in {folder}")


if __name__ == "__main__":
    words = [word for word in sys.argv[1:] if word != "--drawn"]
    if len(words) != 1:
        sys.exit(__doc__)
    main(words[0], "--drawn" in sys.argv)
