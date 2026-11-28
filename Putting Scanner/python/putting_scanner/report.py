"""Human-readable summary, CSV export and an annotated overlay video."""
from __future__ import annotations

import csv
import io

import numpy as np

from .models import StrokeResult


def _fmt(v, unit: str = "", digits: int = 1, signed: bool = False) -> str:
    if v is None:
        return "n/a"
    return f"{v:+.{digits}f}{unit}" if signed else f"{v:.{digits}f}{unit}"


def summary(res: StrokeResult) -> str:
    rows = [
        ("Tempo (back/down)", f"{_fmt(res.tempo_back_s, '', 2)} / {_fmt(res.tempo_down_s, '', 2)} s"
         + (f"   ratio {res.tempo_ratio:.2f}:1" if res.tempo_ratio else "")),
        ("Backswing length", _fmt(res.back_in, " in")),
        ("Follow-through length", _fmt(res.follow_in, " in")),
        ("Putter speed at impact", _fmt(res.putter_speed_mph, " mph")),
        ("Ball speed", _fmt(res.ball_speed_mph, " mph")),
        ("Smash factor", _fmt(res.smash_factor, "", 2)),
        ("Face angle", _fmt(res.face_deg, " deg", signed=True)),
        ("Putter path", _fmt(res.path_deg, " deg", signed=True)),
        ("Face to path", _fmt(res.face_to_path_deg, " deg", signed=True)),
        ("Ball direction", _fmt(res.ball_dir_deg, " deg", signed=True)),
        ("Strike (+toe / -heel)", _fmt(res.strike_offset_mm, " mm", signed=True)
         + ("" if res.strike_side_known or res.strike_offset_mm is None else "   (side assumed)")),
    ]
    width = max(len(k) for k, _ in rows)
    lines = [f"{k:<{width}}  {v}" for k, v in rows]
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
