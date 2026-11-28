"""Ball and putter-head detection on top-down grayscale frames."""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np

from .imgops import Blob, closing, disk_mask, dilate, label_blobs, long_axis_angle, odd, opening


@dataclass
class Ball:
    x: float
    y: float
    r: float
    level: float       # brightness of the ball
    mat_level: float   # brightness of the surrounding mat


def estimate_background(frames: np.ndarray, samples: int = 48) -> np.ndarray:
    idx = np.unique(np.linspace(0, len(frames) - 1, min(samples, len(frames))).astype(int))
    return np.median(frames[idx], axis=0).astype(np.float32)


def _ball_like(blob: Blob) -> float:
    """Lower is rounder. Returns inf if clearly not a disk."""
    if blob.area < 12:
        return np.inf
    fill, aspect = blob.fill_and_aspect()
    ev = np.sort(np.linalg.eigvalsh(blob.covariance()))[::-1]
    iso = float(np.sqrt(ev[0] / max(ev[1], 1e-9)))
    if not (0.62 <= fill <= 0.92 and 0.7 <= aspect <= 1.43 and iso < 1.35):
        return np.inf
    return abs(fill - 0.785) + abs(aspect - 1.0) + (iso - 1.0)


def detect_ball(img: np.ndarray) -> Ball | None:
    """Find the resting ball: the brightest compact, round blob."""
    mat = float(np.median(img))
    hi = float(np.percentile(img, 99.95))
    if hi - mat < 25:
        return None
    best: tuple[float, Blob] | None = None
    # Try from the brightest level down so a ball touching a similarly bright head is still isolated.
    for frac in (0.8, 0.65, 0.5):
        thr = mat + frac * (hi - mat)
        for blob in label_blobs(img > thr, min_area=12):
            score = _ball_like(blob)
            if np.isfinite(score) and (best is None or score - 1e-4 * blob.area < best[0] - 1e-4 * best[1].area):
                best = (score, blob)
        if best is not None:
            break
    if best is None:
        return None
    blob = best[1]
    r0 = float(np.sqrt(blob.area / np.pi))
    cx, cy = blob.cx, blob.cy
    # Refine with a half-maximum threshold between ball and local mat level.
    h, w = img.shape
    yy, xx = np.mgrid[0:h, 0:w]
    d = np.hypot(xx - cx, yy - cy)
    ball_level = float(np.median(img[d < 0.6 * r0]))
    ring = img[(d > 1.8 * r0) & (d < 3.0 * r0)]
    mat_local = float(np.median(ring)) if ring.size else mat
    thr = mat_local + 0.65 * (ball_level - mat_local)
    near = (d < 2.0 * r0) & (img > thr)
    refined = [b for b in label_blobs(near, min_area=12) if np.hypot(b.cx - cx, b.cy - cy) < r0]
    if refined:
        blob = max(refined, key=lambda b: b.area)
        cx, cy = blob.cx, blob.cy
        r0 = float(np.sqrt(blob.area / np.pi))
    return Ball(x=cx, y=cy, r=r0, level=ball_level, mat_level=mat_local)


def paint_out_ball(bg: np.ndarray, ball: Ball) -> np.ndarray:
    """Replace the ball in the background image with the local mat level."""
    out = bg.copy()
    out[disk_mask(bg.shape, ball.x, ball.y, 1.5 * ball.r)] = ball.mat_level
    return out


@dataclass
class BallTrack:
    """Ball detections per frame plus the launch fit."""
    positions: list[tuple[float, float] | None]
    first_moved: int | None = None
    impact_time_s: float | None = None
    velocity_px_s: tuple[float, float] | None = None   # image axes, px per second
    fit_points: int = 0                # detections used in the launch fit
    fit_rms_px: float = 0.0            # scatter of those detections around the fitted line
    warnings: list[str] | None = None


def track_ball(frames: np.ndarray, times: np.ndarray, bg_noball: np.ndarray, ball: Ball,
               axis_angle_rad: float) -> BallTrack:
    n = len(frames)
    positions: list[tuple[float, float] | None] = [None] * n
    warnings: list[str] = []
    # Absolute brightness test: the ball stays a full disk when it rolls over white mat markings, and the
    # opening below removes thin markings. A threshold near the ball level rejects a duller putter head.
    thr = ball.mat_level + 0.7 * (ball.level - ball.mat_level)
    area0 = np.pi * ball.r ** 2
    rest = np.array([ball.x, ball.y])
    axis = np.array([np.cos(axis_angle_rad), np.sin(axis_angle_rad)])
    moved_at: int | None = None
    prev: np.ndarray | None = None
    prev_t = 0.0
    vel = np.zeros(2)
    k_open = odd(0.4 * 2 * ball.r, 3)
    for i in range(n):
        m = opening(frames[i] > thr, k_open)
        cands = []
        for b in label_blobs(m, min_area=int(0.4 * area0)):
            if b.area > 1.7 * area0:
                continue
            fill, aspect = b.fill_and_aspect()
            if fill < 0.6 or not (0.6 <= aspect <= 1.65):
                continue
            cands.append(np.array([b.cx, b.cy]))
        if moved_at is None:
            best = None
            for c in cands:
                dist = float(np.linalg.norm(c - rest))
                if dist < 0.2 * ball.r:
                    positions[i] = (c[0], c[1])
                    best = None
                    break
                rel = (c - rest) / max(dist, 1e-9)
                along = abs(float(rel @ axis))
                if dist > 0.25 * ball.r and along > np.cos(np.deg2rad(40)):
                    if best is None or dist < best[0]:
                        best = (dist, c)
            if positions[i] is None and best is not None:
                moved_at = i
                positions[i] = (best[1][0], best[1][1])
                prev, prev_t = best[1], times[i]
        else:
            assert prev is not None
            dt = times[i] - prev_t
            pred = prev + vel * dt
            gate = max(3.0 * ball.r, 1.5 * np.linalg.norm(vel) * dt)
            best = None
            for c in cands:
                dist = float(np.linalg.norm(c - pred))
                if dist < gate and (best is None or dist < best[0]):
                    best = (dist, c)
            if best is not None:
                positions[i] = (best[1][0], best[1][1])
                if i > moved_at:
                    vel = (best[1] - prev) / max(dt, 1e-6)
                prev, prev_t = best[1], times[i]
    track = BallTrack(positions=positions, first_moved=moved_at, warnings=warnings)
    if moved_at is None:
        warnings.append("ball launch not detected; impact timing and ball metrics unavailable")
        return track
    # Launch fit over the first few detections after the ball starts moving.
    pts = [(i, positions[i]) for i in range(moved_at, n) if positions[i] is not None]
    pts = [(i, p) for i, p in pts if times[i] - times[moved_at] <= 0.12][:30]
    if len(pts) < 3:
        warnings.append("ball seen in fewer than 3 frames after launch; ball speed and direction are approximate")
        pts = [(i, positions[i]) for i in range(moved_at, n) if positions[i] is not None][:3]
    if len(pts) >= 2:
        t = np.array([times[i] for i, _ in pts])
        xy = np.array([p for _, p in pts])
        tc = t - t.mean()
        denom = float((tc ** 2).sum())
        if denom > 0:
            v = (tc[:, None] * (xy - xy.mean(0))).sum(0) / denom
            track.velocity_px_s = (float(v[0]), float(v[1]))
            track.fit_points = len(pts)
            fitted = xy.mean(0) + np.outer(tc, v)
            track.fit_rms_px = float(np.sqrt(np.mean(np.sum((xy - fitted) ** 2, axis=1))))
            speed = float(np.linalg.norm(v))
            # Intersect the fitted ball line with the rest position to get the impact time.
            if speed > 1e-6:
                u = v / speed
                s = (xy - rest) @ u                       # distance travelled at each detection
                coef = np.polyfit(t, s, 1)
                if coef[0] > 0:
                    track.impact_time_s = float(-coef[1] / coef[0])
    if track.impact_time_s is None:
        track.impact_time_s = float(times[moved_at] - 0.5 * np.median(np.diff(times)))
        warnings.append("impact time estimated to within one frame")
    return track


@dataclass
class HeadObs:
    cx: float
    cy: float
    axis_rad: float          # long axis of the head, [0, pi)
    elong: float
    fc_x: float              # face centre (centre of the head along its long axis)
    fc_y: float
    shaft_proj: float | None  # shaft direction projected on the long axis (sign tells the heel side)
    area: int


def track_head(frames: np.ndarray, bg_noball: np.ndarray, ball: Ball, ball_positions: list,
               first_moved: int | None, px_per_in: float, diff_threshold: float | None = None,
               min_thickness_in: float = 0.7) -> list[HeadObs | None]:
    n, h, w = frames.shape
    mad = float(np.median(np.abs(np.concatenate([(f - bg_noball).ravel()[::97] for f in frames[:: max(1, n // 12)]]))))
    sigma = 1.4826 * mad
    thr = diff_threshold if diff_threshold is not None else max(10.0, 6.0 * sigma)
    k = odd(min_thickness_in * px_per_in, 3)
    margin = 1.5   # px beyond the ball edge that is cut out of the head mask
    min_area = max(30, int(0.8 * np.pi * ball.r ** 2))
    out: list[HeadObs | None] = []
    prev: HeadObs | None = None
    for i in range(n):
        fg = np.abs(frames[i] - bg_noball) > thr
        # Closing first: where the head passes over markings of similar brightness, small holes would
        # otherwise make the opening shred the outline.
        fg = closing(fg, 5)
        core = opening(fg, k)
        bp = ball_positions[i]
        # Before launch the ball sits at its rest spot; afterwards only its current position is excluded,
        # so the follow-through can pass over the spot where the ball used to be.
        at_rest = first_moved is None or i < first_moved
        removed = disk_mask((h, w), ball.x, ball.y, ball.r + margin) if at_rest else np.zeros((h, w), dtype=bool)
        if bp is not None:
            removed |= disk_mask((h, w), bp[0], bp[1], ball.r + margin)
        core &= ~removed
        blobs = label_blobs(core, min_area=min_area)
        if not blobs:
            out.append(None)
            continue
        blob = max(blobs, key=lambda b: b.area)
        if prev is not None:
            big = [b for b in blobs if b.area >= 0.7 * blob.area]
            blob = min(big, key=lambda b: np.hypot(b.cx - prev.cx, b.cy - prev.cy))
        ang, elong = long_axis_angle(blob)
        a = np.array([np.cos(ang), np.sin(ang)])
        pts = np.stack([blob.xs, blob.ys], 1).astype(float)
        cen = np.array([blob.cx, blob.cy])
        proj = (pts - cen) @ a
        mid = 0.5 * (np.percentile(proj, 2) + np.percentile(proj, 98))
        fc = cen + mid * a
        # Shaft: foreground pixels outside the dilated head, within reach of the head.
        ring = fg & ~dilate(core, k + 4)
        ring &= ~disk_mask((h, w), ball.x, ball.y, 1.6 * ball.r)
        if bp is not None:
            ring &= ~disk_mask((h, w), bp[0], bp[1], 1.8 * ball.r)
        shaft_proj = None
        y0, y1 = max(0, int(cen[1] - 9 * px_per_in)), min(h, int(cen[1] + 9 * px_per_in) + 1)
        x0, x1 = max(0, int(cen[0] - 9 * px_per_in)), min(w, int(cen[0] + 9 * px_per_in) + 1)
        sy, sx = np.nonzero(ring[y0:y1, x0:x1])
        if sy.size > 12:
            sv = np.array([sx.mean() + x0, sy.mean() + y0]) - cen
            if np.linalg.norm(sv) > 1.5 * px_per_in:
                shaft_proj = float(sv @ a)
        obs = HeadObs(cx=blob.cx, cy=blob.cy, axis_rad=ang, elong=elong, fc_x=float(fc[0]), fc_y=float(fc[1]),
                      shaft_proj=shaft_proj, area=blob.area)
        out.append(obs)
        prev = obs
    return out
