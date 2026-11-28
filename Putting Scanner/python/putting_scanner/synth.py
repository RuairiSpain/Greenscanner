"""Synthetic top-down putting footage with known ground truth, used for tests and demos."""
from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np

from .models import IN_PER_S_TO_MPH, MM_PER_IN


@dataclass
class StrokeSpec:
    fps: float = 120.0
    width: int = 640
    height: int = 360
    px_per_in: float = 12.0
    forward_deg: float = 0.0          # image direction of the target line (0 = +x, 180 = -x)
    back_in: float = 7.3
    follow_in: float = 9.2
    t_back: float = 0.40              # backswing duration (s)
    t_down: float = 0.56              # top of backswing to impact (s)
    face_deg: float = 1.1             # + aimed right of the target line
    path_deg: float = 1.9             # + travelling right of the target line
    curvature: float = 0.004          # path curvature (1/in)
    face_rotation_deg_per_in: float = 0.15
    strike_offset_in: float = 0.0     # + toward the toe
    smash: float = 1.45
    ball_decel_in_s2: float = 6.0
    noise: float = 2.0
    lead_in_s: float = 0.30
    tail_s: float = 0.10
    impact_phase: float = 0.37        # fractional frame offset of the impact within a frame interval
    head_len_in: float = 4.3
    head_w_in: float = 1.5
    shaft_lean: float = 0.35          # shaft direction toward golfer: (-lean, -1) in (u, v)
    right_handed: bool = True
    seed: int = 7
    ball_xy_frac: tuple[float, float] = (0.40, 0.50)


@dataclass
class Truth:
    impact_time_s: float
    back_in: float
    follow_in: float
    tempo_back_s: float
    tempo_down_s: float
    tempo_forward_s: float
    face_deg: float
    path_deg: float
    ball_dir_deg: float
    putter_speed_mph: float
    ball_speed_mph: float
    strike_offset_mm: float
    face_rotation_top_deg: float
    ball_xy: tuple[float, float]
    px_per_in: float


def _cov(sdf: np.ndarray) -> np.ndarray:
    return np.clip(0.5 - sdf, 0.0, 1.0)


def _rrect_sdf(X, Y, c, a, n, half_a, half_n, rc):
    px, py = X - c[0], Y - c[1]
    la = px * a[0] + py * a[1]
    ln = px * n[0] + py * n[1]
    qx = np.abs(la) - (half_a - rc)
    qy = np.abs(ln) - (half_n - rc)
    return np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) + np.minimum(np.maximum(qx, qy), 0) - rc


def _capsule_sdf(X, Y, p0, p1, r):
    pa = np.stack([X - p0[0], Y - p0[1]], -1)
    ba = np.asarray(p1) - np.asarray(p0)
    h = np.clip((pa @ ba) / (ba @ ba), 0, 1)
    d = pa - h[..., None] * ba
    return np.hypot(d[..., 0], d[..., 1]) - r


def render_stroke(spec: StrokeSpec | None = None) -> tuple[np.ndarray, Truth]:
    spec = spec or StrokeSpec()
    rng = np.random.default_rng(spec.seed)
    ppi = spec.px_per_in
    th = np.deg2rad(spec.forward_deg)
    U = np.array([np.cos(th), np.sin(th)])
    V = np.array([-np.sin(th), np.cos(th)])
    handed = 1.0 if spec.right_handed else -1.0

    B, F = spec.back_in, spec.follow_in
    tau_i = np.arccos(1 - 2 * B / (B + F)) / np.pi
    T = spec.t_down / tau_i
    t0 = spec.lead_in_s
    t1 = t0 + spec.t_back
    t_imp_nominal = t1 + spec.t_down
    t3 = t1 + T
    t_end = t3 + spec.tail_s
    dt = 1.0 / spec.fps
    # Shift the clip so the impact falls between two frames.
    offset = (spec.impact_phase) * dt
    n_frames = int(np.ceil((t_end + offset) / dt))
    times = np.arange(n_frames) * dt - offset

    def s_of(t):
        if t <= t0:
            return 0.0
        if t <= t1:
            x = (t - t0) / spec.t_back
            return -B * (1 - np.cos(np.pi * x)) / 2
        if t <= t3:
            x = (t - t1) / T
            return -B + (B + F) * (1 - np.cos(np.pi * x)) / 2
        return F

    # Geometry in inches, (u, v) frame, with the ball as the origin at impact.
    r_ball = 1.68 / 2
    f_i = spec.face_deg
    phi = np.deg2rad(spec.path_deg)

    def basis(face_deg):
        f = np.deg2rad(face_deg)
        nrm = np.array([np.cos(f), np.sin(f)])
        tow = handed * np.array([-np.sin(f), np.cos(f)])
        return nrm, tow

    nrm_i, toe_i = basis(f_i)
    centroid_i = -spec.strike_offset_in * toe_i - r_ball * nrm_i - (spec.head_w_in / 2) * nrm_i
    d_path = np.array([np.cos(phi), np.sin(phi)])
    d_perp = np.array([-np.sin(phi), np.cos(phi)])

    ball_px = np.array([spec.ball_xy_frac[0] * spec.width, spec.ball_xy_frac[1] * spec.height])

    def to_px(p_uv):
        return ball_px + ppi * (p_uv[0] * U + p_uv[1] * V)

    # Impact time and ball launch (truth).
    t_imp = t_imp_nominal
    ds_dt = (B + F) * np.pi / (2 * T) * np.sin(np.pi * tau_i)
    head_speed = ds_dt * np.sqrt(1 + 0.0)  # tangent at impact is the unit path direction
    beta = 0.85 * f_i + 0.15 * spec.path_deg
    bdir = np.array([np.cos(np.deg2rad(beta)), np.sin(np.deg2rad(beta))])
    ball_speed = spec.smash * head_speed

    # Static scene: mat with a gentle texture and alignment markings.
    X, Y = np.meshgrid(np.arange(spec.width) + 0.5, np.arange(spec.height) + 0.5)
    mat = 58 + 3 * np.sin(X / 37.0) * np.cos(Y / 53.0)
    for yy in (spec.height * 0.28, spec.height * 0.72):
        mat = np.maximum(mat, 58 + 130 * _cov(np.abs(Y - yy) - 1.2))
    for k in range(-20, 21):
        xx = ball_px[0] + k * ppi * 2.0
        mat = np.maximum(mat, 58 + 120 * _cov(np.maximum(np.abs(X - xx) - 0.8, np.abs(Y - spec.height * 0.5) - ppi * 0.9)))

    L, W = spec.head_len_in, spec.head_w_in
    frames = np.empty((n_frames, spec.height, spec.width), dtype=np.float32)
    for i, t in enumerate(times):
        s = s_of(t)
        c_uv = centroid_i + s * d_path + 0.5 * spec.curvature * s * s * d_perp
        face_t = f_i + spec.face_rotation_deg_per_in * s
        nrm, tow = basis(face_t)
        c_px = to_px(c_uv)
        a_px = ppi * (tow[0] * U + tow[1] * V)
        a_px /= np.linalg.norm(a_px)
        n_px = ppi * (nrm[0] * U + nrm[1] * V)
        n_px /= np.linalg.norm(n_px)
        img = mat.copy()
        # shaft from the heel end, leaning toward the golfer
        heel_uv = c_uv - handed * 0 - (L / 2) * tow + (W / 2) * nrm * 0.0
        sdir = handed * np.array([-spec.shaft_lean, -1.0])
        sdir = sdir / np.linalg.norm(sdir)
        # the shaft goes toward the golfer's side, i.e. away from the toe
        sdir_uv = -tow * 0.94 - nrm * spec.shaft_lean
        sdir_uv = sdir_uv / np.linalg.norm(sdir_uv)
        far_uv = heel_uv + 40 * sdir_uv
        img = img * (1 - _cov(_capsule_sdf(X, Y, to_px(heel_uv), to_px(far_uv), 0.3 * ppi))) \
            + 18 * _cov(_capsule_sdf(X, Y, to_px(heel_uv), to_px(far_uv), 0.3 * ppi))
        hs = _rrect_sdf(X, Y, c_px, a_px, n_px, L / 2 * ppi, W / 2 * ppi, 0.25 * ppi)
        cov = _cov(hs)
        img = img * (1 - cov) + 150 * cov
        # ball
        if t < t_imp:
            b_uv = np.zeros(2)
        else:
            tt = t - t_imp
            dist = ball_speed * tt - 0.5 * spec.ball_decel_in_s2 * tt * tt
            dist = min(dist, ball_speed ** 2 / (2 * spec.ball_decel_in_s2))
            b_uv = bdir * dist
        bc = to_px(b_uv)
        bcov = _cov(np.hypot(X - bc[0], Y - bc[1]) - r_ball * ppi)
        img = img * (1 - bcov) + 235 * bcov
        frames[i] = img + rng.normal(0, spec.noise, img.shape)
    frames = np.clip(frames, 0, 255)

    truth = Truth(
        impact_time_s=float(t_imp - times[0]),
        back_in=B, follow_in=F,
        tempo_back_s=spec.t_back, tempo_down_s=spec.t_down,
        tempo_forward_s=float(T * (1 - np.arcsin(0.08) / np.pi)),
        face_deg=f_i, path_deg=spec.path_deg, ball_dir_deg=float(beta),
        putter_speed_mph=float(head_speed * IN_PER_S_TO_MPH),
        ball_speed_mph=float(ball_speed * IN_PER_S_TO_MPH),
        strike_offset_mm=float(spec.strike_offset_in * MM_PER_IN),
        face_rotation_top_deg=float(-spec.face_rotation_deg_per_in * B),
        ball_xy=(float(ball_px[0]), float(ball_px[1])), px_per_in=ppi,
    )
    return frames, truth
