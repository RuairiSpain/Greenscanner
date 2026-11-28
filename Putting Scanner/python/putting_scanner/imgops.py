"""Small image operations on numpy arrays (no OpenCV/SciPy dependency)."""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np


def window_sum(a: np.ndarray, k: int) -> np.ndarray:
    """Sum over a k x k window centred on every pixel (k odd), zero padded."""
    r = k // 2
    h, w = a.shape
    p = np.pad(a.astype(np.int32), r, mode="constant")
    c = p.cumsum(0).cumsum(1)
    c = np.pad(c, ((1, 0), (1, 0)))
    return c[k:k + h, k:k + w] - c[:h, k:k + w] - c[k:k + h, :w] + c[:h, :w]


def erode(mask: np.ndarray, k: int) -> np.ndarray:
    return window_sum(mask, k) == k * k


def dilate(mask: np.ndarray, k: int) -> np.ndarray:
    return window_sum(mask, k) > 0


def opening(mask: np.ndarray, k: int) -> np.ndarray:
    return dilate(erode(mask, k), k)


def closing(mask: np.ndarray, k: int) -> np.ndarray:
    return erode(dilate(mask, k), k)


def odd(n: float, minimum: int = 3) -> int:
    k = int(round(n))
    if k % 2 == 0:
        k += 1
    return max(k, minimum)


@dataclass
class Blob:
    xs: np.ndarray
    ys: np.ndarray

    @property
    def area(self) -> int:
        return int(self.xs.size)

    @property
    def cx(self) -> float:
        return float(self.xs.mean())

    @property
    def cy(self) -> float:
        return float(self.ys.mean())

    @property
    def bbox(self) -> tuple[int, int, int, int]:
        return int(self.xs.min()), int(self.ys.min()), int(self.xs.max()), int(self.ys.max())

    def fill_and_aspect(self) -> tuple[float, float]:
        x0, y0, x1, y1 = self.bbox
        bw, bh = x1 - x0 + 1, y1 - y0 + 1
        return self.area / float(bw * bh), bw / float(bh)

    def covariance(self) -> np.ndarray:
        return np.cov(np.stack([self.xs, self.ys]).astype(float)) if self.area > 2 else np.eye(2)


_NBR = ((-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1))


def label_blobs(mask: np.ndarray, min_area: int = 1) -> list[Blob]:
    """8-connected components of a boolean mask."""
    h, w = mask.shape
    remaining = set(np.flatnonzero(mask.ravel()).tolist())
    blobs: list[Blob] = []
    while remaining:
        seed = remaining.pop()
        stack = [seed]
        members = [seed]
        while stack:
            p = stack.pop()
            y, x = divmod(p, w)
            for dy, dx in _NBR:
                ny, nx = y + dy, x + dx
                if 0 <= ny < h and 0 <= nx < w:
                    q = ny * w + nx
                    if q in remaining:
                        remaining.remove(q)
                        stack.append(q)
                        members.append(q)
        if len(members) >= min_area:
            ys, xs = np.divmod(np.array(members), w)
            blobs.append(Blob(xs=xs, ys=ys))
    return blobs


def disk_mask(shape: tuple[int, int], cx: float, cy: float, radius: float) -> np.ndarray:
    h, w = shape
    y0, y1 = max(0, int(cy - radius) - 1), min(h, int(cy + radius) + 2)
    x0, x1 = max(0, int(cx - radius) - 1), min(w, int(cx + radius) + 2)
    out = np.zeros(shape, dtype=bool)
    if y0 >= y1 or x0 >= x1:
        return out
    yy, xx = np.mgrid[y0:y1, x0:x1]
    out[y0:y1, x0:x1] = (xx - cx) ** 2 + (yy - cy) ** 2 <= radius ** 2
    return out


def long_axis_angle(blob: Blob) -> tuple[float, float]:
    """Return (angle in radians in [0, pi), elongation ratio) of the blob's long axis.

    Uses second moments when the blob is clearly elongated, otherwise the
    minimum-area bounding rectangle (stable for squarish mallet heads).
    """
    cov = blob.covariance()
    evals = np.sort(np.linalg.eigvalsh(cov))[::-1]
    ratio = float(np.sqrt(evals[0] / max(evals[1], 1e-9)))
    if ratio > 1.4:
        ang = 0.5 * np.arctan2(2 * cov[0, 1], cov[0, 0] - cov[1, 1])
        return float(ang % np.pi), ratio
    pts = np.stack([blob.xs, blob.ys], axis=1).astype(float)
    pts -= pts.mean(0)
    best = (np.inf, 0.0, 0.0, 0.0)
    for step, lo, hi in ((1.0, 0.0, 90.0),):
        for deg in np.arange(lo, hi, step):
            a = np.deg2rad(deg)
            p1 = pts @ np.array([np.cos(a), np.sin(a)])
            p2 = pts @ np.array([-np.sin(a), np.cos(a)])
            w1, w2 = np.ptp(p1), np.ptp(p2)
            if w1 * w2 < best[0]:
                best = (w1 * w2, a, w1, w2)
    _, a, w1, w2 = best
    ang = a if w1 >= w2 else a + np.pi / 2
    return float(ang % np.pi), ratio
