import json
from pathlib import Path

import numpy as np
from PIL import Image


ROOT = Path(__file__).resolve().parents[1]
REFS = {
    "journey": ROOT / "docs" / "design" / "journey.png",
    "insights": ROOT / "docs" / "design" / "insights.png",
}
INTENDED_SIZES = {
    "journey": (1572, 1001),
    "insights": (1672, 941),
}
NAV_HEIGHTS = {
    "journey": 64,
    "insights": 55,
}
PROFILE_BOUNDS = {
    "journey": [104, 80, 1470, 184],
    "insights": [37, 69, 1637, 179],
}
TAB_BOUNDS = {
    "journey": [104, 192, 1470, 248],
    "insights": [37, 186, 1637, 244],
}
FOOTER_BOUNDS = {
    "journey": [0, 896, 1572, 1001],
    "insights": [0, 848, 1672, 941],
}
JOURNEY_MODULES_BOUNDS = [170, 268, 1470, 843]
INSIGHTS_CONTENT_BOUNDS = [38, 259, 1636, 815]


def hex_at(image, xy):
    pixel = np.asarray(image.convert("RGB"))[xy[1], xy[0]]
    return "#{:02x}{:02x}{:02x}".format(*pixel.tolist())


def regions(image, name):
    width, height = image.size
    result = {
        "nav": [0, 0, width, NAV_HEIGHTS[name]],
        "profile": PROFILE_BOUNDS[name],
        "tabs": TAB_BOUNDS[name],
        "footer": FOOTER_BOUNDS[name],
    }
    if name == "journey":
        result["journey_modules"] = JOURNEY_MODULES_BOUNDS
    if name == "insights":
        result["insights_content"] = INSIGHTS_CONTENT_BOUNDS
    return result


def main():
    output = {}
    for name, path in REFS.items():
        image = Image.open(path).convert("RGB")
        target_size = INTENDED_SIZES[name]
        if image.size != target_size:
            image = image.resize(target_size, Image.Resampling.LANCZOS)
            image.save(ROOT / "docs" / "design" / f"{name}.ref.png")
        width, height = image.size
        points = {
            "top_left": (0, 0),
            "top_center": (width // 2, 0),
            "bottom_left": (0, height - 1),
            "bottom_right": (width - 1, height - 1),
            "center": (width // 2, height // 2),
        }
        output[name] = {
            "size": [width, height],
            "page_colors": {key: hex_at(image, xy) for key, xy in points.items()},
            "regions": regions(image, name),
        }
    target = ROOT / "docs" / "design" / "measured_refs.json"
    target.write_text(json.dumps(output, indent=2), encoding="utf-8")
    print(json.dumps(output, indent=2))


if __name__ == "__main__":
    main()
