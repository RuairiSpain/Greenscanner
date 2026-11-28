"""Human-readable summary, CSV export and an annotated overlay video."""
from __future__ import annotations

import csv
import io

import numpy as np

from .models import StrokeResult
from .scoring import Targets, score_stroke


def _fmt(v, unit: str = "", digits: int = 1, signed: bool = False) -> str:
    if v is None:
        return "n/a"
    return f"{v:+.{digits}f}{unit}" if signed else f"{v:.{digits}f}{unit}"


def summary(res: StrokeResult, targets: Targets | None = None) -> str:
    rows = [
        ("Tempo (back / forward)", f"{_fmt(res.tempo_back_s, '', 2)} / {_fmt(res.tempo_forward_s, '', 2)} s"
         + (f"   ratio {res.tempo_ratio:.2f}" if res.tempo_ratio else "")),
        ("Backswing : downswing", f"{_fmt(res.tempo_back_s, '', 2)} / {_fmt(res.tempo_down_s, '', 2)} s"
         + (f"   {res.backswing_ratio:.2f} : 1" if res.backswing_ratio else "")),
        ("Backswing length", _fmt(res.back_in, " in")),
        ("Follow-through length", _fmt(res.follow_in, " in")),
        ("Putter speed at impact", _fmt(res.putter_speed_mph, " mph")),
        ("Ball speed", _fmt(res.ball_speed_mph, " mph")),
        ("Smash factor", _fmt(res.smash_factor, "", 2)),
        ("Face angle", _fmt(res.face_deg, " deg", signed=True)),
        ("Putter path", _fmt(res.path_deg, " deg", signed=True)),
        ("Face to path", _fmt(res.face_to_path_deg, " deg", signed=True)),
        ("Ball direction", _fmt(res.ball_dir_deg, " deg", signed=True)),
        ("Face rotation at top", _fmt(res.face_rotation_top_deg, " deg", signed=True)),
        ("Strike (+toe / -heel)", _fmt(res.strike_offset_mm, " mm", signed=True)
         + ("" if res.strike_side_known or res.strike_offset_mm is None else "   (side assumed)")),
    ]
    width = max(len(k) for k, _ in rows)
    lines = [f"{k:<{width}}  {v}" for k, v in rows]
    scores = score_stroke(res, targets)
    if scores:
        lines.append("")
        lines.append("Scores: " + ", ".join(f"{k.replace('_', ' ')} {v['score']:.0f} ({v['rating']})" for k, v in scores.items()))
    if res.confidence:
        low = [k for k, v in res.confidence.items() if v < 0.5]
        if low:
            lines.append("Low confidence: " + ", ".join(low))
    if res.warnings:
        lines.append("")
        lines += [f"! {w}" for w in res.warnings]
    return "\n".join(lines)


def series_csv(res: StrokeResult) -> str:
    s = res.series
    out = io.StringIO()
    w = csv.writer(out)
    w.writerow(["t_from_impact_s", "along_in", "lateral_in", "speed_mph", "along_speed_mph", "face_deg", "tracked"])
    if s is not None:
        for i in range(len(s.t)):
            w.writerow([f"{s.t[i]:.4f}"] + [("" if not np.isfinite(v) else f"{v:.4f}") for v in
                       (s.along_in[i], s.lateral_in[i], s.speed_mph[i], s.along_speed_mph[i], s.face_deg[i])]
                       + [int(s.tracked[i])])
    return out.getvalue()


def render_overlay(frames: np.ndarray, res: StrokeResult) -> list[np.ndarray]:
    """Annotated RGB frames: the head's path so far (blue back, green forward) and a marker at the head.

    Needs the series' pixel positions, which analyze_frames fills in.
    """
    from PIL import Image, ImageDraw

    s = res.series
    if s is None or s.x_px is None or s.y_px is None:
        raise ValueError("result has no pixel positions to draw")
    out = []
    t_impact_idx = int(np.argmin(np.abs(s.t)))
    for i, frame in enumerate(frames):
        img = Image.fromarray(np.clip(frame, 0, 255).astype(np.uint8)).convert("RGB")
        d = ImageDraw.Draw(img)
        pts = [(float(s.x_px[j]), float(s.y_px[j])) for j in range(i + 1) if np.isfinite(s.x_px[j])]
        split = max(0, min(len(pts), t_impact_idx + 1))
        if len(pts) > 1:
            d.line(pts[:split], fill=(80, 170, 255), width=2)
            if split > 1 and len(pts) > split:
                d.line(pts[split - 1:], fill=(120, 240, 80), width=2)
        if pts:
            x, y = pts[-1]
            d.ellipse([x - 4, y - 4, x + 4, y + 4], outline=(255, 255, 0), width=2)
        if res.putter_speed_mph is not None and abs(s.t[i]) < 0.5 / res.fps:
            d.text((8, 8), f"IMPACT  {res.putter_speed_mph:.2f} mph", fill=(255, 255, 0))
        out.append(np.asarray(img))
    return out
