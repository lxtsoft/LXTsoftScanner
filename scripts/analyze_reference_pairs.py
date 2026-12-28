import json, math, os
from pathlib import Path
from PIL import Image, ImageFilter, ImageDraw, ImageOps
import numpy as np

ROOT = Path(r"I:\GPT")
REF_IMAGES = ROOT / "analysis" / "reference_images"
INPUT_ROOT = ROOT / "reference"
OUT = ROOT / "LXTsoftScanner" / "artifacts" / "reference_pair_audit"
OUT.mkdir(parents=True, exist_ok=True)

# Manual pairing from content review. PDF pages 1...6 correspond to these inputs.
# Index order follows the six source files supplied in the reference folder.
INPUT_NAMES = [
    "微信图片_20261228105812_124_3.jpg",  # printed table
    "微信图片_20261228105814_125_3.jpg",  # sideways printed strips
    "微信图片_20261228105816_126_3.jpg",  # vertical printed strips
    "微信图片_20261228105817_127_3.jpg",  # red/blue handwritten notes
    "微信图片_20261228105818_128_3.jpg",  # printed table
    "微信图片_20261228105819_129_3.jpg",  # black handwritten notes
]
PAGE_TO_INPUT = {1: 5, 2: 4, 3: 3, 4: 0, 5: 1, 6: 2}
REFERENCE_VARIANTS = {
    1: "warm colour enhancement",
    2: "white-background enhancement / intelligent-HD candidate",
    3: "white-background enhancement / intelligent-HD candidate",
}

def rgb_array(im):
    return np.asarray(im.convert("RGB"), dtype=np.float32)

def stats(im):
    a = rgb_array(im)
    lum = a @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    chroma = a.max(axis=2) - a.min(axis=2)
    paper = (lum > 180) & (chroma < 70)
    paper_rgb = a[paper]
    edge = np.asarray(im.convert("L").filter(ImageFilter.FIND_EDGES), dtype=np.float32)
    # Local contrast over 32x32 tiles, robust to dark text occupying a tile.
    h, w = lum.shape
    tile_means = []
    for y in range(0, h, 64):
        for x in range(0, w, 64):
            tile = lum[y:min(y+64,h), x:min(x+64,w)]
            if tile.size and float(tile.mean()) > 120:
                tile_means.append(float(tile.mean()))
    paper_rgb_mean = paper_rgb.mean(axis=0).tolist() if len(paper_rgb) else [0,0,0]
    return {
        "width": int(im.width), "height": int(im.height),
        "mean": round(float(lum.mean()), 3),
        "std": round(float(lum.std()), 3),
        "p05": round(float(np.percentile(lum, 5)), 3),
        "p50": round(float(np.percentile(lum, 50)), 3),
        "p95": round(float(np.percentile(lum, 95)), 3),
        "dark_100": round(float((lum < 100).mean()), 5),
        "dark_180": round(float((lum < 180).mean()), 5),
        "near_white_245": round(float((lum >= 245).mean()), 5),
        "paper_rgb_mean": [round(v, 2) for v in paper_rgb_mean],
        "paper_chroma": round(float(chroma[paper].mean()), 3) if len(paper_rgb) else 0.0,
        "paper_yellow_bias": round(float(np.maximum(0, a[paper,0]-a[paper,2]).mean()), 3) if len(paper_rgb) else 0.0,
        "edge_energy": round(float(edge.mean()), 4),
        "tile_mean_std": round(float(np.std(tile_means)), 3) if tile_means else 0.0,
        "tile_mean_range": round(float(np.ptp(tile_means)), 3) if tile_means else 0.0,
    }

def jpeg_quality_guess(im):
    # Rough IJG quality estimate from the luma and chroma quantization tables.
    try:
        tables = im.quantization
    except Exception:
        return None
    if not tables:
        return None
    q = tables.get(0) or next(iter(tables.values()))
    q = list(q)
    # Average percentage of table values relative to the quality-50 base table.
    base = np.array([16,11,10,16,24,40,51,61,12,12,14,19,26,58,60,55,14,13,16,24,40,57,69,56,14,17,22,29,51,87,80,62,18,22,37,56,68,109,103,77,24,35,55,64,81,104,113,92,49,64,78,87,103,121,120,101,72,92,95,98,112,100,103,99], dtype=np.float32)
    q = np.array(q, dtype=np.float32)
    if len(q) < len(base):
        base = base[:len(q)]
    ratio = float(np.mean(np.maximum(q / base, 0.01)))
    approx = 100.0 - 50.0 * math.log(max(ratio, 0.01), 2) if ratio > 0 else None
    return round(max(1.0, min(100.0, approx)), 1) if approx is not None else None

report = {
    "inputs": {},
    "reference": {},
    "reference_variants": {str(k): v for k, v in REFERENCE_VARIANTS.items()},
    "pair_differences": {},
}
for idx, name in enumerate(INPUT_NAMES):
    p = INPUT_ROOT / name
    if p.exists():
        im = Image.open(p)
        report["inputs"][str(idx)] = {"name": name, **stats(im)}

refs = []
for p in sorted(REF_IMAGES.glob("*.jpg")):
    im = Image.open(p)
    report["reference"][p.name] = {**stats(im), "jpeg_quality_guess": jpeg_quality_guess(im)}
    refs.append((p, im))

# Compare the three PDF variants page by page after normalizing to a common preview size.
groups = {}
for p, im in refs:
    stem = p.stem
    pdf_no, page_no = stem.split("_p")[:2]
    page_no = int(page_no.split("_")[0])
    groups.setdefault(page_no, {})[int(pdf_no)] = (p, im)
for page_no, variants in sorted(groups.items()):
    if 1 not in variants:
        continue
    base_im = variants[1][1].convert("RGB").resize((800, 1120), Image.Resampling.LANCZOS)
    b = rgb_array(base_im)
    entry = {}
    for n, (p, im) in sorted(variants.items()):
        x = rgb_array(im.convert("RGB").resize((800, 1120), Image.Resampling.LANCZOS))
        d = x - b
        corr = float(np.corrcoef((x @ np.array([.2126,.7152,.0722])).ravel(), (b @ np.array([.2126,.7152,.0722])).ravel())[0,1])
        entry[str(n)] = {
            "file": p.name,
            "corr_to_pdf1": round(corr, 5),
            "mean_abs_diff_to_pdf1": round(float(np.abs(d).mean()), 3),
            "mean_signed_diff_to_pdf1": round(float(d.mean()), 3),
        }
    report["pair_differences"][str(page_no)] = entry

# Create 100% crops of a representative content region for visual evaluation.
# Reference outputs are already perspective-corrected; compare the same page's
# three variants plus the source photograph rather than resizing to hide detail.
for page_no in (1, 2, 3, 4, 5, 6):
    variants = groups.get(page_no, {})
    if not variants:
        continue
    panels = []
    for n in sorted(variants):
        p, im = variants[n]
        # Crop around the upper half, preserving native output detail.
        top = int(im.height * 0.08)
        left = int(im.width * 0.08)
        crop = im.crop((left, top, int(im.width * 0.92), int(im.height * 0.56))).convert("RGB")
        crop.thumbnail((900, 700), Image.Resampling.LANCZOS)
        panels.append((f"PDF{n} p{page_no}", crop))
    src_idx = PAGE_TO_INPUT.get(page_no)
    src = Image.open(INPUT_ROOT / INPUT_NAMES[src_idx]).convert("RGB")
    src.thumbnail((900, 700), Image.Resampling.LANCZOS)
    panels.append((f"INPUT {src_idx}", src))
    width = max(p.width for _, p in panels) + 20
    height = sum(p.height + 34 for _, p in panels) + 10
    sheet = Image.new("RGB", (width, height), "#dddddd")
    draw = ImageDraw.Draw(sheet)
    y = 4
    for label, panel in panels:
        draw.text((8, y), label, fill="black")
        y += 24
        sheet.paste(panel, (10, y))
        y += panel.height + 10
    sheet.save(OUT / f"page_{page_no}_native_crops.jpg", quality=95)

(OUT / "audit.json").write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
print(json.dumps({"output": str(OUT), "reference_pages": len(refs), "pages": sorted(groups)}, ensure_ascii=False))
print(json.dumps(report["pair_differences"], ensure_ascii=False, indent=2))
