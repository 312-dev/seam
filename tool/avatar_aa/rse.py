"""The outline Impeller draws for a uniform RoundedSuperellipseBorder.

A port of impeller/geometry/round_superellipse_param.cc (Flutter 3.47.9,
engine 89c39edfdfae): ComputeNAndXj, ComputeOctant, SuperellipseArcPoints,
SuperellipseBezierFactors and CircularArcPoints, for a square of half side
`a` with corner radius `radius` (all corners equal). It returns the boundary
radius as a function of angle, so coverage can be sampled.

`weights="coded"` reproduces the conic weights exactly as the C++ computes
them; `weights="intended"` applies the normalisation its comment describes
(weight1 = factor1 * sqrt(n), weight2 = factor2 * xJ/a) to both table terms.
"""
import math

import numpy as np

_TABLE = [(2.00000000, 1.13276676), (2.18349805, 1.20311921),
          (2.33888662, 1.28698796), (2.48660575, 1.36351941),
          (2.62226596, 1.44717976), (2.75148990, 1.53385819),
          (3.36298265, 1.98288283), (4.08649929, 2.23811846),
          (4.85481134, 2.47563463), (5.62945551, 2.72948597),
          (6.43023796, 2.98020421)]
_BEZ = [(0.7078, 8.3194), (0.7895, 2.4523), (0.8379, 1.8528), (0.8701, 1.6891),
        (0.8932, 1.5806), (0.9107, 1.5043), (0.9244, 1.4470), (0.9355, 1.4037),
        (0.9448, 1.3701), (0.9526, 1.3431), (0.9594, 1.3212), (0.9653, 1.3032),
        (0.9705, 1.2880)]
GAP = 0.29289321881


def _n_and_xj(ratio):
    if ratio > 5.0:
        n = 1.559599389 * (ratio - 5) + _TABLE[-1][0]
        k = 0.522807185 * (ratio - 5) + _TABLE[-1][1]
        return n, 1 - 1 / k
    ratio = min(max(ratio, 2.0), 5.0)
    steps = (ratio - 2) * 10 if ratio < 2.5 else (ratio - 2.5) * 2 + 5
    left = min(max(int(math.floor(steps)), 0), len(_TABLE) - 2)
    fr = steps - left
    n = (1 - fr) * _TABLE[left][0] + fr * _TABLE[left + 1][0]
    k = (1 - fr) * _TABLE[left][1] + fr * _TABLE[left + 1][1]
    return n, 1 - 1 / k


def _bez(n, xj_a, yj_a, weights):
    steps = min(max(n - 2, 0), len(_BEZ) - 1)
    left = min(max(int(math.floor(steps)), 0), len(_BEZ) - 2)
    fr = steps - left
    f1a, f2a = _BEZ[left]
    f1b, f2b = _BEZ[left + 1]
    if weights == "coded":
        w1 = (1 - fr) * f1a + fr * f1b * math.sqrt(n)
        w2 = (1 - fr) * f2a + fr * f2b * xj_a
    else:
        w1 = ((1 - fr) * f1a + fr * f1b) * math.sqrt(n)
        w2 = ((1 - fr) * f2a + fr * f2b) * xj_a
    p = math.sqrt(n)
    yh_a = (p + yj_a) / (p + 1)
    return w1, w2, yh_a


def _intersection(p1, k1, p2, k2):
    if abs(k1 - k2) < 1e-3:
        return (p1 + p2) / 2
    x = (k1 * p1[0] - k2 * p2[0] + p2[1] - p1[1]) / (k1 - k2)
    return np.array([x, k1 * (x - p1[0]) + p1[1]])


def _conic(p0, c, p2, w, t):
    t = t[:, None]
    num = (1 - t) ** 2 * p0 + 2 * w * t * (1 - t) * c + t ** 2 * p2
    den = (1 - t) ** 2 + 2 * w * t * (1 - t) + t ** 2
    return num / den


def _cubic(p0, p1, p2, p3, t):
    t = t[:, None]
    return ((1 - t) ** 3 * p0 + 3 * (1 - t) ** 2 * t * p1
            + 3 * (1 - t) * t ** 2 * p2 + t ** 3 * p3)


def _conic_subdivisions(p0, p1, p2, w, precision=4.0):
    # ComputeConicSubdivisions (wangs_formula.cc), coordinates in device px.
    pts = np.array([p0, p1, p2])
    c = 0.5 * (pts.min(axis=0) + pts.max(axis=0))
    p0, p1, p2 = p0 - c, p1 - c, p2 - c
    max_len = math.sqrt(max(p0 @ p0, p1 @ p1, p2 @ p2))
    dp = -2 * w * p1 + p0 + p2
    dw = abs(-2 * w + 2)
    k = precision
    rp_minus_1 = max(0.0, max_len * k - 1)
    numer = math.sqrt(dp @ dp) * k + rp_minus_1 * dw
    denom = 4 * min(w, 1.0)
    return math.ceil(math.sqrt(numer / denom))


def _cubic_subdivisions(p0, p1, p2, p3, precision=4.0):
    k = 0.75 * precision
    a = p0 - 2 * p1 + p2
    b = p1 - 2 * p2 + p3
    return math.ceil(math.sqrt(k * math.sqrt(max(a @ a, b @ b))))


def octant_points(a, radius, weights="coded", samples=4000, flatten=False):
    """Points of the first octant, from A=(0, a) to M on the x=y line,
    with y pointing away from the centre (the C++ octant space).

    With flatten=True, a and radius are in device pixels and the points are
    the polygon vertices PathFillWriter emits (path_tessellator.cc: each
    curve cut into ceil(Wang's formula) equal parameter steps, precision 4,
    so chords stay within 1/4 px of the curve)."""
    ratio = a * 2 / radius
    g = GAP * radius
    n, xj_a = _n_and_xj(ratio)
    xj = xj_a * a
    yj = (1 - xj_a ** n) ** (1 / n) * a
    tan_phi = (xj / yj) ** (n - 1)
    d = (xj - tan_phi * yj) / (1 - tan_phi)
    R = (a - d - g) * math.sqrt(2)
    M = np.array([a - g, a - g])
    J = np.array([xj, yj])
    # FindCircleCenter(J, M, R)
    ab = M - J
    m = (J + M) / 2
    cm = np.array([-ab[1], ab[0]])
    dam = np.linalg.norm(ab) / 2
    dcm = math.sqrt(R * R - dam * dam)
    C = m - dcm * cm / np.linalg.norm(cm)
    sv = J - C
    ev = M - C
    ang = math.atan2(sv[0] * ev[1] - sv[1] * ev[0], sv @ ev)
    max_angle = abs(ang)

    w1, w2, yh_a = _bez(n, xj / a, yj / a, weights)
    H = np.array([(1 - yh_a ** n) ** (1 / n) * a, yh_a * a])
    A = np.array([0.0, a])
    kA = 0.0
    kJ = -((J[0] / J[1]) ** (n - 1))
    kH = -((H[0] / H[1]) ** (n - 1))
    c1 = _intersection(A, kA, H, kH)
    c2 = _intersection(H, kH, J, kJ)

    # CircularArcPoints: start at J, rotate by -max_angle to the end.
    ca, sa = math.cos(-max_angle), math.sin(-max_angle)
    ev = np.array([sv[0] * ca - sv[1] * sa, sv[0] * sa + sv[1] * ca])
    end = C + ev
    st = np.array([sv[1], -sv[0]]) / np.linalg.norm(sv)
    et = np.array([-ev[1], ev[0]]) / np.linalg.norm(ev)
    bf = math.tan(max_angle / 4) * 4 / 3
    rad = np.linalg.norm(sv)
    k1, k2 = J + st * bf * rad, end + et * bf * rad
    if flatten:
        n1 = _conic_subdivisions(A, c1, H, w1)
        n2 = _conic_subdivisions(H, c2, J, w2)
        n3 = _cubic_subdivisions(J, k1, k2, end)
        pts = np.vstack([
            A[None, :],
            _conic(A, c1, H, w1, np.arange(1, n1 + 1) / n1),
            _conic(H, c2, J, w2, np.arange(1, n2 + 1) / n2),
            _cubic(J, k1, k2, end, np.arange(1, n3 + 1) / n3),
        ])
    else:
        n1 = n2 = n3 = None
        t = np.linspace(0, 1, samples)
        pts = np.vstack([
            _conic(A, c1, H, w1, t),
            _conic(H, c2, J, w2, t),
            _cubic(J, k1, k2, end, t),
        ])
    info = {"segments": [n1, n2, n3],"n": n, "w1": w1, "w2": w2, "J": J.tolist(), "H": H.tolist(),
            "M": M.tolist(), "arc_end": end.tolist(), "R": R,
            "circle_center": C.tolist()}
    return pts, info


class RseShape:
    """Boundary radius by angle for the whole, 8-fold symmetric, shape."""

    def __init__(self, a, radius, weights="coded", flatten=False):
        pts, self.info = octant_points(a, radius, weights, flatten=flatten)
        self.flatten = flatten
        # Octant angle measured from the +y axis towards +x: 0 .. pi/4.
        th = np.arctan2(pts[:, 0], pts[:, 1])
        rho = np.hypot(pts[:, 0], pts[:, 1])
        keep = th <= math.pi / 4 + 1e-9
        order = np.argsort(th[keep])
        self.th = th[keep][order]
        self.rho = rho[keep][order]
        self.a = a

    def boundary(self, phi):
        """Boundary radius at angle phi (any angle, radians)."""
        q = np.mod(phi, math.pi / 2)
        q = np.where(q > math.pi / 4, math.pi / 2 - q, q)
        if not self.flatten:
            return np.interp(q, self.th, self.rho)
        # Exact distance to the chord that the ray at angle q crosses.
        i = np.clip(np.searchsorted(self.th, q) - 1, 0, len(self.th) - 2)
        x0 = self.rho[i] * np.sin(self.th[i])
        y0 = self.rho[i] * np.cos(self.th[i])
        x1 = self.rho[i + 1] * np.sin(self.th[i + 1])
        y1 = self.rho[i + 1] * np.cos(self.th[i + 1])
        ux, uy = np.sin(q), np.cos(q)
        return (x0 * y1 - y0 * x1) / (ux * (y1 - y0) - uy * (x1 - x0))


def coverage(shape, xs, ys, cx, cy, scale=1.0, n=16):
    offs = (np.arange(n) + 0.5) / n
    sx = xs[:, None, None] + offs[None, None, :] - cx
    sy = ys[:, None, None] + offs[None, :, None] - cy
    phi = np.arctan2(sy, sx)
    r = np.hypot(sx, sy)
    inside = r <= shape.boundary(phi) * scale
    return inside.reshape(len(xs), -1).mean(axis=1)


if __name__ == "__main__":
    import sys
    a = float(sys.argv[1]) if len(sys.argv) > 1 else 63.0
    for w, fl in (("coded", False), ("intended", False), ("coded", True)):
        s = RseShape(a, a, w, flatten=fl)
        q = np.linspace(0, math.pi / 4, 20001)
        dev = s.boundary(q) - a
        print(f"half side {a} px, weights {w}, flattened {fl} "
              f"(segments per octant {s.info['segments']}): "
              f"w1={s.info['w1']:.4f} w2={s.info['w2']:.4f} "
              f"boundary minus circle: min {dev.min():+.3f} px "
              f"max {dev.max():+.3f} px, mean {dev.mean():+.3f} px")
