"""Stroke analysis pipeline: grayscale frames in, StrokeResult out."""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np

from .detect import Ball, detect_ball, estimate_background, paint_out_ball, track_ball, track_head
from .models import IN_PER_S_TO_MPH, MM_PER_IN, StrokeResult, StrokeSeries

BALL_DIAMETER_IN = 1.68


@dataclass
class AnalysisConfig:
    fps: float
    target_angle_deg: float = 0.0        # direction of the target line in the image (x right, y down), mod 180
    ball_diameter_in: float = BALL_DIAMETER_IN
    ball: tuple[float, float, float] | None = None   # (x, y, radius) px, overrides detection
    px_per_in: float | None = None       # overrides the ball-size scale
    background: np.ndarray | None = None  # image of the mat without the putter
    diff_threshold: float | None = None
    min_head_thickness_in: float = 0.7
    right_handed: bool = True


def local_fit(t: np.ndarray, y: np.ndarray, tc: float, half_s: float, order: int = 2) -> tuple[float, float]:
    """Polynomial fit around tc. Returns (value, derivative) at tc, or NaNs."""
    m = np.isfinite(y) & (np.abs(t - tc) <= half_s)
    if m.sum() < order + 1:
        return np.nan, np.nan
    coef = np.polyfit(t[m] - tc, y[m], order)
    return float(coef[-1]), float(coef[-2])


def _unwrap_axis(angles: np.ndarray) -> np.ndarray:
    """Unwrap angles that are only defined modulo pi."""
    out = angles.copy()
    ok = np.isfinite(out)
    out[ok] = np.unwrap(2 * out[ok]) / 2
    return out


def analyze_frames(frames: np.ndarray, cfg: AnalysisConfig) -> StrokeResult:
    frames = np.asarray(frames, dtype=np.float32)
    n = len(frames)
    times = np.arange(n) / cfg.fps
    warnings: list[str] = []
    result = StrokeResult(fps=cfg.fps, px_per_in=float("nan"), warnings=warnings)
    if n < 8:
        warnings.append("clip too short to analyse")
        return result
    if cfg.fps < 50:
        warnings.append(f"{cfg.fps:.0f} fps is low; use 120 or 240 fps slow-motion for reliable impact timing")

    # --- ball and scale -----------------------------------------------------------------
    pre = np.median(frames[: min(5, n)], axis=0)
    if cfg.ball is not None:
        x, y, r = cfg.ball
        mat = float(np.median(pre))
        yy, xx = np.mgrid[0:pre.shape[0], 0:pre.shape[1]]
        d = np.hypot(xx - x, yy - y)
        ball = Ball(x, y, r, float(np.median(pre[d < 0.6 * r])), float(np.median(pre[(d > 1.8 * r) & (d < 3 * r)])) if r else mat)
    else:
        ball = detect_ball(pre)
    if ball is None:
        warnings.append("could not find the ball; tap it or pass ball=(x, y, radius)")
        return result
    ppi = cfg.px_per_in if cfg.px_per_in else 2 * ball.r / cfg.ball_diameter_in
    result.px_per_in = ppi

    bg = cfg.background.astype(np.float32) if cfg.background is not None else estimate_background(frames)
    bg_noball = paint_out_ball(bg, ball)

    # --- tracking ----------------------------------------------------------------------
    theta0 = np.deg2rad(cfg.target_angle_deg)
    btrack = track_ball(frames, times, bg_noball, ball, theta0)
    warnings.extend(btrack.warnings or [])
    heads = track_head(frames, bg_noball, ball, btrack.positions, btrack.first_moved, ppi, cfg.diff_threshold, cfg.min_head_thickness_in)
    found = np.array([h is not None for h in heads])
    if found.sum() < 6:
        warnings.append("putter head not found; check lighting/contrast or supply a background frame without the putter")
        return result
    if found.mean() < 0.5:
        warnings.append("putter head lost in many frames")

    cx = np.array([h.cx if h else np.nan for h in heads])
    cy = np.array([h.cy if h else np.nan for h in heads])
    fcx = np.array([h.fc_x if h else np.nan for h in heads])
    fcy = np.array([h.fc_y if h else np.nan for h in heads])
    axis = _unwrap_axis(np.array([h.axis_rad if h else np.nan for h in heads]))

    # --- stroke frame: u = toward target, v = golfer's right ---------------------------
    if btrack.velocity_px_s is not None:
        bv = np.array(btrack.velocity_px_s)
        u0 = np.array([np.cos(theta0), np.sin(theta0)])
        sign = 1.0 if bv @ u0 >= 0 else -1.0
    else:
        # No launch: use the direction of the fastest head movement as forward.
        vx = np.gradient(np.nan_to_num(cx, nan=np.nanmean(cx)), times)
        vy = np.gradient(np.nan_to_num(cy, nan=np.nanmean(cy)), times)
        k = int(np.argmax(np.hypot(vx, vy)))
        u0 = np.array([np.cos(theta0), np.sin(theta0)])
        sign = 1.0 if (vx[k] * u0[0] + vy[k] * u0[1]) >= 0 else -1.0
    th = theta0 + (0.0 if sign > 0 else np.pi)
    U = np.array([np.cos(th), np.sin(th)])
    V = np.array([-np.sin(th), np.cos(th)])

    # --- impact time -------------------------------------------------------------------
    half_frames = 3 if cfg.fps >= 90 else 2
    half_s = (half_frames + 0.5) / cfg.fps
    if btrack.impact_time_s is not None:
        t_i = btrack.impact_time_s
    else:
        sp = np.array([np.hypot(*[local_fit(times, a, t, half_s)[1] for a in (cx, cy)]) for t in times])
        t_i = float(times[int(np.nanargmax(sp))])
        warnings.append("no ball launch; impact assumed at peak putter speed")
    result.impact_time_s = t_i

    # --- series ------------------------------------------------------------------------
    along = np.full(n, np.nan)
    lateral = np.full(n, np.nan)
    speed = np.full(n, np.nan)
    vu = np.full(n, np.nan)
    for j, t in enumerate(times):
        if not found[j]:
            continue
        px, dpx = local_fit(times, cx, t, half_s)
        py, dpy = local_fit(times, cy, t, half_s)
        if np.isnan(px) or np.isnan(py):
            continue
        along[j] = px * U[0] + py * U[1]
        lateral[j] = px * V[0] + py * V[1]
        speed[j] = np.hypot(dpx, dpy) / ppi
        vu[j] = (dpx * U[0] + dpy * U[1]) / ppi
    # Direction at impact needs a longer window than speed: the lateral velocity is small, and the centroid of the
    # head outline has a systematic error of about a degree when the window is only a few frames wide.
    t_top = _transition_time(times, vu, t_i)
    path_half_s = 0.2 if t_top is None else float(np.clip(0.8 * (t_i - t_top), 0.06, 0.2))
    path_half_s = max(path_half_s, (half_frames + 0.5) / cfg.fps)
    pxi, _ = local_fit(times, cx, t_i, path_half_s, order=3)
    pyi, _ = local_fit(times, cy, t_i, path_half_s, order=3)
    _, vxi_dir = local_fit(times, cx, t_i, path_half_s, order=3)
    _, vyi_dir = local_fit(times, cy, t_i, path_half_s, order=3)
    _, vxi = local_fit(times, cx, t_i, half_s, order=2)
    _, vyi = local_fit(times, cy, t_i, half_s, order=2)
    if np.isnan(vxi) or np.isnan(vyi) or np.isnan(vxi_dir) or np.isnan(vyi_dir):
        warnings.append("putter head not visible around impact")
        return result
    v_dir = np.array([vxi_dir, vyi_dir])
    p_i = np.array([pxi, pyi])
    v_i = np.array([vxi, vyi])
    result.putter_speed_mph = float(np.hypot(*v_i) / ppi * IN_PER_S_TO_MPH)
    result.path_deg = float(np.degrees(np.arctan2(v_dir @ V, v_dir @ U)))
    along_i = p_i @ U
    along_rel = (along - along_i) / ppi
    lateral_rel = (lateral - p_i @ V) / ppi

    # --- face angle --------------------------------------------------------------------
    # Face normal = long axis rotated 90 degrees, signed to point toward the target.
    face = np.full(n, np.nan)
    for j in range(n):
        if not found[j]:
            continue
        a = np.array([np.cos(axis[j]), np.sin(axis[j])])
        nrm = np.array([-a[1], a[0]])
        if nrm @ U < 0:
            nrm = -nrm
        face[j] = np.degrees(np.arctan2(nrm @ V, nrm @ U))
    # The normal flips branch when the axis crosses +/-90; unwrap around the median.
    med = np.nanmedian(face)
    face = np.where(np.isfinite(face), (face - med + 180) % 360 - 180 + med, face)
    fi, _ = local_fit(times, face, t_i, path_half_s, order=1)
    result.face_deg = None if np.isnan(fi) else float(fi)
    if t_top is not None and result.face_deg is not None:
        ft, _ = local_fit(times, face, t_top, path_half_s, order=1)
        if not np.isnan(ft):
            result.face_rotation_top_deg = float(ft - result.face_deg)

    # --- ball direction and speed ------------------------------------------------------
    if btrack.velocity_px_s is not None:
        bv = np.array(btrack.velocity_px_s)
        result.ball_dir_deg = float(np.degrees(np.arctan2(bv @ V, bv @ U)))
        result.ball_speed_mph = float(np.hypot(*bv) / ppi * IN_PER_S_TO_MPH)

    # --- strike position ---------------------------------------------------------------
    fcxi, _ = local_fit(times, fcx, t_i, path_half_s, order=2)
    fcyi, _ = local_fit(times, fcy, t_i, path_half_s, order=2)
    ai, _ = local_fit(times, axis, t_i, path_half_s, order=1)
    if not any(np.isnan(v) for v in (fcxi, fcyi, ai)):
        a = np.array([np.cos(ai), np.sin(ai)])
        near = [heads[j].shaft_proj for j in range(n)
                if heads[j] is not None and heads[j].shaft_proj is not None and abs(times[j] - t_i) <= 4.5 / cfg.fps]
        if near:
            # The shaft leaves from the heel, so its projection on the axis points toward the heel.
            heel_dir_sign = np.sign(np.median(near))
            toe = -heel_dir_sign * a
            result.strike_side_known = True
        else:
            toe = a if (a @ V) >= 0 else -a
            toe = toe if cfg.right_handed else -toe
            warnings.append("shaft not visible; toe/heel side of the strike is assumed")
        off_px = (np.array([ball.x, ball.y]) - np.array([fcxi, fcyi])) @ toe
        result.strike_offset_mm = float(off_px / ppi * MM_PER_IN)

    # --- tempo, back and follow-through -----------------------------------------------
    ok = np.isfinite(along_rel)
    pre_idx = np.where(ok & (times <= t_i))[0]
    post_idx = np.where(ok & (times >= t_i))[0]
    if len(pre_idx) >= 3:
        result.back_in = float(max(0.0, -np.nanmin(along_rel[pre_idx])))
    if len(post_idx) >= 3:
        result.follow_in = float(max(0.0, np.nanmax(along_rel[post_idx])))
    if t_top is not None:
        result.tempo_down_s = float(t_i - t_top)
        t_start = _backswing_start(times, vu, t_top)
        if t_start is None:
            warnings.append("start of the backswing is not visible, tempo is not available")
        else:
            result.tempo_back_s = float(t_top - t_start)
        t_end = _follow_end(times, vu, t_i, found)
        if t_end is not None:
            result.tempo_forward_s = float(t_end - t_top)
        else:
            warnings.append("the follow-through is not fully visible, forward time is not available")
    else:
        warnings.append("could not find the top of the backswing")
    if pre_idx.size and np.isfinite(along_rel[pre_idx[0]]) and abs(along_rel[pre_idx[0]]) > 0.8 * (result.back_in or 0) and (result.back_in or 0) > 1:
        warnings.append("putter starts the clip already near the top of the backswing; back length may be short")

    cx_all = np.array([h.cx if h else np.nan for h in heads])
    cy_all = np.array([h.cy if h else np.nan for h in heads])
    result.series = StrokeSeries(
        t=times - t_i, along_in=along_rel, lateral_in=lateral_rel,
        speed_mph=speed * IN_PER_S_TO_MPH, along_speed_mph=vu * IN_PER_S_TO_MPH,
        face_deg=face, tracked=found, x_px=cx_all, y_px=cy_all)
    result.confidence = _confidence(result, cfg, times, t_i, found, btrack)
    return result


def _transition_time(times: np.ndarray, vu: np.ndarray, t_i: float) -> float | None:
    """Last time before impact where the along-line velocity goes from negative to positive."""
    idx = [j for j in range(1, len(times)) if times[j] <= t_i + 1e-9 and np.isfinite(vu[j]) and np.isfinite(vu[j - 1])]
    for j in reversed(idx):
        if vu[j - 1] < 0 <= vu[j]:
            f = -vu[j - 1] / (vu[j] - vu[j - 1])
            return float(times[j - 1] + f * (times[j] - times[j - 1]))
    return None


def _follow_end(times: np.ndarray, vu: np.ndarray, t_i: float, found: np.ndarray, frac: float = 0.08) -> float | None:
    """End of the follow-through: after the forward speed peak, when it falls below frac of that peak.

    None if the head is still moving at the last tracked frame (it left the picture or the clip ended).
    """
    idx = np.where((times >= t_i) & np.isfinite(vu))[0]
    if idx.size < 4:
        return None
    sp = np.abs(vu[idx])
    k = int(np.argmax(sp))
    thr = frac * sp[k]
    for j in range(k + 1, len(idx)):
        if sp[j] < thr:
            t0, t1 = times[idx[j - 1]], times[idx[j]]
            s0, s1 = sp[j - 1], sp[j]
            return float(t0 + (s0 - thr) / (s0 - s1) * (t1 - t0)) if s0 != s1 else float(t1)
    return None


def _backswing_start(times: np.ndarray, vu: np.ndarray, t_top: float, frac: float = 0.08) -> float | None:
    """When the backswing starts: speed first rises above frac of its peak, walking back from the top."""
    idx = np.where((times <= t_top) & np.isfinite(vu))[0]
    if idx.size < 4:
        return None
    sp = np.abs(vu[idx])
    peak = float(sp.max())
    if peak <= 0:
        return None
    thr = frac * peak
    j = len(idx) - 1
    while j >= 0 and sp[j] < thr:      # leave the slow region at the top of the backswing
        j -= 1
    while j >= 0 and sp[j] >= thr:     # descend through the backswing
        j -= 1
    if j < 0:
        return None
    # linear interpolation of the threshold crossing
    t0, t1 = times[idx[j]], times[idx[j + 1]]
    s0, s1 = sp[j], sp[j + 1]
    return float(t0 + (thr - s0) / (s1 - s0) * (t1 - t0)) if s1 != s0 else float(t0)


def _confidence(res: StrokeResult, cfg: AnalysisConfig, times: np.ndarray, t_i: float,
                found: np.ndarray, btrack) -> dict:
    """Heuristic 0..1 trust in each metric. Not a statistical interval: it combines how much of the
    evidence was actually seen (head frames near impact, ball detections, frame rate)."""
    near = np.abs(times - t_i) <= 0.15
    coverage = float(found[near].mean()) if near.any() else 0.0
    fps_factor = float(min(1.0, cfg.fps / 120.0))
    # Ball: needs about 8 detections with sub-pixel scatter.
    pts = min(1.0, btrack.fit_points / 8.0)
    scatter = 1.0 / (1.0 + btrack.fit_rms_px / 1.0)
    ball = pts * scatter if btrack.velocity_px_s is not None else 0.0
    launch = btrack.first_moved is not None
    conf = {
        "impact_time": min(1.0, 0.4 + 0.6 * fps_factor) * (1.0 if launch else 0.4),
        "putter_speed": coverage * (0.6 + 0.4 * fps_factor) * (1.0 if launch else 0.5),
        "path": coverage * (0.5 + 0.5 * fps_factor) * (1.0 if launch else 0.5),
        "face": coverage * (0.7 + 0.3 * fps_factor) * (1.0 if launch else 0.5),
        "ball_dir": ball,
        "ball_speed": ball * (0.6 + 0.4 * fps_factor),
        "strike": coverage * (1.0 if res.strike_side_known else 0.5) * (1.0 if launch else 0.5),
        "tempo": (0.9 if res.tempo_back_s is not None and res.tempo_down_s is not None else 0.0) * (0.5 + 0.5 * fps_factor),
        "tempo_forward": (0.8 if res.tempo_forward_s is not None else 0.0) * (0.5 + 0.5 * fps_factor),
        "length": coverage if res.back_in is not None else 0.0,
    }
    return {k: float(min(1.0, max(0.0, v))) for k, v in conf.items()}
