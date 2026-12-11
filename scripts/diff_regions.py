import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageEnhance


def region_mean(region, reference, live):
    left, top, right, bottom = region
    ref_crop = reference.crop((left, top, right, bottom)).convert("RGB")
    live_crop = live.crop((left, top, right, bottom)).convert("RGB")
    difference = np.asarray(ImageChops.difference(ref_crop, live_crop), dtype=np.float32)
    return float(difference.mean())


def write_triptych(reference, live, output):
    reference = reference.convert("RGB")
    live = live.convert("RGB")
    difference = ImageEnhance.Contrast(ImageChops.difference(reference, live)).enhance(4)
    width, height = reference.size
    canvas = Image.new("RGB", (width * 3, height))
    canvas.paste(reference, (0, 0))
    canvas.paste(live, (width, 0))
    canvas.paste(difference, (width * 2, 0))
    canvas.save(output)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("live")
    parser.add_argument("--reference", required=True)
    parser.add_argument("--output", default="docs/design/diff_report.json")
    args = parser.parse_args()

    root = Path(__file__).resolve().parents[1]
    live = Image.open(args.live)
    reference = Image.open(args.reference)
    if live.size != reference.size:
        raise ValueError(f"Live screenshot {live.size} does not match reference {reference.size}")

    width, height = reference.size
    nav_heights = {
        (1572, 1001): 64,
        (1672, 941): 55,
        (1206, 768): 64,
        (1365, 768): 55,
    }
    profile_bounds = {
        (1572, 1001): (104, 80, 1470, 184),
        (1672, 941): (37, 69, 1637, 179),
        (1206, 768): (80, 80, 1127, 176),
        (1365, 768): (36, 80, 1329, 176),
    }
    tabs_bounds = {
        (1572, 1001): (104, 192, 1470, 248),
        (1672, 941): (37, 186, 1637, 244),
        (1206, 768): (80, 176, 1127, 220),
        (1365, 768): (36, 183, 1329, 241),
    }
    footer_bounds = {
        (1572, 1001): (0, 896, 1572, 1001),
        (1672, 941): (0, 848, 1672, 941),
        (1206, 768): (0, 675, 1206, 768),
        (1365, 768): (0, 675, 1365, 768),
    }
    journey_modules = (170, 268, 1470, 843) if (width, height) != (1206, 768) else (130, 228, 1126, 670)
    insights_content = (38, 259, 1636, 815) if (width, height) != (1365, 768) else (38, 256, 1329, 674)
    try:
        nav_height = nav_heights[(width, height)]
        profile = profile_bounds[(width, height)]
        tabs = tabs_bounds[(width, height)]
        footer = footer_bounds[(width, height)]
    except KeyError as error:
        raise ValueError(f"Unsupported reference size: {reference.size}") from error

    regions = {
        "nav": (0, 0, width, nav_height),
        "profile": profile,
        "tabs": tabs,
        "footer": footer,
        "journey_modules": journey_modules if (width, height) in {(1572, 1001), (1206, 768)} else None,
        "insights_content": insights_content if (width, height) in {(1672, 941), (1365, 768)} else None,
    }
    report = {
        name: region_mean(region, reference, live)
        for name, region in regions.items()
        if region is not None
    }
    output = root / args.output
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(json.dumps(report, indent=2))
    triptych = output.with_name(f"{output.stem}-triptych.png")
    write_triptych(reference, live, triptych)


if __name__ == "__main__":
    main()
