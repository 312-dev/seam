"""Measure avatar edge anti-aliasing in a screenshot of the AA lab.

usage: measure.py SCREENSHOT.png CELLS.json OUTDIR [LABEL]

CELLS.json is the JSON after "AA_CELLS " in logcat: each cell's left, top and
width in device pixels. For each cell:
  * bg   = median colour of crop pixels more than 2 px outside the circle
  * fill = median colour of pixels 2..4 px inside the circle
  * f    = blend fraction of a pixel, least squares of (p - bg) onto (fill - bg)
  * ideal coverage = share of 16x16 samples inside the circle
Each cell is scored against several ideal shapes, always over the pixels
whose centre is within 1 px of the layout circle's radius:
  layout   the circle the layout asked for
  extents  a circle from the extents of pixels with f > 0.5
  fit      the best-fitting circle (centre and radius)
  rse      the outline Impeller actually fills for the shipped
           RoundedSuperellipseBorder at this size: rse.py's port of
           round_superellipse_param.cc, flattened into the polygon the path
           tessellator emits (chords up to 1/4 px inside the curve), at the
           layout position
  rse_fit  the same outline, best-fitting centre and scale
The gap between "layout" and "rse" is what the shape costs; what remains in
"rse" is the anti-aliasing.
"""
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import rse  # noqa: E402

QUARTERS = np.array([0.25, 0.5, 0.75])


def coverage(xs, ys, cx, cy, r, n=16):
    offs = (np.arange(n) + 0.5) / n
    sx = xs[:, None, None] + offs[None, None, :]
    sy = ys[:, None, None] + offs[None, :, None]
    inside = (sx - cx) ** 2 + (sy - cy) ** 2 <= r * r
    return inside.reshape(len(xs), -1).mean(axis=1)


def score(img, x0, y0, w, margin=6):
    h_img, w_img, _ = img.shape
    left = int(np.floor(x0)) - margin
    top = int(np.floor(y0)) - margin
    size = int(np.ceil(w)) + 2 * margin
    crop = img[top:top + size, left:left + size].astype(float)
    yy, xx = np.mgrid[top:top + size, left:left + size]
    cx, cy, r = x0 + w / 2, y0 + w / 2, w / 2
    d = np.hypot(xx + 0.5 - cx, yy + 0.5 - cy)
    bg = np.median(crop[d > r + 2], axis=0)
    fill = np.median(crop[(d > r - 4) & (d < r - 2)], axis=0)
    v = fill - bg
    f = ((crop - bg) @ v) / (v @ v)
    out = {"bg": bg.round().tolist(), "fill": fill.round().tolist(),
           "contrast": float(np.sqrt(v @ v))}

    ring = np.abs(d - r) <= 1.0
    rx, ry = xx[ring].astype(float), yy[ring].astype(float)
    meas = np.clip(f[ring], 0, 1)

    def errs_of(ideal):
        e = np.abs(meas - ideal)
        return {"n": int(ring.sum()), "mean": float(e.mean()),
                "max": float(e.max()), "rms": float(np.sqrt((e ** 2).mean()))}

    def errs(cx_, cy_, r_):
        return errs_of(coverage(rx, ry, cx_, cy_, r_))

    out["layout"] = errs(cx, cy, r)

    # Best-fitting circle: coordinate descent on an approximate coverage
    # (clamp(r - d + 0.5)) over pixels near the layout radius, scored exactly.
    near = np.abs(d - r) <= 2.0
    fx, fy, fv = xx[near] + 0.5, yy[near] + 0.5, np.clip(f[near], 0, 1)

    def sse(p):
        dd = np.hypot(fx - p[0], fy - p[1])
        return float(((np.clip(p[2] - dd + 0.5, 0, 1) - fv) ** 2).sum())

    p = [cx, cy, r]
    for step in (0.2, 0.05, 0.01):
        improved = True
        while improved:
            improved = False
            for i in range(3):
                for sgn in (-1, 1):
                    q = list(p)
                    q[i] += sgn * step
                    if sse(q) < sse(p):
                        p, improved = q, True
    out["fit_circle"] = [round(v, 3) for v in p]
    out["fit"] = errs(*p)

    shape = rse.RseShape(r, r, flatten=True)
    out["rse"] = errs_of(rse.coverage(shape, rx, ry, cx, cy))

    def sse_rse(p):
        dx, dy = fx - p[0], fy - p[1]
        b = shape.boundary(np.arctan2(dy, dx)) * p[2]
        return float(((np.clip(b - np.hypot(dx, dy) + 0.5, 0, 1) - fv) ** 2)
                     .sum())

    p = [cx, cy, 1.0]
    for step in (0.2, 0.05, 0.01):
        improved = True
        while improved:
            improved = False
            for i in range(3):
                for sgn in (-1, 1):
                    q = list(p)
                    q[i] += sgn * (step if i < 2 else step / r)
                    if sse_rse(q) < sse_rse(p):
                        p, improved = q, True
    out["rse_fit_params"] = [round(v, 4) for v in p]
    out["rse_fit"] = errs_of(rse.coverage(shape, rx, ry, p[0], p[1], p[2]))
    ys, xs = np.nonzero(f > 0.5)
    ex_l, ex_r = xs.min() + left, xs.max() + left + 1
    ex_t, ex_b = ys.min() + top, ys.max() + top + 1
    out["extents_circle"] = [(ex_l + ex_r) / 2, (ex_t + ex_b) / 2,
                             ((ex_r - ex_l) + (ex_b - ex_t)) / 4]
    out["extents"] = errs(*out["extents_circle"])

    part = f[ring]
    part = part[(part > 0.03) & (part < 0.97)]
    levels = np.unique(np.round(part * 64) / 64)
    near_q = np.min(np.abs(part[:, None] - QUARTERS[None, :]), axis=1) <= 0.04
    out["partial_px"] = int(len(part))
    out["distinct_levels_1_64"] = int(len(levels))
    out["share_near_quarters"] = float(near_q.mean()) if len(part) else None
    hist = np.histogram(part, bins=np.linspace(0, 1, 21))[0]
    out["hist_0.05"] = hist.tolist()
    return out, (left, top, size)


def main():
    shot, cells_path, outdir = sys.argv[1:4]
    label = sys.argv[4] if len(sys.argv) > 4 else Path(shot).stem
    outdir = Path(outdir)
    outdir.mkdir(parents=True, exist_ok=True)
    img = np.asarray(Image.open(shot).convert("RGB"))
    cells = json.loads(Path(cells_path).read_text())["cells"]
    results = {}
    for cid, (x, y, w) in sorted(cells.items()):
        res, (l, t, s) = score(img, x, y, w)
        results[cid] = res
        Image.fromarray(img[t:t + s, l:l + s]).resize(
            (s * 4, s * 4), Image.NEAREST).save(outdir / f"{label}_{cid}_x4.png")
    (outdir / f"{label}_results.json").write_text(json.dumps(results, indent=1))
    cols = ["layout", "extents", "fit", "rse", "rse_fit"]
    print(f"{'cell':22} {'n':>4} " + " ".join(f"{c + ' mean/max':>17}" for c in cols)
          + f" {'levels':>6} {'nearQ':>6}")
    for cid, r in sorted(results.items()):
        nq = r["share_near_quarters"]
        print(f"{cid:22} {r['layout']['n']:4d} "
              + " ".join(f"{r[c]['mean']:8.3f}/{r[c]['max']:.3f}" for c in cols)
              + f" {r['distinct_levels_1_64']:6d} "
              f"{str(nq if nq is None else round(nq, 2)):>6}")


if __name__ == "__main__":
    main()
