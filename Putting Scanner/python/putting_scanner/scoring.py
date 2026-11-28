"""Turn raw metrics into 0..100 scores against targets, with a rating word."""
from __future__ import annotations

from dataclasses import dataclass

from .models import StrokeResult


@dataclass
class Targets:
    """Where a score reaches 100 and where it reaches 0. Defaults are starting points, not tour data."""
    backswing_ratio: float = 2.0    # backswing : downswing-to-impact. Many putting coaches use 2:1.
    backswing_tolerance: float = 1.0  # |ratio - target| at which the score is 0
    face_deg_zero_at: float = 3.0   # |face| at which the score is 0
    path_deg_zero_at: float = 4.0
    face_to_path_zero_at: float = 3.0
    strike_mm_zero_at: float = 15.0


def rating(score: float) -> str:
    if score >= 85:
        return "Very good"
    if score >= 65:
        return "Good"
    if score >= 40:
        return "Average"
    return "Needs work"


def _linear(error: float, zero_at: float) -> float:
    return float(max(0.0, min(100.0, 100.0 * (1.0 - abs(error) / zero_at))))


def score_stroke(res: StrokeResult, t: Targets | None = None) -> dict[str, dict]:
    """Returns {metric: {"score": 0..100, "rating": str}} for the metrics that were measured."""
    t = t or Targets()
    out: dict[str, float] = {}
    if res.backswing_ratio is not None:
        out["rhythm"] = _linear(res.backswing_ratio - t.backswing_ratio, t.backswing_tolerance)
    if res.face_deg is not None:
        out["face"] = _linear(res.face_deg, t.face_deg_zero_at)
    if res.path_deg is not None:
        out["path"] = _linear(res.path_deg, t.path_deg_zero_at)
    if res.face_to_path_deg is not None:
        out["face_to_path"] = _linear(res.face_to_path_deg, t.face_to_path_zero_at)
    if res.strike_offset_mm is not None:
        out["strike"] = _linear(res.strike_offset_mm, t.strike_mm_zero_at)
    return {k: {"score": round(v, 1), "rating": rating(v)} for k, v in out.items()}
